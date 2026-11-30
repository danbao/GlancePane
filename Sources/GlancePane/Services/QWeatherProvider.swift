import CryptoKit
import Foundation
import OSLog

extension WeatherService {
    func fetchQWeather(config: AppConfig, generation: Int) async -> Result<WeatherSnapshot, WeatherFetchError> {
        let apiHost = config.weather.qweather.apiHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiHost.isEmpty else {
            return .failure(.setupRequired("Set weather.qweather.apiHost in ~/.glancepane/config.json"))
        }
        guard Self.isSecureQWeatherHost(apiHost) else {
            return .failure(.setupRequired("weather.qweather.apiHost must use HTTPS"))
        }

        let jwt: String
        do {
            jwt = try await persistence.effectiveJWT(config: config, now: now())
        } catch WeatherServiceError.setupRequired(let message) {
            return .failure(.setupRequired(message))
        } catch {
            return .failure(.setupRequired(error.localizedDescription))
        }

        let cached = loadCached(config: config.weather)
        guard let location = await resolveLocation(
            config: config,
            apiHost: apiHost,
            jwt: jwt,
            cached: cached
        ) else {
            return .failure(.setupRequired("Set a valid weather name or coordinates in GlancePane Settings"))
        }
        let compatibleCache = compatibleCache(cached, provider: .qweather, location: location)

        do {
            let snapshot = try await fetchQWeatherSnapshot(
                config: config,
                apiHost: apiHost,
                jwt: jwt,
                location: location,
                cached: compatibleCache
            )
            try Task.checkCancellation()
            await persistence.writeCache(snapshot, generation: generation)
            return .success(snapshot)
        } catch {
            if var cached = compatibleCache {
                cached.errorMessage = error.localizedDescription
                cached.isCached = true
                return .failure(.usingCache(cached, error.localizedDescription))
            }
            return .failure(.network(error.localizedDescription))
        }
    }

    static func isSecureQWeatherHost(_ host: String) -> Bool {
        let normalized = normalizedHost(host).lowercased()
        return normalized.hasPrefix("https://")
    }

    static func authorizationHeader(jwt: String) -> String {
        if jwt.lowercased().hasPrefix("bearer ") {
            return jwt
        }
        return "Bearer \(jwt)"
    }

    static func effectiveJWT(
        config: AppConfig,
        now: Date,
        cachedToken: inout CachedQWeatherToken?
    ) throws -> String {
        let environmentJWT = ProcessInfo.processInfo.environment["GLANCEPANE_QWEATHER_JWT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !environmentJWT.isEmpty {
            return environmentJWT
        }

        let keyID = config.weather.qweather.effectiveKeyID
        guard !keyID.isEmpty else {
            throw WeatherServiceError.setupRequired("Set weather.qweather.keyID in ~/.glancepane/config.json")
        }

        let projectID = config.weather.qweather.effectiveProjectID
        guard !projectID.isEmpty else {
            throw WeatherServiceError.setupRequired("Set weather.qweather.projectID in ~/.glancepane/config.json")
        }

        let privateKeyPath = config.weather.qweather.effectivePrivateKeyPath
        guard !privateKeyPath.isEmpty else {
            throw WeatherServiceError.setupRequired("Set weather.qweather.privateKeyPath in ~/.glancepane/config.json")
        }

        if let cachedToken,
           cachedToken.keyID == keyID,
           cachedToken.projectID == projectID,
           cachedToken.privateKeyPath == privateKeyPath,
           cachedToken.expiresAt.timeIntervalSince(now) > 300 {
            return cachedToken.token
        }

        let token = try makeQWeatherJWT(
            keyID: keyID,
            projectID: projectID,
            privateKeyPath: privateKeyPath,
            now: now
        )
        cachedToken = token
        Self.logger.notice("Generated QWeather JWT expiring at \(token.expiresAt, privacy: .public)")
        return token.token
    }

    static func ed25519RawPrivateKey(fromPKCS8DER der: Data) -> Data? {
        let bytes = [UInt8](der)
        guard bytes.count >= 34 else { return nil }

        // Standard RFC 8410 Ed25519 PKCS#8 v1/v2 structure:
        // OID 1.3.101.112 (06 03 2B 65 70) followed by OCTET STRING (04 22)
        // wrapping inner OCTET STRING (04 20) + 32-byte raw seed.
        let oidMarker: [UInt8] = [0x06, 0x03, 0x2B, 0x65, 0x70]
        let keyWrapper: [UInt8] = [0x04, 0x22, 0x04, 0x20]
        if let oidIndex = firstIndex(of: oidMarker, in: bytes, startingAt: 0) {
            let searchStart = oidIndex + oidMarker.count
            if let wrapperIndex = firstIndex(of: keyWrapper, in: bytes, startingAt: searchStart) {
                let rawStart = wrapperIndex + keyWrapper.count
                if rawStart + 32 <= bytes.count {
                    return Data(bytes[rawStart..<(rawStart + 32)])
                }
            }
        }

        // Fallback: look forward for the inner OCTET STRING header (04 22 04 20),
        // then 04 20, avoiding trailing PKCS#8 v2 public key bytes.
        if let wrapperIndex = firstIndex(of: keyWrapper, in: bytes, startingAt: 0) {
            let rawStart = wrapperIndex + keyWrapper.count
            if rawStart + 32 <= bytes.count {
                return Data(bytes[rawStart..<(rawStart + 32)])
            }
        }

        for index in 0...(bytes.count - 34) {
            guard bytes[index] == 0x04, bytes[index + 1] == 0x20 else {
                continue
            }
            return Data(bytes[(index + 2)..<(index + 34)])
        }

        return nil
    }

    private static func firstIndex(of pattern: [UInt8], in bytes: [UInt8], startingAt start: Int) -> Int? {
        guard !pattern.isEmpty, bytes.count >= start + pattern.count else { return nil }
        let lastStart = bytes.count - pattern.count
        for index in start...lastStart {
            var matched = true
            for offset in 0..<pattern.count where bytes[index + offset] != pattern[offset] {
                matched = false
                break
            }
            if matched { return index }
        }
        return nil
    }

    private func fetchQWeatherSnapshot(
        config: AppConfig,
        apiHost: String,
        jwt: String,
        location: ResolvedWeatherLocation,
        cached: WeatherSnapshot?
    ) async throws -> WeatherSnapshot {
        var current = cached?.current
        var hourly = cached?.hourly ?? []
        var daily = cached?.daily ?? []
        var minutely = cached?.minutely ?? []
        var summary = cached?.precipitationSummary ?? "No minute rain data"
        var airQuality = cached?.airQuality
        var attributionURL = cached?.attributionURL
        var errors: [Error] = []
        var successfulRequests = 0
        var receivedNoMinuteData = false

        async let nowTask: Result<(current: CurrentWeather, attributionURL: String?), Error> = {
            do {
                return .success(try await fetchNow(apiHost: apiHost, jwt: jwt, location: location.weatherQuery))
            } catch {
                return .failure(error)
            }
        }()
        async let hourlyTask: Result<(hourly: [HourlyWeather], attributionURL: String?), Error> = {
            do {
                return .success(try await fetchHourly(apiHost: apiHost, jwt: jwt, location: location.weatherQuery))
            } catch {
                return .failure(error)
            }
        }()
        async let dailyTask: Result<(daily: [DailyWeather], attributionURL: String?), Error> = {
            do {
                return .success(try await fetchDaily(apiHost: apiHost, jwt: jwt, location: location.weatherQuery))
            } catch {
                return .failure(error)
            }
        }()
        async let minutelyTask: Result<(minutely: [MinutelyPrecipitation], summary: String, attributionURL: String?), Error> = {
            do {
                return .success(try await fetchMinutely(apiHost: apiHost, jwt: jwt, location: location.coordinateQuery))
            } catch {
                return .failure(error)
            }
        }()
        async let airQualityTask: Result<AirQuality?, Error> = {
            do {
                return .success(
                    try await fetchAirQuality(
                        apiHost: apiHost,
                        jwt: jwt,
                        longitude: location.longitude,
                        latitude: location.latitude
                    )
                )
            } catch {
                return .failure(error)
            }
        }()

        switch await nowTask {
        case .success(let result):
            current = result.current
            attributionURL = result.attributionURL ?? attributionURL
            successfulRequests += 1
        case .failure(let error):
            errors.append(error)
        }

        switch await hourlyTask {
        case .success(let result):
            hourly = result.hourly
            attributionURL = result.attributionURL ?? attributionURL
            successfulRequests += 1
        case .failure(let error):
            errors.append(error)
        }

        switch await dailyTask {
        case .success(let result):
            daily = result.daily
            attributionURL = result.attributionURL ?? attributionURL
            successfulRequests += 1
        case .failure(let error):
            errors.append(error)
        }

        switch await minutelyTask {
        case .success(let result):
            minutely = result.minutely
            summary = result.summary
            attributionURL = result.attributionURL ?? attributionURL
            successfulRequests += 1
        case .failure(WeatherServiceError.noData):
            minutely = []
            summary = "No minute rain data"
            successfulRequests += 1
            receivedNoMinuteData = true
        case .failure(let error):
            errors.append(error)
        }

        switch await airQualityTask {
        case .success(let result):
            airQuality = result
            successfulRequests += 1
        case .failure(let error):
            errors.append(error)
        }

        guard successfulRequests > 0 else {
            throw errors.first ?? WeatherServiceError.emptyResponse
        }
        guard receivedNoMinuteData || current != nil || !hourly.isEmpty || !minutely.isEmpty || !daily.isEmpty || airQuality != nil else {
            throw errors.first ?? WeatherServiceError.emptyResponse
        }

        return WeatherSnapshot(
            provider: config.weather.provider,
            locationName: location.name,
            locationID: location.id,
            longitude: location.longitude,
            latitude: location.latitude,
            timeZoneIdentifier: nil,
            current: current,
            hourly: hourly,
            daily: daily,
            minutely: minutely,
            precipitationSummary: summary,
            airQuality: airQuality,
            attributionURL: attributionURL,
            updatedAt: now(),
            isCached: false,
            errorMessage: errors.first?.localizedDescription
        )
    }

    private func fetchDaily(apiHost: String, jwt: String, location: String) async throws -> (daily: [DailyWeather], attributionURL: String?) {
        let response = try await request(
            QWeatherDailyResponse.self,
            apiHost: apiHost,
            path: "/v7/weather/7d",
            queryItems: [
                URLQueryItem(name: "location", value: location),
                URLQueryItem(name: "lang", value: "zh")
            ],
            jwt: jwt
        )
        try ensureSuccess(response.code, context: "daily")

        let daily = (response.daily ?? []).compactMap { item -> DailyWeather? in
            guard let date = Self.dateValue(item.fxDate) else { return nil }
            return DailyWeather(
                date: date,
                tempMax: Self.doubleValue(item.tempMax),
                tempMin: Self.doubleValue(item.tempMin),
                condition: item.textDay ?? "N/A",
                icon: item.iconDay,
                precipitationProbabilityPercent: nil,
                precipitationMillimeters: Self.doubleValue(item.precip)
            )
        }

        return (daily, response.fxLink)
    }

    private func fetchAirQuality(
        apiHost: String,
        jwt: String,
        longitude: Double,
        latitude: Double
    ) async throws -> AirQuality? {
        let latText = String(format: "%.2f", latitude)
        let lonText = String(format: "%.2f", longitude)
        let path = "/airquality/v1/current/\(latText)/\(lonText)"

        let response = try await request(
            QWeatherAirResponse.self,
            apiHost: apiHost,
            path: path,
            queryItems: [URLQueryItem(name: "lang", value: "en")],
            jwt: jwt
        )

        guard let index = response.indexes?.first(where: { $0.code == "us-epa" })
            ?? response.indexes?.first else {
            return nil
        }

        let primaryName = response.pollutants?.first(where: { $0.code == index.primaryPollutant?.code })?.name
            ?? index.primaryPollutant?.name
        let pollutants = Dictionary(
            (response.pollutants ?? []).compactMap { pollutant -> (String, Double)? in
                guard let value = pollutant.concentration?.value else { return nil }
                return (pollutant.code, value)
            },
            uniquingKeysWith: { first, _ in first }
        )

        return AirQuality(
            aqi: index.aqi,
            category: index.category ?? AirQuality.unknownCategory,
            primaryPollutantName: primaryName,
            pm25: pollutants["pm2p5"],
            pm10: pollutants["pm10"],
            ozone: pollutants["o3"],
            nitrogenDioxide: pollutants["no2"]
        )
    }

    private func resolveLocation(
        config: AppConfig,
        apiHost: String,
        jwt: String,
        cached: WeatherSnapshot?
    ) async -> ResolvedWeatherLocation? {
        let configuredName = config.weather.location.name
        if let cached,
           cached.provider == .qweather,
           cachedLocationMatchesConfig(cached, config: config.weather.location),
           cached.longitude.isFinite,
           cached.latitude.isFinite {
            return ResolvedWeatherLocation(
                name: cached.locationName,
                id: cached.locationID,
                longitude: cached.longitude,
                latitude: cached.latitude
            )
        }

        if !configuredName.isEmpty {
            do {
                let response = try await request(
                    QWeatherGeoResponse.self,
                    apiHost: apiHost,
                    path: "/geo/v2/city/lookup",
                    queryItems: [
                        URLQueryItem(name: "location", value: configuredName),
                        URLQueryItem(name: "number", value: "5"),
                        URLQueryItem(name: "lang", value: "zh")
                    ],
                    jwt: jwt
                )
                try ensureSuccess(response.code, context: "geo")

                if let item = bestGeoLocation(from: response.location ?? [], requestedName: configuredName),
                   let longitude = Self.doubleValue(item.lon),
                   let latitude = Self.doubleValue(item.lat) {
                    return ResolvedWeatherLocation(
                        name: configuredName,
                        id: item.id,
                        longitude: longitude,
                        latitude: latitude
                    )
                }
            } catch {
                Self.logger.notice(
                    "QWeather location lookup fallback: \(error.localizedDescription, privacy: .private)"
                )
            }
        }

        guard let longitude = config.weather.location.longitude,
              let latitude = config.weather.location.latitude else {
            return nil
        }
        return ResolvedWeatherLocation(
            name: configuredName.isEmpty ? "Configured Location" : configuredName,
            id: nil,
            longitude: longitude,
            latitude: latitude
        )
    }

    private func fetchNow(apiHost: String, jwt: String, location: String) async throws -> (current: CurrentWeather, attributionURL: String?) {
        let response = try await request(
            QWeatherNowResponse.self,
            apiHost: apiHost,
            path: "/v7/weather/now",
            queryItems: [
                URLQueryItem(name: "location", value: location),
                URLQueryItem(name: "lang", value: "zh")
            ],
            jwt: jwt
        )
        try ensureSuccess(response.code, context: "now")

        guard let now = response.now else {
            throw WeatherServiceError.emptyResponse
        }
        return (
            CurrentWeather(
                observedAt: Self.dateValue(now.obsTime),
                temperatureCelsius: Self.doubleValue(now.temp),
                feelsLikeCelsius: Self.doubleValue(now.feelsLike),
                condition: now.text ?? "N/A",
                icon: now.icon,
                humidityPercent: Self.doubleValue(now.humidity),
                windDirection: now.windDir,
                windSpeedKph: Self.doubleValue(now.windSpeed),
                precipitationMillimeters: Self.doubleValue(now.precip)
            ),
            response.fxLink
        )
    }

    private func fetchHourly(apiHost: String, jwt: String, location: String) async throws -> (hourly: [HourlyWeather], attributionURL: String?) {
        let response = try await request(
            QWeatherHourlyResponse.self,
            apiHost: apiHost,
            path: "/v7/weather/24h",
            queryItems: [
                URLQueryItem(name: "location", value: location),
                URLQueryItem(name: "lang", value: "zh")
            ],
            jwt: jwt
        )
        try ensureSuccess(response.code, context: "hourly")

        let hourly = (response.hourly ?? []).compactMap { item -> HourlyWeather? in
            guard let forecastAt = Self.dateValue(item.fxTime) else { return nil }
            return HourlyWeather(
                forecastAt: forecastAt,
                temperatureCelsius: Self.doubleValue(item.temp),
                condition: item.text ?? "N/A",
                icon: item.icon,
                precipitationProbabilityPercent: Self.doubleValue(item.pop),
                precipitationMillimeters: Self.doubleValue(item.precip)
            )
        }

        return (hourly, response.fxLink)
    }

    private func fetchMinutely(apiHost: String, jwt: String, location: String) async throws -> (minutely: [MinutelyPrecipitation], summary: String, attributionURL: String?) {
        let response = try await request(
            QWeatherMinutelyResponse.self,
            apiHost: apiHost,
            path: "/v7/minutely/5m",
            queryItems: [
                URLQueryItem(name: "location", value: location),
                URLQueryItem(name: "lang", value: "zh")
            ],
            jwt: jwt
        )

        if response.code == "204" {
            throw WeatherServiceError.noData
        }
        try ensureSuccess(response.code, context: "minutely")

        let minutely = (response.minutely ?? []).compactMap { item -> MinutelyPrecipitation? in
            guard let forecastAt = Self.dateValue(item.fxTime) else { return nil }
            return MinutelyPrecipitation(
                forecastAt: forecastAt,
                precipitationMillimeters: Self.doubleValue(item.precip) ?? 0,
                type: item.type ?? "rain"
            )
        }

        return (minutely, response.summary ?? "No minute rain data", response.fxLink)
    }

    private func bestGeoLocation(from locations: [QWeatherGeoLocation], requestedName: String) -> QWeatherGeoLocation? {
        let normalizedRequest = Self.normalizedLocationName(requestedName)

        return locations.max { left, right in
            scoreGeoLocation(left, normalizedRequest: normalizedRequest)
                < scoreGeoLocation(right, normalizedRequest: normalizedRequest)
        }
    }

    private func scoreGeoLocation(_ location: QWeatherGeoLocation, normalizedRequest: String) -> Int {
        let normalizedName = Self.normalizedLocationName(location.name)
        let normalizedAdmin = Self.normalizedLocationName(location.adm2 ?? "")
        var score = 0

        if !normalizedName.isEmpty && normalizedRequest.contains(normalizedName) {
            score += normalizedName.count * 10
        }

        if !normalizedAdmin.isEmpty && normalizedRequest.contains(normalizedAdmin) {
            score += normalizedAdmin.count * 2
        }

        if !normalizedName.isEmpty && normalizedName == normalizedAdmin {
            score -= 8
        }

        return score
    }

    private func ensureSuccess(_ code: String, context: String) throws {
        guard code == "200" else {
            throw WeatherServiceError.apiCode(code, context)
        }
    }

    private static func makeQWeatherJWT(
        keyID: String,
        projectID: String,
        privateKeyPath: String,
        now: Date
    ) throws -> CachedQWeatherToken {
        let issuedAt = Int(now.timeIntervalSince1970) - 30
        let expiresAt = issuedAt + 86_400
        let header = QWeatherJWTHeader(alg: "EdDSA", kid: keyID)
        let payload = QWeatherJWTPayload(sub: projectID, iat: issuedAt, exp: expiresAt)
        let encoder = JSONEncoder()

        let headerPart = try encoder.encode(header).base64URLEncodedString()
        let payloadPart = try encoder.encode(payload).base64URLEncodedString()
        let signingInput = "\(headerPart).\(payloadPart)"
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyRawRepresentation(at: privateKeyPath))
        let signature = try privateKey.signature(for: Data(signingInput.utf8)).base64URLEncodedString()
        let token = "\(signingInput).\(signature)"

        return CachedQWeatherToken(
            keyID: keyID,
            projectID: projectID,
            privateKeyPath: privateKeyPath,
            token: token,
            expiresAt: Date(timeIntervalSince1970: TimeInterval(expiresAt))
        )
    }

    private static func privateKeyRawRepresentation(at path: String) throws -> Data {
        let url = URL(fileURLWithPath: QWeatherConfig.expandedPath(path))
        let pem = try String(contentsOf: url, encoding: .utf8)
        let base64 = pem
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("-----") }
            .joined()

        guard let der = Data(base64Encoded: base64) else {
            throw WeatherServiceError.invalidPrivateKey("Private key is not valid PEM base64")
        }

        if der.count == 32 {
            return der
        }

        if let raw = ed25519RawPrivateKey(fromPKCS8DER: der) {
            return raw
        }

        throw WeatherServiceError.invalidPrivateKey("Unable to extract Ed25519 private key bytes")
    }

    private static func normalizedLocationName(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "省", with: "")
            .replacingOccurrences(of: "市", with: "")
            .replacingOccurrences(of: "区", with: "")
            .replacingOccurrences(of: "县", with: "")
            .replacingOccurrences(of: " ", with: "")
    }
}

private struct QWeatherJWTHeader: Encodable {
    let alg: String
    let kid: String
}

private struct QWeatherJWTPayload: Encodable {
    let sub: String
    let iat: Int
    let exp: Int
}

private struct QWeatherGeoResponse: Decodable {
    let code: String
    let location: [QWeatherGeoLocation]?
}

private struct QWeatherGeoLocation: Decodable {
    let name: String
    let id: String
    let lat: String?
    let lon: String?
    let adm2: String?
}

private struct QWeatherNowResponse: Decodable {
    let code: String
    let fxLink: String?
    let now: QWeatherNow?
}

private struct QWeatherNow: Decodable {
    let obsTime: String?
    let temp: String?
    let feelsLike: String?
    let icon: String?
    let text: String?
    let windDir: String?
    let windSpeed: String?
    let humidity: String?
    let precip: String?
}

private struct QWeatherHourlyResponse: Decodable {
    let code: String
    let fxLink: String?
    let hourly: [QWeatherHourly]?
}

private struct QWeatherHourly: Decodable {
    let fxTime: String?
    let temp: String?
    let icon: String?
    let text: String?
    let pop: String?
    let precip: String?
}

private struct QWeatherMinutelyResponse: Decodable {
    let code: String
    let fxLink: String?
    let summary: String?
    let minutely: [QWeatherMinutely]?
}

private struct QWeatherMinutely: Decodable {
    let fxTime: String?
    let precip: String?
    let type: String?
}

private struct QWeatherDailyResponse: Decodable {
    let code: String
    let fxLink: String?
    let daily: [QWeatherDaily]?
}

private struct QWeatherDaily: Decodable {
    let fxDate: String?
    let tempMax: String?
    let tempMin: String?
    let iconDay: String?
    let textDay: String?
    let precip: String?
}

private struct QWeatherAirResponse: Decodable {
    let indexes: [QWeatherAirIndex]?
    let pollutants: [QWeatherAirPollutant]?
}

private struct QWeatherAirIndex: Decodable {
    let code: String?
    let name: String?
    let aqi: Double?
    let aqiDisplay: String?
    let category: String?
    let primaryPollutant: QWeatherAirPrimaryPollutant?
}

private struct QWeatherAirPrimaryPollutant: Decodable {
    let code: String?
    let name: String?
}

private struct QWeatherAirPollutant: Decodable {
    let code: String
    let name: String?
    let concentration: QWeatherAirConcentration?
}

private struct QWeatherAirConcentration: Decodable {
    let value: Double?
    let unit: String?
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

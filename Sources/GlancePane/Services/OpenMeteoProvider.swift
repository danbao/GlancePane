import Foundation
import OSLog

extension WeatherService {
    private static let openMeteoForecastHost = "api.open-meteo.com"
    private static let openMeteoAirQualityHost = "air-quality-api.open-meteo.com"
    private static let openMeteoGeocodingHost = "geocoding-api.open-meteo.com"
    private static let openMeteoAttributionURL = "https://open-meteo.com/"

    func fetchOpenMeteo(config: AppConfig, generation: Int) async -> Result<WeatherSnapshot, WeatherFetchError> {
        let cached = loadCached(config: config.weather)
        guard let location = await resolveOpenMeteoLocation(config: config, cached: cached) else {
            return .failure(.setupRequired("Set a valid weather name or coordinates in GlancePane Settings"))
        }
        let compatibleCache = compatibleCache(cached, provider: .openMeteo, location: location)

        do {
            let snapshot = try await fetchOpenMeteoSnapshot(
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

    private func fetchOpenMeteoSnapshot(
        location: ResolvedWeatherLocation,
        cached: WeatherSnapshot?
    ) async throws -> WeatherSnapshot {
        var current = cached?.current
        var hourly = cached?.hourly ?? []
        var daily = cached?.daily ?? []
        var airQuality = cached?.airQuality
        var timeZoneIdentifier = cached?.timeZoneIdentifier
        var errors: [Error] = []
        var successfulRequests = 0
        let attributionURL = cached?.attributionURL ?? Self.openMeteoAttributionURL

        async let forecastTask: Result<(
            current: CurrentWeather?,
            hourly: [HourlyWeather],
            daily: [DailyWeather],
            timeZoneIdentifier: String?
        ), Error> = {
            do {
                return .success(
                    try await fetchOpenMeteoForecast(
                        longitude: location.longitude,
                        latitude: location.latitude
                    )
                )
            } catch {
                return .failure(error)
            }
        }()
        async let airQualityTask: Result<AirQuality?, Error> = {
            do {
                return .success(
                    try await fetchOpenMeteoAirQuality(
                        longitude: location.longitude,
                        latitude: location.latitude
                    )
                )
            } catch {
                return .failure(error)
            }
        }()

        switch await forecastTask {
        case .success(let result):
            current = result.current
            hourly = result.hourly
            daily = result.daily
            timeZoneIdentifier = result.timeZoneIdentifier
            successfulRequests += 1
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
        guard current != nil || !hourly.isEmpty || !daily.isEmpty || airQuality != nil else {
            throw errors.first ?? WeatherServiceError.emptyResponse
        }

        return WeatherSnapshot(
            provider: .openMeteo,
            locationName: location.name,
            locationID: location.id,
            longitude: location.longitude,
            latitude: location.latitude,
            timeZoneIdentifier: timeZoneIdentifier,
            current: current,
            hourly: hourly,
            daily: daily,
            minutely: [],
            precipitationSummary: "No minute rain data",
            airQuality: airQuality,
            attributionURL: attributionURL,
            updatedAt: now(),
            isCached: false,
            errorMessage: errors.first?.localizedDescription
        )
    }

    private func resolveOpenMeteoLocation(
        config: AppConfig,
        cached: WeatherSnapshot?
    ) async -> ResolvedWeatherLocation? {
        let configuredName = config.weather.location.name
        if let cached,
           cached.provider == .openMeteo,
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
                let response = try await requestUnauthed(
                    OpenMeteoGeoResponse.self,
                    host: Self.openMeteoGeocodingHost,
                    path: "/v1/search",
                    queryItems: [
                        URLQueryItem(name: "name", value: configuredName),
                        URLQueryItem(name: "count", value: "5"),
                        URLQueryItem(name: "language", value: "en"),
                        URLQueryItem(name: "format", value: "json")
                    ]
                )

                if let item = response.results?.first,
                   item.latitude.isFinite,
                   item.longitude.isFinite {
                    return ResolvedWeatherLocation(
                        name: configuredName,
                        id: item.id.map(String.init),
                        longitude: item.longitude,
                        latitude: item.latitude
                    )
                }
            } catch {
                Self.logger.notice(
                    "Open-Meteo location lookup fallback: \(error.localizedDescription, privacy: .private)"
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

    private func fetchOpenMeteoForecast(
        longitude: Double,
        latitude: Double
    ) async throws -> (
        current: CurrentWeather?,
        hourly: [HourlyWeather],
        daily: [DailyWeather],
        timeZoneIdentifier: String?
    ) {
        let response = try await requestUnauthed(
            OpenMeteoForecastResponse.self,
            host: Self.openMeteoForecastHost,
            path: "/v1/forecast",
            queryItems: [
                URLQueryItem(name: "latitude", value: String(latitude)),
                URLQueryItem(name: "longitude", value: String(longitude)),
                URLQueryItem(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m,precipitation"),
                URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,precipitation"),
                URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum"),
                URLQueryItem(name: "forecast_days", value: "7"),
                URLQueryItem(name: "timezone", value: "auto")
            ]
        )
        let timeZone = Self.openMeteoTimeZone(
            identifier: response.timezone,
            utcOffsetSeconds: response.utc_offset_seconds
        )

        let current: CurrentWeather?
        if let currentData = response.current {
            current = CurrentWeather(
                observedAt: Self.openMeteoDateValue(currentData.time, timeZone: timeZone),
                temperatureCelsius: currentData.temperature_2m,
                feelsLikeCelsius: currentData.apparent_temperature,
                condition: Self.wmoConditionText(currentData.weather_code),
                icon: Self.weatherCodeIcon(currentData.weather_code),
                humidityPercent: currentData.relative_humidity_2m,
                windDirection: Self.windDirectionText(currentData.wind_direction_10m),
                windSpeedKph: currentData.wind_speed_10m,
                precipitationMillimeters: currentData.precipitation
            )
        } else {
            current = nil
        }

        let hourly: [HourlyWeather]
        if let hourlyData = response.hourly {
            let times = hourlyData.time ?? []
            var built: [HourlyWeather] = []
            built.reserveCapacity(times.count)
            for index in times.indices {
                guard let forecastAt = Self.openMeteoDateValue(times[index], timeZone: timeZone) else { continue }
                let weatherCode = Self.openMeteoValue(hourlyData.weather_code, at: index)
                built.append(HourlyWeather(
                    forecastAt: forecastAt,
                    temperatureCelsius: Self.openMeteoValue(hourlyData.temperature_2m, at: index),
                    condition: Self.wmoConditionText(weatherCode),
                    icon: Self.weatherCodeIcon(weatherCode),
                    precipitationProbabilityPercent: Self.openMeteoValue(hourlyData.precipitation_probability, at: index),
                    precipitationMillimeters: Self.openMeteoValue(hourlyData.precipitation, at: index)
                ))
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let currentHour = calendar.dateInterval(of: .hour, for: now())?.start ?? now()
            hourly = built.filter { $0.forecastAt >= currentHour }
        } else {
            hourly = []
        }

        let daily: [DailyWeather]
        if let dailyData = response.daily {
            let times = dailyData.time ?? []
            var built: [DailyWeather] = []
            built.reserveCapacity(times.count)
            for index in times.indices {
                guard let date = Self.openMeteoDateValue(times[index], timeZone: timeZone) else { continue }
                let weatherCode = Self.openMeteoValue(dailyData.weather_code, at: index)
                built.append(DailyWeather(
                    date: date,
                    tempMax: Self.openMeteoValue(dailyData.temperature_2m_max, at: index),
                    tempMin: Self.openMeteoValue(dailyData.temperature_2m_min, at: index),
                    condition: Self.wmoConditionText(weatherCode),
                    icon: Self.weatherCodeIcon(weatherCode),
                    precipitationProbabilityPercent: Self.openMeteoValue(dailyData.precipitation_probability_max, at: index),
                    precipitationMillimeters: Self.openMeteoValue(dailyData.precipitation_sum, at: index)
                ))
            }
            daily = built
        } else {
            daily = []
        }

        return (current, hourly, daily, timeZone.identifier)
    }

    private func fetchOpenMeteoAirQuality(
        longitude: Double,
        latitude: Double
    ) async throws -> AirQuality? {
        let response = try await requestUnauthed(
            OpenMeteoAirQualityResponse.self,
            host: Self.openMeteoAirQualityHost,
            path: "/v1/air-quality",
            queryItems: [
                URLQueryItem(name: "latitude", value: String(latitude)),
                URLQueryItem(name: "longitude", value: String(longitude)),
                URLQueryItem(name: "current", value: "us_aqi,pm2_5,pm10,ozone,nitrogen_dioxide"),
                URLQueryItem(name: "timezone", value: "auto")
            ]
        )

        guard let current = response.current else { return nil }
        let aqi = current.us_aqi
        return AirQuality(
            aqi: aqi,
            category: Self.usAqiCategory(aqi),
            primaryPollutantName: Self.dominantPollutant(
                pm25: current.pm2_5,
                pm10: current.pm10,
                ozone: current.ozone,
                nitrogenDioxide: current.nitrogen_dioxide
            ),
            pm25: current.pm2_5,
            pm10: current.pm10,
            ozone: current.ozone,
            nitrogenDioxide: current.nitrogen_dioxide
        )
    }

    private static func openMeteoTimeZone(
        identifier: String?,
        utcOffsetSeconds: Int?
    ) -> TimeZone {
        if let identifier, let timeZone = TimeZone(identifier: identifier) {
            return timeZone
        }
        if let utcOffsetSeconds, let timeZone = TimeZone(secondsFromGMT: utcOffsetSeconds) {
            return timeZone
        }
        return TimeZone(secondsFromGMT: 0)!
    }

    private static func openMeteoDateValue(_ value: String?, timeZone: TimeZone) -> Date? {
        guard let value else { return nil }
        return DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mm", timeZone: timeZone).date(from: value)
            ?? DateFormatter.cached(format: "yyyy-MM-dd", timeZone: timeZone).date(from: value)
            ?? ISO8601DateFormatter.cached().date(from: value)
    }

    private static func openMeteoValue(_ values: [Double?]?, at index: Int) -> Double? {
        guard let values, values.indices.contains(index) else { return nil }
        return values[index]
    }

    /// Stores the WMO weather code as the icon identifier so the UI mapper can
    /// resolve it to an SF Symbol regardless of provider.
    static func weatherCodeIcon(_ code: Double?) -> String? {
        guard let code, code.isFinite else { return nil }
        return "wmo:\(Int(code))"
    }

    /// Maps WMO weather interpretation codes (Open-Meteo) to short condition text.
    /// Also serves as the canonical icon identifier for the Open-Meteo provider.
    static func wmoConditionText(_ code: Double?) -> String {
        guard let code, code.isFinite else { return "N/A" }
        switch Int(code) {
        case 0: return "Clear sky"
        case 1: return "Mainly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45: return "Fog"
        case 48: return "Rime fog"
        case 51: return "Light drizzle"
        case 53: return "Moderate drizzle"
        case 55: return "Dense drizzle"
        case 56: return "Light freezing drizzle"
        case 57: return "Dense freezing drizzle"
        case 61: return "Slight rain"
        case 63: return "Moderate rain"
        case 65: return "Heavy rain"
        case 66: return "Light freezing rain"
        case 67: return "Heavy freezing rain"
        case 71: return "Slight snow"
        case 73: return "Moderate snow"
        case 75: return "Heavy snow"
        case 77: return "Snow grains"
        case 80: return "Slight rain showers"
        case 81: return "Moderate rain showers"
        case 82: return "Violent rain showers"
        case 85: return "Slight snow showers"
        case 86: return "Heavy snow showers"
        case 95: return "Thunderstorm"
        case 96: return "Thunderstorm with hail"
        case 99: return "Heavy thunderstorm with hail"
        default: return "N/A"
        }
    }

    static func usAqiCategory(_ aqi: Double?) -> String {
        guard let aqi, aqi.isFinite else { return AirQuality.unknownCategory }
        switch aqi {
        case ..<51: return "Good"
        case ..<101: return "Moderate"
        case ..<151: return "Unhealthy for Sensitive"
        case ..<201: return "Unhealthy"
        case ..<301: return "Very Unhealthy"
        default: return "Hazardous"
        }
    }

    /// Normalizes µg/m³ pollutant concentrations against EPA AQI=100 reference
    /// thresholds before selecting the dominant pollutant.
    static func dominantPollutant(
        pm25: Double?,
        pm10: Double?,
        ozone: Double?,
        nitrogenDioxide: Double?
    ) -> String? {
        let candidates: [(value: Double?, referenceThreshold: Double, name: String)] = [
            (pm25, 35.4, "PM2.5"),
            (pm10, 154.0, "PM10"),
            (ozone, 140.0, "Ozone"),
            (nitrogenDioxide, 188.0, "NO₂")
        ]
        return candidates.compactMap { entry -> (String, Double)? in
            guard let value = entry.value, value.isFinite, value >= 0 else { return nil }
            return (entry.name, value / entry.referenceThreshold)
        }.max(by: { $0.1 < $1.1 })?.0
    }

    static func windDirectionText(_ degrees: Double?) -> String? {
        guard let raw = degrees, raw.isFinite else { return nil }
        let normalized = (raw.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let sectors = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                       "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let index = Int((normalized / 22.5).rounded()) % 16
        return sectors[index]
    }
}

private struct OpenMeteoGeoResponse: Decodable {
    let results: [OpenMeteoGeoLocation]?
}

private struct OpenMeteoGeoLocation: Decodable {
    let id: Int?
    let name: String?
    let latitude: Double
    let longitude: Double
    let country: String?
    let admin1: String?
}

private struct OpenMeteoForecastResponse: Decodable {
    let utc_offset_seconds: Int?
    let timezone: String?
    let current: OpenMeteoForecastCurrent?
    let hourly: OpenMeteoForecastHourly?
    let daily: OpenMeteoForecastDaily?
}

private struct OpenMeteoForecastCurrent: Decodable {
    let time: String?
    let temperature_2m: Double?
    let relative_humidity_2m: Double?
    let apparent_temperature: Double?
    let weather_code: Double?
    let wind_speed_10m: Double?
    let wind_direction_10m: Double?
    let precipitation: Double?
}

private struct OpenMeteoForecastHourly: Decodable {
    let time: [String]?
    let temperature_2m: [Double?]?
    let weather_code: [Double?]?
    let precipitation_probability: [Double?]?
    let precipitation: [Double?]?
}

private struct OpenMeteoForecastDaily: Decodable {
    let time: [String]?
    let weather_code: [Double?]?
    let temperature_2m_max: [Double?]?
    let temperature_2m_min: [Double?]?
    let precipitation_probability_max: [Double?]?
    let precipitation_sum: [Double?]?
}

private struct OpenMeteoAirQualityResponse: Decodable {
    let current: OpenMeteoAirQualityCurrent?
}

private struct OpenMeteoAirQualityCurrent: Decodable {
    let us_aqi: Double?
    let pm2_5: Double?
    let pm10: Double?
    let ozone: Double?
    let nitrogen_dioxide: Double?
}

import Foundation
import OSLog

final class WeatherService {
    static let logger = Logger(subsystem: "dev.danbao.glancepane", category: "weather")

    let cacheURL: URL
    let client: HTTPClient
    let now: () -> Date
    let persistence: Persistence

    init(
        cacheURL: URL,
        client: HTTPClient? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.cacheURL = cacheURL
        persistence = Persistence(cacheURL: cacheURL)
        self.now = now

        if let client {
            self.client = client
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 14
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.httpAdditionalHeaders = [
                "User-Agent": "GlancePane/\(Bundle.main.glancePaneShortVersion)"
            ]
            self.client = URLSessionHTTPClient(configuration: config)
        }
    }

    func loadCached(config: WeatherConfig) -> WeatherSnapshot? {
        guard let data = try? Data(contentsOf: cacheURL),
              var snapshot = try? JSONDecoder().decode(WeatherSnapshot.self, from: data),
              snapshot.provider == config.provider,
              snapshot.longitude.isFinite, snapshot.latitude.isFinite,
              cachedLocationMatchesConfig(snapshot, config: config.location)
        else { return nil }

        snapshot.isCached = true
        return snapshot
    }

    func fetch(config: AppConfig) async -> Result<WeatherSnapshot, WeatherFetchError> {
        let generation = await persistence.requestGeneration()
        guard !Task.isCancelled else {
            return .failure(.network("Weather refresh cancelled"))
        }
        guard config.weather.location.isConfigured else {
            return .failure(.setupRequired("Set a weather location in GlancePane Settings"))
        }

        switch config.weather.provider {
        case .qweather:
            return await fetchQWeather(config: config, generation: generation)
        case .openMeteo:
            return await fetchOpenMeteo(config: config, generation: generation)
        }
    }

    func cancelRequests() {
        persistence.cancelRequests()
    }

    func coordinatesMatch(
        cached: WeatherSnapshot,
        config: WeatherLocationConfig
    ) -> Bool {
        guard let longitude = config.longitude, let latitude = config.latitude else {
            return false
        }
        return abs(cached.longitude - longitude) < 0.0001
            && abs(cached.latitude - latitude) < 0.0001
    }

    func cachedLocationMatchesConfig(
        _ cached: WeatherSnapshot,
        config: WeatherLocationConfig
    ) -> Bool {
        if !config.name.isEmpty {
            return cached.locationName == config.name
        }
        return coordinatesMatch(cached: cached, config: config)
    }

    func compatibleCache(
        _ cached: WeatherSnapshot?,
        provider: WeatherProvider,
        location: ResolvedWeatherLocation
    ) -> WeatherSnapshot? {
        guard let cached,
              cached.provider == provider,
              abs(cached.longitude - location.longitude) < 0.0001,
              abs(cached.latitude - location.latitude) < 0.0001 else {
            return nil
        }
        return cached
    }

    func request<T: Decodable>(
        _ type: T.Type,
        apiHost: String,
        path: String,
        queryItems: [URLQueryItem],
        jwt: String
    ) async throws -> T {
        guard var components = URLComponents(string: Self.normalizedHost(apiHost)) else {
            throw URLError(.badURL)
        }

        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems

        guard let url = components.url else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.setValue(Self.authorizationHeader(jwt: jwt), forHTTPHeaderField: "Authorization")

        try Task.checkCancellation()
        let (data, response) = try await client.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        return try JSONDecoder().decode(type, from: data)
    }

    /// Open-Meteo endpoints are unauthenticated (no JWT, no Authorization header).
    func requestUnauthed<T: Decodable>(
        _ type: T.Type,
        host: String,
        path: String,
        queryItems: [URLQueryItem]
    ) async throws -> T {
        guard var components = URLComponents(string: Self.normalizedHost(host)) else {
            throw URLError(.badURL)
        }

        components.path = path
        components.queryItems = queryItems

        guard let url = components.url else {
            throw URLError(.badURL)
        }

        let request = URLRequest(url: url)
        try Task.checkCancellation()
        let (data, response) = try await client.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }

        return try JSONDecoder().decode(type, from: data)
    }

    static func normalizedHost(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        return "https://\(trimmed)"
    }

    static func doubleValue(_ value: String?) -> Double? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value.lowercased() != "n/a"
        else { return nil }
        return Double(value)
    }

    static func dateValue(_ value: String?) -> Date? {
        guard let value else { return nil }
        return DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mmXXXXX", timeZone: nil).date(from: value)
            ?? DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mm:ssXXXXX", timeZone: nil).date(from: value)
            ?? DateFormatter.cached(format: "yyyy-MM-dd", timeZone: nil).date(from: value)
            ?? ISO8601DateFormatter.cached().date(from: value)
    }

    // All mutable state is confined to queue. No HTTP client or caller closure
    // crosses this Sendable boundary; cancellation never waits for disk I/O.
    final class Persistence: @unchecked Sendable {
        private let queue = DispatchQueue(label: "dev.danbao.glancepane.weather-cache", qos: .utility)
        private let cacheURL: URL
        private var generation = 0
        private var cachedToken: CachedQWeatherToken?

        init(cacheURL: URL) { self.cacheURL = cacheURL }

        func cancelRequests() {
            queue.async { self.generation &+= 1 }
        }

        func requestGeneration() async -> Int {
            await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: self.generation) }
            }
        }

        func effectiveJWT(config: AppConfig, now: Date) async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result {
                        try WeatherService.effectiveJWT(config: config, now: now, cachedToken: &self.cachedToken)
                    })
                }
            }
        }

        func writeCache(_ snapshot: WeatherSnapshot, generation: Int) async {
            guard !Task.isCancelled else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                queue.async {
                    defer { continuation.resume() }
                    guard generation == self.generation else { return }
                    do {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        try SecureFileStore.write(encoder.encode(snapshot), to: self.cacheURL)
                    } catch {
                        WeatherService.logger.error(
                            "Failed to write weather cache: \(error.localizedDescription, privacy: .private)"
                        )
                    }
                }
            }
        }
    }
}

enum WeatherFetchError: Error, Equatable {
    case setupRequired(String)
    case network(String)
    case usingCache(WeatherSnapshot, String)
}

struct ResolvedWeatherLocation {
    let name: String
    let id: String?
    let longitude: Double
    let latitude: Double

    var weatherQuery: String {
        id ?? coordinateQuery
    }

    var coordinateQuery: String {
        "\(Self.format(longitude)),\(Self.format(latitude))"
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}

struct CachedQWeatherToken {
    let keyID: String
    let projectID: String
    let privateKeyPath: String
    let token: String
    let expiresAt: Date
}

enum WeatherServiceError: Error, LocalizedError {
    case setupRequired(String)
    case apiCode(String, String)
    case emptyResponse
    case noData
    case invalidPrivateKey(String)

    var errorDescription: String? {
        switch self {
        case .setupRequired(let message):
            return message
        case .apiCode(let code, let context):
            return "QWeather \(context) returned code \(code)"
        case .emptyResponse:
            return "QWeather returned no usable weather data"
        case .noData:
            return "QWeather returned no minute precipitation data"
        case .invalidPrivateKey(let message):
            return message
        }
    }
}

import AppKit
import Foundation

final class MockHTTPClient: HTTPClient {
    private let handler: (URLRequest) async throws -> (Data, URLResponse)

    init(handler: @escaping (URLRequest) async throws -> (Data, URLResponse)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await handler(request)
    }
}

@MainActor
final class MockLoginItemService: LoginItemManaging {
    var status: LoginItemStatus
    var setCalls: [Bool] = []

    init(status: LoginItemStatus) {
        self.status = status
    }

    func prepareForLaunch() async throws {}

    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        status = enabled ? .enabled : .disabled
    }

    func openSystemSettings() {}
}

@MainActor
final class MockAppService: AppServiceControlling {
    var appServiceStatus: AppServiceStatus
    var statusAfterRegister: AppServiceStatus
    var registerError: Error?
    var registerCalls = 0
    var unregisterCalls = 0
    var unregisterAndWaitCalls = 0
    private let suspendUnregisterAndWait: Bool
    private let unregisterError: Error?
    private let unregisterAndWaitError: Error?
    private var unregisterContinuation: CheckedContinuation<Void, Error>?
    private var statusAfterRegisterQueue: [AppServiceStatus]

    var hasPendingUnregister: Bool { unregisterContinuation != nil }

    init(
        status: AppServiceStatus,
        statusAfterRegister: AppServiceStatus = .enabled,
        statusAfterRegisterQueue: [AppServiceStatus] = [],
        registerError: Error? = nil,
        suspendUnregisterAndWait: Bool = false,
        unregisterError: Error? = nil,
        unregisterAndWaitError: Error? = nil
    ) {
        appServiceStatus = status
        self.statusAfterRegister = statusAfterRegister
        self.statusAfterRegisterQueue = statusAfterRegisterQueue
        self.registerError = registerError
        self.suspendUnregisterAndWait = suspendUnregisterAndWait
        self.unregisterError = unregisterError
        self.unregisterAndWaitError = unregisterAndWaitError
    }

    func registerService() throws {
        registerCalls += 1
        if let registerError {
            throw registerError
        }
        appServiceStatus = statusAfterRegisterQueue.isEmpty
            ? statusAfterRegister
            : statusAfterRegisterQueue.removeFirst()
    }

    func unregisterService() throws {
        unregisterCalls += 1
        if let unregisterError {
            throw unregisterError
        }
        if appServiceStatus == .notFound {
            throw NSError(
                domain: "ServiceManagement",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Job not found"]
            )
        }
        appServiceStatus = .notRegistered
    }

    func unregisterServiceAndWait() async throws {
        unregisterAndWaitCalls += 1
        if suspendUnregisterAndWait {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                unregisterContinuation = continuation
            }
            appServiceStatus = .notRegistered
            return
        }
        if let unregisterAndWaitError {
            throw unregisterAndWaitError
        }
        appServiceStatus = .notRegistered
    }

    func completePendingUnregister(throwing error: Error? = nil) {
        guard let continuation = unregisterContinuation else { return }
        unregisterContinuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume(returning: ())
        }
    }
}

actor MockNetworkProbe: NetworkProbing {
    private var calls = 0
    let latency: Double?

    var callCount: Int { calls }

    init(latency: Double?) {
        self.latency = latency
    }

    func measureLatency(host: String, port: UInt16, timeoutSeconds: TimeInterval) async -> Double? {
        calls += 1
        return latency
    }
}

actor MockCodexAccountClient: CodexAccountFetching {
    private let account: CodexAccountUsage
    private let startHandler: () async throws -> Void
    private let limitsHandler: () async throws -> CodexRateLimits
    private var startCalls = 0
    private var usageCalls = 0
    private var rateLimitCalls = 0
    private var stopCalls = 0

    init(
        account: CodexAccountUsage,
        rateLimits: CodexRateLimits,
        startDelayNanoseconds: UInt64 = 0
    ) {
        self.account = account
        self.startHandler = {
            if startDelayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: startDelayNanoseconds)
            }
        }
        self.limitsHandler = { rateLimits }
    }

    init(
        usage: CodexAccountUsage,
        startHandler: @escaping () async throws -> Void = {},
        limitsHandler: @escaping () async throws -> CodexRateLimits
    ) {
        self.account = usage
        self.startHandler = startHandler
        self.limitsHandler = limitsHandler
    }

    func start() async throws {
        startCalls += 1
        try await startHandler()
    }

    func fetchUsage() async throws -> CodexAccountUsage {
        usageCalls += 1
        return account
    }

    func fetchRateLimits() async throws -> CodexRateLimits {
        rateLimitCalls += 1
        return try await limitsHandler()
    }

    func stop() async {
        stopCalls += 1
    }

    func callCounts() -> (starts: Int, usage: Int, rateLimits: Int, stops: Int) {
        (startCalls, usageCalls, rateLimitCalls, stopCalls)
    }
}

final class MockSMCValueReader: SMCValueReading {
    var keys: Set<String>
    var values: [String: SMCEncodedValue]
    var valuesAfterReconnect: [String: SMCEncodedValue]?
    private(set) var availableKeysCallCount = 0
    private(set) var reconnectCallCount = 0

    init(keys: Set<String>, values: [String: SMCEncodedValue]) {
        self.keys = keys
        self.values = values
    }

    func availableKeys() -> Set<String> {
        availableKeysCallCount += 1
        return keys
    }

    func readValue(for key: String) -> SMCEncodedValue? {
        values[key]
    }

    func reconnect() {
        reconnectCallCount += 1
        if let valuesAfterReconnect {
            values = valuesAfterReconnect
            self.valuesAfterReconnect = nil
        }
    }
}

final class MockThermalCollector: ThermalCollecting {
    private(set) var sampleCallCount = 0
    private(set) var resetCallCount = 0

    func sample(enabled: Bool) -> ThermalStats {
        sampleCallCount += 1
        return ThermalStats(
            isEnabled: enabled,
            cpuTemperatureCelsius: 50,
            gpuTemperatureCelsius: nil,
            socTemperatureCelsius: nil,
            gpuUsage: nil,
            gpuFrequencyMHz: nil,
            fanSpeedRPM: nil,
            powerWatts: nil
        )
    }

    func resetConnection() {
        resetCallCount += 1
    }
}

actor CountingSystemMetricsSampler: SystemMetricsSampling {
    private(set) var sampleCount = 0

    func sample(config: AppConfig, force: Bool, at now: Date) async -> SystemSnapshot {
        sampleCount += 1
        var snapshot = SystemSnapshot.empty
        snapshot.capturedAt = now
        return snapshot
    }

    func handleSystemWake() async {}
}

actor ControlledSystemMetricsSampler: SystemMetricsSampling {
    private var continuations: [CheckedContinuation<SystemSnapshot, Never>] = []

    var requestCount: Int {
        continuations.count
    }

    func sample(config: AppConfig, force: Bool, at now: Date) async -> SystemSnapshot {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func handleSystemWake() async {}

    func completeRequest(at index: Int, with snapshot: SystemSnapshot) {
        continuations[index].resume(returning: snapshot)
    }
}

actor ControlledWeatherHTTPClient: HTTPClient {
    private(set) var forecastCount = 0
    private var pending: [Int: (URLRequest, CheckedContinuation<(Data, URLResponse), Error>)] = [:]

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        if request.url?.path == "/v1/forecast" {
            forecastCount += 1
            let number = forecastCount
            // Intentionally ignore cancellation to exercise obsolete completions.
            return try await withCheckedThrowingContinuation { pending[number] = (request, $0) }
        }
        return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":42}}")
    }

    func completeForecast(_ number: Int, temperature: Int) {
        guard let (request, continuation) = pending.removeValue(forKey: number) else { return }
        continuation.resume(with: Result {
            try httpResponse(for: request, json: """
            {"timezone":"UTC","current":{"time":"2026-07-25T12:00","temperature_2m":\(temperature),"weather_code":0}}
            """)
        })
    }
}

func yahooBatchJSON(symbol: String, price: Double) -> String {
    """
    {
      "quoteResponse": {
        "result": [
          {
            "symbol": "\(symbol)",
            "shortName": "\(symbol) Company",
            "regularMarketPrice": \(price),
            "regularMarketPreviousClose": \(price - 1),
            "currency": "USD",
            "marketState": "REGULAR"
          }
        ]
      }
    }
    """
}

func yahooChartJSON(symbol: String, price: Double) -> String {
    """
    {
      "chart": {
        "result": [
          {
            "meta": {
              "symbol": "\(symbol)",
              "shortName": "\(symbol)",
              "currency": "USD",
              "marketState": "REGULAR",
              "regularMarketPrice": \(price),
              "chartPreviousClose": \(price - 1)
            }
          }
        ]
      }
    }
    """
}

func httpResponse(
    for request: URLRequest,
    json: String,
    statusCode: Int = 200
) throws -> (Data, URLResponse) {
    guard let url = request.url,
          let response = HTTPURLResponse(
              url: url,
              statusCode: statusCode,
              httpVersion: "HTTP/1.1",
              headerFields: ["Content-Type": "application/json"]
          ) else {
        throw URLError(.badURL)
    }
    return (Data(json.utf8), response)
}

func makeCachedWeather(provider: WeatherProvider = .openMeteo) -> WeatherSnapshot {
    let base = makeWeatherSnapshot()
    return WeatherSnapshot(
        provider: provider, locationName: "Configured Location", locationID: nil,
        longitude: 13.4, latitude: 52.5, timeZoneIdentifier: "UTC",
        current: base.current, hourly: base.hourly, daily: base.daily,
        minutely: [], precipitationSummary: "No minute rain data", airQuality: base.airQuality,
        attributionURL: nil, updatedAt: Date(timeIntervalSince1970: 1_000),
        isCached: false, errorMessage: nil
    )
}

func matchingWeatherConfig(_ snapshot: WeatherSnapshot) -> WeatherConfig {
    var config = WeatherConfig.default
    config.provider = snapshot.provider
    config.location = WeatherLocationConfig(
        name: snapshot.locationName, longitude: snapshot.longitude, latitude: snapshot.latitude
    )
    return config
}

@MainActor
func makeWeatherTestModel(store: ConfigStore, client: HTTPClient) -> DashboardModel {
    var config = AppConfig.default
    config.pages.enabled = [.clock, .weather]
    config.market.enabled = false
    config.agents.codex.enabled = false
    config.system.enabledGroups = []
    config.system.processes.enabled = false
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.4, latitude: 52.5)
    return DashboardModel(
        config: config, configStore: store, displayManager: DisplayManager(),
        weatherService: WeatherService(cacheURL: store.weatherCacheURL, client: client)
    )
}

func smcFloat(_ value: Float) -> SMCEncodedValue {
    let bits = value.bitPattern
    return SMCEncodedValue(
        dataType: "flt ",
        bytes: [
            UInt8(bits & 0xFF),
            UInt8((bits >> 8) & 0xFF),
            UInt8((bits >> 16) & 0xFF),
            UInt8((bits >> 24) & 0xFF)
        ]
    )
}

func makeQuote(symbol: String, name: String) -> StockQuote {
    StockQuote(
        symbol: symbol,
        name: name,
        price: 100,
        change: 1,
        changePercent: 1,
        currency: "USD",
        marketState: "REGULAR",
        updatedAt: Date(timeIntervalSince1970: 100),
        isCached: false
    )
}

func makeDisplay(
    id: String,
    displayID: CGDirectDisplayID,
    name: String = "Display",
    width: CGFloat,
    height: CGFloat,
    scaleFactor: CGFloat = 1,
    isMain: Bool = false
) -> DisplayDescriptor {
    DisplayDescriptor(
        persistentID: id,
        displayID: displayID,
        name: name,
        frame: CGRect(x: 0, y: 0, width: width, height: height),
        scaleFactor: scaleFactor,
        isMain: isMain
    )
}

func makeSystemHistory(endingAt endDate: Date) -> SystemHistory {
    let samples = (0..<120).map { index in
        let phase = Double(index) / 12
        return SystemHistorySample(
            timestamp: endDate.addingTimeInterval(TimeInterval(index - 119) * 5),
            cpuUser: 0.22 + sin(phase) * 0.12,
            cpuSystem: 0.12 + cos(phase * 0.8) * 0.06,
            memoryUsage: 0.62 + sin(phase * 0.25) * 0.04,
            gpuUsage: 0.35 + sin(phase * 1.3) * 0.22,
            networkDownBytesPerSecond: 2_000_000 + max(0, sin(phase)) * 8_000_000,
            networkUpBytesPerSecond: 300_000 + max(0, cos(phase * 0.7)) * 1_200_000,
            storageReadBytesPerSecond: max(0, sin(phase * 1.8)) * 18_000_000,
            storageWriteBytesPerSecond: max(0, cos(phase * 1.1)) * 7_000_000,
            temperatureCelsius: 50 + sin(phase * 0.45) * 5,
            powerWatts: 10 + max(0, sin(phase * 0.6)) * 9
        )
    }
    return SystemHistory(samples: samples, windowSeconds: 600)
}

func makeCodexAccountUsage(endingAt endDate: Date) -> CodexAccountUsage {
    let calendar = Calendar.current
    let dailyUsage = (0..<14).compactMap { index -> CodexDailyUsage? in
        guard let date = calendar.date(byAdding: .day, value: index - 13, to: endDate) else { return nil }
        let tokens = Int64((index + 2) * (index.isMultiple(of: 3) ? 6_200_000 : 3_100_000))
        return CodexDailyUsage(date: CodexDailyUsage.dateKey(for: date, calendar: calendar), tokens: tokens)
    }
    return CodexAccountUsage(
        lifetimeTokens: 25_300_000_000,
        peakDailyTokens: dailyUsage.map(\.tokens).max(),
        longestRunningTurnSeconds: 4_820,
        currentStreakDays: 17,
        longestStreakDays: 42,
        dailyUsage: dailyUsage
    )
}

func makeCodexSession(
    id: String,
    project: String,
    model: String,
    contextPercent: Int,
    updatedAt: Date,
    isActive: Bool
) -> CodexSessionUsage {
    let contextWindow: Int64 = 200_000
    let contextTokens = contextWindow * Int64(contextPercent) / 100
    return CodexSessionUsage(
        id: id,
        projectName: project,
        model: model,
        updatedAt: updatedAt,
        contextTokens: contextTokens,
        contextWindow: contextWindow,
        inputTokens: max(0, contextTokens - 4_200),
        cachedInputTokens: max(0, contextTokens * 7 / 10),
        outputTokens: 3_600,
        reasoningOutputTokens: 600,
        sessionTotalTokens: 91_600_000,
        isActive: isActive
    )
}

func makeWeatherSnapshot() -> WeatherSnapshot {
    let hourlyConditions: [(String, String)] = [("晴", "100"), ("多云", "101"), ("小雨", "305")]
    var hourly: [HourlyWeather] = []
    hourly.reserveCapacity(12)
    for index in 0..<12 {
        let condition = hourlyConditions[index % hourlyConditions.count]
        hourly.append(
            HourlyWeather(
                forecastAt: Date(timeIntervalSince1970: 200 + Double(index * 3_600)),
                temperatureCelsius: 29 - Double(index % 4),
                condition: condition.0,
                icon: condition.1,
                precipitationProbabilityPercent: index.isMultiple(of: 3) ? 60 : 15,
                precipitationMillimeters: index.isMultiple(of: 3) ? 0.4 : 0
            )
        )
    }
    let rainStart = Date().addingTimeInterval(600)
    var minutely: [MinutelyPrecipitation] = []
    for index in 0..<24 {
        let forecastAt = rainStart.addingTimeInterval(Double(index * 300))
        let precipitation = index < 2 ? 0.0 : Swift.min(0.1, Double(index - 1) * 0.01)
        minutely.append(
            MinutelyPrecipitation(
                forecastAt: forecastAt,
                precipitationMillimeters: precipitation,
                type: "rain"
            )
        )
    }

    return WeatherSnapshot(
        provider: .qweather,
        locationName: "Sample District",
        locationID: "sample-location",
        longitude: 120,
        latitude: 30,
        timeZoneIdentifier: nil,
        current: CurrentWeather(
            observedAt: Date(timeIntervalSince1970: 100),
            temperatureCelsius: 28,
            feelsLikeCelsius: 30,
            condition: "多云",
            icon: "101",
            humidityPercent: 70,
            windDirection: "东风",
            windSpeedKph: 12,
            precipitationMillimeters: 0
        ),
        hourly: hourly,
        daily: makeDailyForecast(),
        minutely: minutely,
        precipitationSummary: "Rain soon",
        airQuality: AirQuality(
            aqi: 42,
            category: "Good",
            primaryPollutantName: "PM2.5",
            pm25: 11,
            pm10: 18,
            ozone: 45,
            nitrogenDioxide: 8
        ),
        attributionURL: "https://www.qweather.com",
        updatedAt: Date(timeIntervalSince1970: 400),
        isCached: false,
        errorMessage: nil
    )
}

func makeDailyForecast() -> [DailyWeather] {
    let conditions: [(String, String)] = [("晴", "100"), ("多云", "101"), ("小雨", "305"), ("阵雨", "300")]
    var forecast: [DailyWeather] = []
    forecast.reserveCapacity(7)
    for index in 0..<7 {
        let pair = conditions[index % conditions.count]
        forecast.append(
            DailyWeather(
                date: Date().addingTimeInterval(Double(index * 86_400)),
                tempMax: 30 - Double(index % 3),
                tempMin: 22 - Double(index % 4),
                condition: pair.0,
                icon: pair.1,
                precipitationProbabilityPercent: index.isMultiple(of: 2) ? 60 : 10,
                precipitationMillimeters: index.isMultiple(of: 2) ? 0.5 : 0
            )
        )
    }
    return forecast
}

func makeDryWeatherSnapshot() -> WeatherSnapshot {
    let base = makeWeatherSnapshot()
    let start = Date().addingTimeInterval(300)
    let minutely = (0..<24).map { index in
        MinutelyPrecipitation(
            forecastAt: start.addingTimeInterval(TimeInterval(index * 300)),
            precipitationMillimeters: 0,
            type: "rain"
        )
    }

    return WeatherSnapshot(
        provider: base.provider,
        locationName: base.locationName,
        locationID: base.locationID,
        longitude: base.longitude,
        latitude: base.latitude,
        timeZoneIdentifier: base.timeZoneIdentifier,
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: minutely,
        precipitationSummary: "未来两小时无降水",
        airQuality: base.airQuality,
        attributionURL: base.attributionURL,
        updatedAt: Date(),
        isCached: false,
        errorMessage: nil
    )
}

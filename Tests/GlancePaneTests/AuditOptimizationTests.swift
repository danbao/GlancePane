import Darwin
import Foundation

func auditOptimizationTestCases() -> [TestCase] {
    [
        TestCase("process cpu percent converts Apple Silicon Mach timebase") {
            try testProcessCPUPercentAppleSiliconTimebase()
        },
        TestCase("network collector byte delta handles 32-bit counter rollover") {
            try testNetworkByteDeltaRollover()
        },
        TestCase("weather wind direction handles negative and non-finite angles") {
            try testWeatherWindDirectionBounds()
        },
        TestCase("weather dominant pollutant scales concentrations against reference thresholds") {
            try testWeatherDominantPollutantNormalization()
        },
        TestCase("qweather rejects insecure HTTP apiHost and parses PKCS8 v2 keys") {
            try await testQWeatherHTTPSAndPKCS8V2Parsing()
        },
        TestCase("qweather air quality tolerates duplicate pollutant codes") {
            try await testQWeatherDuplicatePollutantCodes()
        },
        TestCase("stock cache handles duplicate symbols and preserves configured order") {
            try testStockCacheDuplicateAndOrdering()
        },
        TestCase("codex daily usage aggregates duplicate date buckets without crashing") {
            try testCodexDailyUsageDuplicateBuckets()
        },
        TestCase("numeric formatters handle negative prices and non-finite inputs safely") {
            try testNumericFormatterSafety()
        },
        TestCase("secure file store writes atomically with 0600 permissions") {
            try testSecureFileStoreAtomicPermissions()
        },
        TestCase("showing weather page respects refresh interval instead of forcing refetch") {
            try await testShowWeatherPageRespectsRefreshInterval()
        },
        TestCase("hiding market page stops stock polling and updates status") {
            try await testHidingMarketPageStopsPolling()
        },
        TestCase("dashboard presentation inactive pauses sampling until resumed") {
            try await testDashboardPresentationPauseAndResume()
        },
        TestCase("settings draft text fields allow spaces and commas until committed") {
            try await testSettingsDraftEditingAndDisconnectedDisplay()
        },
        TestCase("network probe respects immediate Task cancellation") {
            try await testNetworkProbeTaskCancellation()
        },
        TestCase("login item coordinator defers termination until upgrade refresh completes") {
            try await testLoginItemCoordinatorDefersTerminationUntilUpgradeCompletes()
        },
        TestCase("login item coordinator bounds termination wait on hung upgrade refresh") {
            try await testLoginItemCoordinatorTimesOutBoundedOnHungTermination()
        },
        TestCase("watchdog monitor recovers immediately on process exit with suppression and cooldown") {
            try testWatchdogMonitorRecoversImmediatelyOnProcessExitAndRespectsSuppressionAndCooldown()
        },
        TestCase("watchdog monitor detects real child process exit via kqueue DispatchSource") {
            try await testWatchdogMonitorRealProcessExitNotification()
        }
    ]
}

private func testProcessCPUPercentAppleSiliconTimebase() throws {
    // 24 MHz Apple Silicon timebase: 125 / 3 ns per tick -> 24_000_000 ticks = 1.0s CPU time.
    let singleCoreFull = ProcessCollector.cpuPercent(
        current: 24_000_000,
        previous: 0,
        elapsedSeconds: 1.0,
        timebaseNumer: 125,
        timebaseDenom: 3
    )
    try auditExpect(abs(singleCoreFull - 100.0) < 0.001, "24M ticks in 1s at 125/3 timebase must equal 100%, got \(singleCoreFull)")

    let halfCore = ProcessCollector.cpuPercent(
        current: 36_000_000,
        previous: 12_000_000,
        elapsedSeconds: 2.0,
        timebaseNumer: 125,
        timebaseDenom: 3
    )
    try auditExpect(abs(halfCore - 50.0) < 0.001, "24M ticks in 2s at 125/3 timebase must equal 50%, got \(halfCore)")

    let zeroDenom = ProcessCollector.cpuPercent(
        current: 100,
        previous: 0,
        elapsedSeconds: 1.0,
        timebaseNumer: 125,
        timebaseDenom: 0
    )
    try auditExpectEqual(zeroDenom, 0)
}

private func testNetworkByteDeltaRollover() throws {
    let base = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 1_000,
        txBytes: 200,
        rxPackets: 10,
        txPackets: 4,
        uptime: 10.0
    )
    let next = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 1_500,
        txBytes: 350,
        rxPackets: 12,
        txPackets: 6,
        uptime: 11.0
    )
    let ordinary = NetworkCollector.rates(from: base, to: next)
    try auditExpectEqual(ordinary?.down, 500)
    try auditExpectEqual(ordinary?.up, 150)

    let before32BitBoundary = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: UInt64(UInt32.max) - 99,
        txBytes: 1_000,
        rxPackets: 1_000_000,
        txPackets: 500,
        uptime: 20.0
    )
    let after32BitBoundary = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: UInt64(UInt32.max) + 251,
        txBytes: 1_200,
        rxPackets: 1_000_002,
        txPackets: 502,
        uptime: 21.0
    )
    let crossing = NetworkCollector.rates(from: before32BitBoundary, to: after32BitBoundary)
    try auditExpectEqual(crossing?.down, 350)
    try auditExpectEqual(crossing?.up, 200)

    let resetSample = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 250,
        txBytes: 1_200,
        rxPackets: 1_000_005,
        txPackets: 502,
        uptime: 22.0
    )
    try auditExpect(NetworkCollector.rates(from: after32BitBoundary, to: resetSample) == nil, "backward 64-bit byte counter must return nil")
}

private func testWeatherWindDirectionBounds() throws {
    try auditExpectEqual(WeatherService.windDirectionText(0), "N")
    try auditExpectEqual(WeatherService.windDirectionText(180), "S")
    try auditExpectEqual(WeatherService.windDirectionText(-10), "N")
    try auditExpectEqual(WeatherService.windDirectionText(-90), "W")
    try auditExpectEqual(WeatherService.windDirectionText(720), "N")
    try auditExpectEqual(WeatherService.windDirectionText(.nan), nil)
    try auditExpectEqual(WeatherService.windDirectionText(.infinity), nil)
    try auditExpectEqual(WeatherService.weatherCodeIcon(.nan), nil)
    try auditExpectEqual(WeatherService.wmoConditionText(.infinity), "N/A")
    try auditExpectEqual(WeatherService.usAqiCategory(.nan), AirQuality.unknownCategory)
}

private func testWeatherDominantPollutantNormalization() throws {
    // PM2.5 at 45 ug/m3 (ratio ~1.27) is much worse than Ozone at 50 ug/m3 (ratio ~0.36).
    let dominant = WeatherService.dominantPollutant(
        pm25: 45,
        pm10: 50,
        ozone: 50,
        nitrogenDioxide: 20
    )
    try auditExpectEqual(dominant, "PM2.5")

    let ozoneDominant = WeatherService.dominantPollutant(
        pm25: 5,
        pm10: 10,
        ozone: 180,
        nitrogenDioxide: 15
    )
    try auditExpectEqual(ozoneDominant, "Ozone")
}

private func testQWeatherHTTPSAndPKCS8V2Parsing() async throws {
    try auditExpect(!WeatherService.isSecureQWeatherHost("http://api.example.test"), "HTTP QWeather host must be rejected")
    try auditExpect(WeatherService.isSecureQWeatherHost("https://api.example.test"), "HTTPS QWeather host must be allowed")
    try auditExpect(WeatherService.isSecureQWeatherHost("api.example.test"), "bare QWeather host defaults to HTTPS")

    let directory = try makeAuditTempDirectory("qweather-https-check")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.4, latitude: 52.5)
    config.weather.qweather.apiHost = "http://insecure.example.test"

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: AuditHTTPClient { _ in
        throw URLError(.badURL)
    })
    let result = await service.fetch(config: config)
    guard case .failure(.setupRequired(let message)) = result else {
        throw TestFailure(message: "insecure HTTP host must fail with setupRequired, got \(result)", file: #fileID, line: #line)
    }
    try auditExpect(message.contains("HTTPS"), "error message should mention HTTPS")

    // Construct a synthetic PKCS#8 v2 DER containing OID 1.3.101.112, 32-byte private key,
    // and trailing public key bytes deliberately containing 0x04 0x20.
    let expectedSeed = Data((0..<32).map { UInt8($0 + 1) })
    var pkcs8v2 = Data([0x30, 0x51, 0x02, 0x01, 0x01, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20])
    pkcs8v2.append(expectedSeed)
    // Trailing public key containing decoy 0x04 0x20 + 32 bytes
    pkcs8v2.append(contentsOf: [0x81, 0x23, 0x00, 0x04, 0x20])
    pkcs8v2.append(Data(repeating: 0xAA, count: 32))

    let extracted = WeatherService.ed25519RawPrivateKey(fromPKCS8DER: pkcs8v2)
    try auditExpectEqual(extracted, expectedSeed)
}

private func testQWeatherDuplicatePollutantCodes() async throws {
    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    let directory = try makeAuditTempDirectory("qweather-dup-pollutants")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    let client = AuditHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            return try auditHTTPResponse(for: request, json: "{\"code\":\"200\",\"now\":{\"temp\":\"22\",\"text\":\"晴\",\"icon\":\"100\"}}")
        case "/v7/weather/24h":
            return try auditHTTPResponse(for: request, json: "{\"code\":\"200\",\"hourly\":[]}")
        case "/v7/weather/7d":
            return try auditHTTPResponse(for: request, json: "{\"code\":\"200\",\"daily\":[]}")
        case "/v7/minutely/5m":
            return try auditHTTPResponse(for: request, json: "{\"code\":\"204\"}")
        case "/airquality/v1/current/39.92/116.41":
            return try auditHTTPResponse(
                for: request,
                json: """
                {
                  "indexes": [{"code":"us-epa","aqi":42,"category":"Good"}],
                  "pollutants": [
                    {"code":"pm2p5","name":"PM 2.5","concentration":{"value":12.0}},
                    {"code":"pm2p5","name":"PM 2.5","concentration":{"value":99.0}}
                  ]
                }
                """
            )
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)
    guard case .success(let snapshot) = result else {
        throw TestFailure(message: "duplicate pollutant codes must not fail or trap, got \(result)", file: #fileID, line: #line)
    }
    try auditExpectEqual(snapshot.airQuality?.pm25, 12.0)
}

private func testStockCacheDuplicateAndOrdering() throws {
    let directory = try makeAuditTempDirectory("stock-cache-order")
    let cacheURL = directory.appendingPathComponent("stock-cache.json")
    let now = Date(timeIntervalSince1970: 1_000)
    let snapshot = StockSnapshot(
        quotes: [
            StockQuote(symbol: "NVDA", name: "NVIDIA", price: 120, change: 2, changePercent: 1.5, currency: "USD", marketState: "REGULAR", updatedAt: now, isCached: false),
            StockQuote(symbol: "AAPL", name: "Apple", price: 210, change: 1, changePercent: 0.5, currency: "USD", marketState: "REGULAR", updatedAt: now, isCached: false),
            StockQuote(symbol: "AAPL", name: "Apple Duplicate", price: 999, change: 0, changePercent: 0, currency: "USD", marketState: "REGULAR", updatedAt: now, isCached: false)
        ],
        fetchedAt: now
    )
    try SecureFileStore.write(try JSONEncoder().encode(snapshot), to: cacheURL)

    let service = StockService(cacheURL: cacheURL)
    let loaded = service.loadCached(symbols: ["AAPL", "NVDA"])
    try auditExpectEqual(loaded.map(\.symbol), ["AAPL", "NVDA"])
    try auditExpectEqual(loaded.first?.price, 210)
    try auditExpect(loaded.allSatisfy(\.isCached), "loaded cache items must be marked cached")
}

private func testCodexDailyUsageDuplicateBuckets() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = calendar.date(from: DateComponents(year: 2026, month: 7, day: 13, hour: 10))!
    let account = CodexAccountUsage(
        lifetimeTokens: 1_000,
        peakDailyTokens: 500,
        longestRunningTurnSeconds: 60,
        currentStreakDays: 2,
        longestStreakDays: 3,
        dailyUsage: [
            CodexDailyUsage(date: "2026-07-13", tokens: 200),
            CodexDailyUsage(date: "2026-07-13", tokens: 150)
        ]
    )
    let recent = account.recentDailyUsage(days: 3, now: now, calendar: calendar)
    try auditExpectEqual(recent.last?.tokens, 350)
}

private func testNumericFormatterSafety() throws {
    try auditExpectEqual((-1_250.55).formattedPrice(), "-" + (1_250.55).formattedPrice())
    try auditExpectEqual(Double.nan.formattedPrice(), "0.00")
    try auditExpectEqual(Double.infinity.formattedBytesPerSecond(), "0 KB/s")
    try auditExpectEqual(Double.nan.formattedTemperature(unit: .celsius), "N/A")
    try auditExpect(!UInt64.max.formattedBytes().isEmpty, "UInt64.max formatting must not trap")
}

private func testSecureFileStoreAtomicPermissions() throws {
    let directory = try makeAuditTempDirectory("secure-store-atomic")
    let targetURL = directory.appendingPathComponent("exported-config.json")
    try SecureFileStore.write(Data("{\"ok\":true}".utf8), to: targetURL, secureParent: false)

    let attrs = try FileManager.default.attributesOfItem(atPath: targetURL.path)
    let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
    try auditExpectEqual(permissions, 0o600)
    try auditExpectEqual(try String(contentsOf: targetURL, encoding: .utf8), "{\"ok\":true}")

    let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    try auditExpectEqual(remaining, ["exported-config.json"])
}

@MainActor
private func testShowWeatherPageRespectsRefreshInterval() async throws {
    let directory = try makeAuditTempDirectory("weather-page-interval")
    let store = ConfigStore(configDirectoryURL: directory)
    let counter = AuditRequestCounter()
    let client = AuditHTTPClient { request in
        if request.url?.host == "api.open-meteo.com" {
            await counter.increment()
            return try auditHTTPResponse(
                for: request,
                json: "{\"timezone\":\"UTC\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":20,\"weather_code\":0}}"
            )
        }
        return try auditHTTPResponse(for: request, json: "{\"current\":{\"us_aqi\":25}}")
    }

    var config = AppConfig.default
    config.pages.enabled = [.clock, .weather]
    config.market.enabled = false
    config.agents.codex.enabled = false
    config.system.enabledGroups = []
    config.system.processes.enabled = false
    config.weather.refreshIntervalSeconds = 600
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.4, latitude: 52.5)

    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        weatherService: WeatherService(cacheURL: store.weatherCacheURL, client: client)
    )
    defer { model.stop() }
    model.start()

    try await auditEventually { model.weatherStatus == .live }
    let initialCount = await counter.value
    try auditExpectEqual(initialCount, 1)

    model.showPage(.clock)
    model.showPage(.weather)
    model.showPage(.clock)
    model.showPage(.weather)
    try await Task.sleep(nanoseconds: 60_000_000)

    let afterNavigationCount = await counter.value
    try auditExpectEqual(afterNavigationCount, 1)
}

@MainActor
private func testHidingMarketPageStopsPolling() async throws {
    let directory = try makeAuditTempDirectory("market-hidden-stops")
    let store = ConfigStore(configDirectoryURL: directory)
    let counter = AuditRequestCounter()
    let client = AuditHTTPClient { request in
        await counter.increment()
        return try auditHTTPResponse(
            for: request,
            json: "{\"quoteResponse\":{\"result\":[{\"symbol\":\"AAPL\",\"shortName\":\"Apple\",\"regularMarketPrice\":200,\"regularMarketChange\":1,\"regularMarketChangePercent\":0.5,\"currency\":\"USD\",\"marketState\":\"REGULAR\"}]}}"
        )
    }

    var config = AppConfig.default
    config.pages.enabled = [.clock]
    config.market.enabled = true
    config.market.symbols = ["AAPL"]
    config.agents.codex.enabled = false
    config.system.enabledGroups = []
    config.system.processes.enabled = false

    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        stockService: StockService(cacheURL: store.stockCacheURL, client: client)
    )
    defer { model.stop() }
    model.start()
    try await Task.sleep(nanoseconds: 60_000_000)

    try auditExpectEqual(model.stockStatus, .hidden)
    let hiddenCount = await counter.value
    try auditExpectEqual(hiddenCount, 0)

    model.setPage(.market, enabled: true)
    try await auditEventually { model.stockStatus == .live }
    let enabledCount = await counter.value
    try auditExpect(enabledCount >= 1, "enabling market page must fetch quotes")
}

@MainActor
private func testDashboardPresentationPauseAndResume() async throws {
    let directory = try makeAuditTempDirectory("presentation-pause")
    let store = ConfigStore(configDirectoryURL: directory)
    let sampler = AuditCountingMetricsSampler()

    var config = AppConfig.default
    config.pages.enabled = [.clock]
    config.market.enabled = false
    config.agents.codex.enabled = false
    config.system.enabledGroups = [.vitals]
    config.system.processes.enabled = false

    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        metricsService: sampler
    )
    defer { model.stop() }

    model.setPresentationActive(false)
    model.start()
    try await Task.sleep(nanoseconds: 80_000_000)
    let initialCount = await sampler.sampleCount
    try auditExpectEqual(initialCount, 0)

    model.setPresentationActive(true)
    try await auditEventually { await sampler.sampleCount >= 1 }
    let activeCount = await sampler.sampleCount

    model.setPresentationActive(false)
    try await Task.sleep(nanoseconds: 80_000_000)
    let pausedCount = await sampler.sampleCount
    try auditExpectEqual(pausedCount, activeCount)
}

@MainActor
private func testSettingsDraftEditingAndDisconnectedDisplay() async throws {
    var savedConfigs: [AppConfig] = []
    var initial = AppConfig.default
    initial.display = DisplayConfig(targetID: "missing-display-uuid", targetName: "Desk Mini")
    let model = SettingsViewModel(
        config: initial,
        displays: [],
        loginStatus: .disabled,
        onConfigChange: { savedConfigs.append($0) },
        onLoginChange: { _ in },
        onOpenLoginSettings: {},
        onOpenConfigFolder: {},
        onImportConfig: {},
        onExportConfig: {},
        onResetConfig: {}
    )

    try auditExpectEqual(model.disconnectedConfiguredDisplay?.id, "missing-display-uuid")
    try auditExpectEqual(model.disconnectedConfiguredDisplay?.label, "Unavailable: Desk Mini")

    // Typing spaces and commas into draft properties must not save or normalize mid-edit.
    model.draftWeatherLocationName = "San "
    try auditExpectEqual(model.draftWeatherLocationName, "San ")
    try auditExpectEqual(savedConfigs.count, 0)

    model.draftWeatherLocationName = "San Francisco"
    model.draftMarketSymbols = "AAPL, "
    try auditExpectEqual(model.draftMarketSymbols, "AAPL, ")
    try auditExpectEqual(savedConfigs.count, 0)

    model.draftMarketSymbols = "AAPL, nvda"
    model.commitAllDrafts()
    try auditExpectEqual(savedConfigs.count, 1)
    try auditExpectEqual(model.config.weather.location.name, "San Francisco")
    try auditExpectEqual(model.config.market.symbols, ["AAPL", "NVDA"])
    try auditExpectEqual(model.draftMarketSymbols, "AAPL, NVDA")
}

private func testNetworkProbeTaskCancellation() async throws {
    let probe = NetworkProbeService()
    let started = Date()
    let task = Task {
        await probe.measureLatency(host: "192.0.2.1", port: 443, timeoutSeconds: 10)
    }
    try await Task.sleep(nanoseconds: 50_000_000)
    task.cancel()
    let result = await task.value
    let elapsed = Date().timeIntervalSince(started)
    try auditExpectEqual(result, nil)
    try auditExpect(elapsed < 2.0, "cancelled network probe must finish quickly instead of waiting for 10s timeout (took \(elapsed)s)")
}

private actor AuditRequestCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private actor AuditCountingMetricsSampler: SystemMetricsSampling {
    private(set) var sampleCount = 0

    func sample(config: AppConfig, force: Bool, at now: Date) async -> SystemSnapshot {
        sampleCount += 1
        var snapshot = SystemSnapshot.empty
        snapshot.capturedAt = now
        return snapshot
    }

    func handleSystemWake() async {}
}

private final class AuditHTTPClient: HTTPClient {
    private let handler: (URLRequest) async throws -> (Data, URLResponse)

    init(handler: @escaping (URLRequest) async throws -> (Data, URLResponse)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await handler(request)
    }
}

@MainActor
private final class AuditMockAppService: AppServiceControlling {
    var appServiceStatus: AppServiceStatus
    var registerCalls = 0
    var unregisterCalls = 0
    private let suspendUnregisterAndWait: Bool
    private var unregisterContinuation: CheckedContinuation<Void, Error>?

    var hasPendingUnregister: Bool { unregisterContinuation != nil }

    init(status: AppServiceStatus, suspendUnregisterAndWait: Bool = false) {
        appServiceStatus = status
        self.suspendUnregisterAndWait = suspendUnregisterAndWait
    }

    func registerService() throws {
        registerCalls += 1
        appServiceStatus = .enabled
    }

    func unregisterService() throws {
        unregisterCalls += 1
        appServiceStatus = .notRegistered
    }

    func unregisterServiceAndWait() async throws {
        if suspendUnregisterAndWait {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                unregisterContinuation = continuation
            }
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

@MainActor
private func testLoginItemCoordinatorDefersTerminationUntilUpgradeCompletes() async throws {
    let directory = try makeAuditTempDirectory("coordinator-defer-quit")
    let versionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

    let watchdog = AuditMockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: AuditMockAppService(status: .notRegistered),
        registrationVersionURL: versionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.4+12",
        registrationRetryDelaysNanoseconds: [0],
        retrySleep: { _ in }
    )
    let coordinator = LoginItemLaunchCoordinator(
        service: service,
        terminationTimeoutNanoseconds: 60_000_000_000
    )

    var recordedError: Error?
    var observedStatuses: [LoginItemStatus] = []
    coordinator.startPreparation(
        onError: { recordedError = $0 },
        onStatusUpdate: { observedStatuses.append($0) }
    )

    try await auditEventually { watchdog.hasPendingUnregister }

    var replies: [Bool] = []
    let immediate = coordinator.shouldTerminateImmediately { replies.append($0) }
    try auditExpect(!immediate, "termination should defer while watchdog upgrade refresh is in flight")
    try auditExpect(replies.isEmpty, "termination reply should wait for upgrade refresh to complete")

    watchdog.completePendingUnregister()
    try await auditEventually { !coordinator.isPreparing && replies.count == 1 }

    try auditExpect(recordedError == nil, "upgrade refresh should succeed without error")
    try auditExpectEqual(replies, [true])
    try auditExpectEqual(watchdog.registerCalls, 1)
    try auditExpectEqual(service.status, .enabled)
    try auditExpectEqual(observedStatuses, [.enabled])
    try auditExpectEqual(try String(contentsOf: versionURL, encoding: .utf8), "0.4.4+12")
    try auditExpect(
        !FileManager.default.fileExists(atPath: pendingURL.path),
        "completed upgrade refresh should clear pending marker before exit"
    )

    let immediateAfterFinish = coordinator.shouldTerminateImmediately { replies.append($0) }
    try auditExpect(immediateAfterFinish, "termination should proceed immediately once preparation has finished")
    try auditExpectEqual(replies, [true])
}

@MainActor
private func testLoginItemCoordinatorTimesOutBoundedOnHungTermination() async throws {
    let directory = try makeAuditTempDirectory("coordinator-timeout-quit")
    let versionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

    let watchdog = AuditMockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: AuditMockAppService(status: .notRegistered),
        registrationVersionURL: versionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.4+12"
    )

    var timeoutContinuation: CheckedContinuation<Void, Error>?
    let coordinator = LoginItemLaunchCoordinator(
        service: service,
        terminationTimeoutNanoseconds: 5_000_000_000,
        sleep: { _ in
            try await withCheckedThrowingContinuation { continuation in
                timeoutContinuation = continuation
            }
        }
    )

    coordinator.startPreparation(onError: { _ in }, onStatusUpdate: { _ in })
    try await auditEventually { watchdog.hasPendingUnregister }

    var replies: [Bool] = []
    let firstImmediate = coordinator.shouldTerminateImmediately { replies.append($0) }
    let secondImmediate = coordinator.shouldTerminateImmediately { replies.append($0) }
    try auditExpect(!firstImmediate, "first quit request should defer")
    try auditExpect(!secondImmediate, "duplicate quit request should also defer")
    try await auditEventually { timeoutContinuation != nil }

    timeoutContinuation?.resume(returning: ())
    timeoutContinuation = nil
    try await auditEventually { replies.count == 1 }

    try auditExpectEqual(replies, [true])
    try auditExpectEqual(
        try String(contentsOf: pendingURL, encoding: .utf8),
        "0.4.4+12"
    )

    watchdog.completePendingUnregister()
    try await auditEventually { !coordinator.isPreparing }
    try auditExpectEqual(replies, [true])
}

private func testWatchdogMonitorRecoversImmediatelyOnProcessExitAndRespectsSuppressionAndCooldown() throws {
    let directory = try makeAuditTempDirectory("watchdog-monitor-exit")
    let policy = RelaunchPolicy(configDirectoryURL: directory, sessionIdentifier: 99)
    let appURL = directory.appendingPathComponent("GlancePane.app", isDirectory: true)

    var runningPIDs: [pid_t] = [101]
    var uptime: TimeInterval = 100
    var openCalls = 0
    var nextLaunchedPID: pid_t = 102
    var exitHandlers: [pid_t: () -> Void] = [:]

    final class ObserverToken {}

    let monitor = WatchdogMonitor(
        relaunchPolicy: policy,
        runningProcessIDs: { runningPIDs },
        applicationURL: { appURL },
        openApplication: { _, completion in
            openCalls += 1
            let launched = nextLaunchedPID
            nextLaunchedPID += 1
            runningPIDs = [launched]
            completion(launched)
        },
        observeProcessExit: { pid, onExit in
            exitHandlers[pid] = onExit
            return ObserverToken()
        },
        minimumRelaunchInterval: 5,
        now: { uptime }
    )

    try auditExpectEqual(WatchdogMonitor.pollInterval, 5)

    monitor.check()
    try auditExpectEqual(monitor.watchedProcessID, 101)
    try auditExpectEqual(openCalls, 0)

    // Simulate kqueue NOTE_EXIT arriving before LaunchServices removes the exited PID.
    exitHandlers[101]?()
    try auditExpectEqual(openCalls, 1)
    try auditExpectEqual(monitor.watchedProcessID, 102)

    // Crash within the 5-second cooldown should wait for the next check instead of tight-looping.
    uptime = 101
    runningPIDs = []
    exitHandlers[102]?()
    try auditExpectEqual(openCalls, 1)

    // Once cooldown elapses, the 5-second periodic check recovers cleanly.
    uptime = 105
    monitor.check()
    try auditExpectEqual(openCalls, 2)
    try auditExpectEqual(monitor.watchedProcessID, 103)

    // Explicit quit writes suppress-relaunch before exit; NOTE_EXIT must not relaunch.
    try policy.suppress()
    uptime = 120
    runningPIDs = []
    exitHandlers[103]?()
    try auditExpectEqual(openCalls, 2)
    monitor.stop()
}

@MainActor
private func testWatchdogMonitorRealProcessExitNotification() async throws {
    let directory = try makeAuditTempDirectory("watchdog-real-kqueue")
    let policy = RelaunchPolicy(configDirectoryURL: directory, sessionIdentifier: 100)
    let appURL = directory.appendingPathComponent("GlancePane.app", isDirectory: true)

    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sh")
    child.arguments = ["-c", "sleep 0.25"]
    child.standardOutput = FileHandle.nullDevice
    child.standardError = FileHandle.nullDevice
    try child.run()
    defer {
        if child.isRunning {
            child.terminate()
        }
        child.waitUntilExit()
    }
    let pid = child.processIdentifier

    var relaunched = false
    let monitor = WatchdogMonitor(
        relaunchPolicy: policy,
        runningProcessIDs: { child.isRunning ? [pid] : [] },
        applicationURL: { appURL },
        openApplication: { _, completion in
            relaunched = true
            completion(nil)
        }
    )
    defer { monitor.stop() }

    monitor.check()
    try auditExpectEqual(monitor.watchedProcessID, pid)

    try await auditEventually(timeoutSeconds: 3.0) { relaunched }
    try auditExpect(relaunched, "kqueue DispatchSourceProcess should trigger immediate relaunch on child exit")
}

private func auditHTTPResponse(for request: URLRequest, json: String, statusCode: Int = 200) throws -> (Data, URLResponse) {
    guard let url = request.url,
          let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil) else {
        throw URLError(.badURL)
    }
    return (Data(json.utf8), response)
}

private func makeAuditTempDirectory(_ label: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("glancepane-audit-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func auditEventually(
    timeoutSeconds: TimeInterval = 2.0,
    condition: @MainActor () async -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(nanoseconds: 15_000_000)
    }
    throw TestFailure(message: "condition did not become true before timeout", file: #fileID, line: #line)
}

private func auditExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: String = #fileID,
    line: Int = #line
) throws {
    if !condition() {
        throw TestFailure(message: message, file: file, line: line)
    }
}

private func auditExpectEqual<T: Equatable>(
    _ lhs: T,
    _ rhs: T,
    file: String = #fileID,
    line: Int = #line
) throws {
    if lhs != rhs {
        throw TestFailure(message: "expected \(lhs) to equal \(rhs)", file: file, line: line)
    }
}

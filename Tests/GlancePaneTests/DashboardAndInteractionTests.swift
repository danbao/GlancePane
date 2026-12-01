import AppKit
import Combine
import Foundation
import SwiftUI
import notify
func dashboardAndInteractionTestCases() -> [TestCase] {
    [
        TestCase("dashboard visible page navigation") {
            try await testDashboardVisiblePageNavigation()
        },
        TestCase("dashboard page ordering") {
            try await testDashboardPageOrdering()
        },
        TestCase("appearance changes preserve live weather and protection state") {
            try await testAppearanceChangesPreserveRunningState()
        },
        TestCase("configuration effects isolate display and interaction changes") {
            try await testConfigurationEffects()
        },
        TestCase("configuration changes preserve unrelated Codex connections") {
            try await testConfigPreservesCodexConnection()
        },
        TestCase("mouse shield owns only inside-start gestures") {
            try testMouseClickShieldOwnership()
        },
        TestCase("window lifecycle defers changes while session is inactive") {
            try testWindowLifecycleDefersWhileSessionInactive()
        },
        TestCase("window lifecycle restores once after wake and unlock") {
            try testWindowLifecycleWakeAndUnlockOrdering()
        },
        TestCase("window lifecycle defers retries while screens sleep") {
            try testWindowLifecycleDefersRetriesWhileScreensSleep()
        },
        TestCase("window lifecycle stays hidden when launched while locked") {
            try testWindowLifecycleStartsLocked()
        },
        TestCase("window lifecycle waits for unlock after display wake") {
            try testWindowLifecycleWaitsForUnlockAfterWake()
        },
        TestCase("window lifecycle keeps session and screen lock independent") {
            try testWindowLifecycleSeparatesSessionAndScreenLock()
        },
        TestCase("window lifecycle waits while target display is unavailable") {
            try testWindowLifecycleWaitsForTargetDisplay()
        },
        TestCase("window lifecycle preserves startup recovery and blocks hidden input") {
            try testWindowLifecyclePreservesStartupRecovery()
        },
        TestCase("screen lock monitor maps Darwin state values") {
            try testScreenLockMonitorStateMapping()
        },
        TestCase("screen lock monitor registers and stops") {
            try testScreenLockMonitorRegistration()
        },
        TestCase("screen lock monitor rechecks state on unlock edge") {
            try testScreenLockMonitorUnlockEdge()
        },
        TestCase("settings and login item use live state") {
            try await testSettingsAndLoginItemLiveState()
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
        TestCase("issue 33: display resume after hidden cycle does not trigger immediate rest") {
            try await testDisplayResumeAfterHiddenDoesNotTriggerImmediateRest()
        },
        TestCase("issue 33: settings refresh preserves pending drafts and export commits drafts") {
            try await testSettingsRefreshPreservesPendingDraftsAndExportCommitsDrafts()
        },
        TestCase("issue 33: custom out-of-range intervals normalize and format safely") {
            try await testCustomOutOfRangeIntervalsNormalizeAndFormatSafely()
        }
    ]
}

private func testDashboardVisiblePageNavigation() async throws {
    try await MainActor.run {
        let directory = try makeTestDirectory("page-navigation")
        let store = ConfigStore(configDirectoryURL: directory)
        var config = AppConfig.default
        config.pages.order = [.system, .clock, .market, .weather]
        config.pages.enabled = [.system, .clock, .weather]
        let model = DashboardModel(config: config, configStore: store, displayManager: DisplayManager())

        try expectEqual(model.visiblePages, [.system, .clock, .weather])
        try expectEqual(model.page, .system)
        try expectEqual(model.pageDisplayTitle, "SYSTEM 1/3")

        model.showNextPage()
        try expectEqual(model.page, .clock)
        try expectEqual(model.pageDisplayTitle, "CLOCK 2/3")

        model.showNextPage()
        try expectEqual(model.page, .weather)
        try expectEqual(model.pageDisplayTitle, "WEATHER 3/3")

        model.showNextPage()
        try expectEqual(model.page, .system)

        model.showPreviousPage()
        try expectEqual(model.page, .weather)

        model.setPage(.weather, enabled: false)
        try expectEqual(model.page, .system)
        try expectEqual(model.visiblePages, [.system, .clock])

        model.setPage(.system, enabled: false)
        try expectEqual(model.visiblePages, [.clock])
        try expectEqual(model.page, .clock)

        model.setPage(.clock, enabled: false)
        try expectEqual(model.visiblePages, [.clock])
        try expectEqual(model.page, .clock)

        model.showNextPage()
        try expectEqual(model.page, .clock)
        model.showPreviousPage()
        try expectEqual(model.page, .clock)
    }
}

private func testDashboardPageOrdering() async throws {
    try await MainActor.run {
        let directory = try makeTestDirectory("page-ordering")
        let store = ConfigStore(configDirectoryURL: directory)
        let model = DashboardModel(config: AppConfig.default, configStore: store, displayManager: DisplayManager())

        model.showPage(.market)
        try expectEqual(model.page, .market)
        try expectEqual(model.canMoveCurrentPageEarlier, true)
        try expectEqual(model.canMoveCurrentPageLater, true)

        model.moveCurrentPageEarlier()
        try expectEqual(model.config.pages.order, [.clock, .system, .performance, .market, .agents, .weather])
        try expectEqual(model.pageDisplayTitle, "MARKET 4/6")

        model.moveCurrentPageLater()
        try expectEqual(model.config.pages.order, DashboardPage.defaultOrder)
        try expectEqual(model.pageDisplayTitle, "MARKET 5/6")

        model.resetPageOrder()
        try expectEqual(model.config.pages.order, DashboardPage.defaultOrder)
    }
}

@MainActor
private func testAppearanceChangesPreserveRunningState() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("differential-config"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.start()
    try await eventually { await client.forecastCount == 1 }
    await client.completeForecast(1, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    model.recordActivity(at: Date().addingTimeInterval(-10_000))
    model.handleSystemWake()
    try expect(model.isResting, "fixture should enter the scheduled rest period")
    let previous = model.weatherSnapshot
    var config = model.config
    config.appearance.theme = .terminal
    model.apply(config: config)
    try expectEqual(model.weatherStatus, .live)
    try expectEqual(model.weatherSnapshot, previous)
    try expect(model.isResting, "appearance changes must preserve the rest period")

    var changeEvents = 0
    let cancellable = model.objectWillChange.sink { _ in changeEvents += 1 }
    defer { _ = cancellable }

    model.recordActivity(at: Date())
    try expectEqual(model.isResting, false)
    try expectEqual(model.dimOpacity, 0)
    try expect(changeEvents > 0, "exiting rest should publish state changes")

    changeEvents = 0
    model.recordActivity(at: Date())
    try expectEqual(changeEvents, 0)
}

@MainActor
private func testConfigurationEffects() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("config-effects"))
    let model = makeWeatherTestModel(store: store, client: MockHTTPClient { _ in throw URLError(.timedOut) })
    defer { model.stop() }
    model.start()
    try expectEqual(model.apply(config: model.config), DashboardConfigEffects())
    var config = model.config
    config.appearance.theme = .graphite
    try expectEqual(model.apply(config: config), DashboardConfigEffects())
    config.display.targetID = "synthetic-display"
    try expectEqual(model.apply(config: config), DashboardConfigEffects(repositionWindow: true))
    config.interaction.clickNavigationEnabled.toggle()
    try expectEqual(model.apply(config: config), DashboardConfigEffects(updateInteraction: true))
}

@MainActor
private func testConfigPreservesCodexConnection() async throws {
    let directory = try makeTestDirectory("config-codex-connection")
    let store = ConfigStore(configDirectoryURL: directory)
    let client = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(planType: nil, isUnlimited: false, hasCredits: false, creditBalance: nil, primary: nil, secondary: nil)
    )
    var config = AppConfig.default
    config.market.enabled = false
    config.pages.enabled = [.clock, .agents]
    config.agents.codex.codexHomePath = directory.path
    config.system.enabledGroups = []
    config.system.processes.enabled = false
    let model = DashboardModel(
        config: config, configStore: store, displayManager: DisplayManager(),
        codexUsageServiceFactory: {
            CodexUsageService(cacheURL: store.codexUsageCacheURL, makeClient: { _ in client },
                resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") })
        }
    )
    model.start()
    defer { model.stop() }
    try await eventually { model.codexUsage.status == .live }
    config.appearance.theme = .terminal
    model.apply(config: config)
    try expectEqual(model.codexUsage.status, .live)
    config.weather.location.name = "Synthetic Location"
    model.apply(config: config)
    let unchanged = await client.callCounts()
    try expectEqual(unchanged.starts, 1)
    try expectEqual(unchanged.stops, 0)
    config.pages.enabled.remove(.agents)
    model.apply(config: config)
    try expectEqual(model.codexUsage.status, .disabled)
    try await eventually { await client.callCounts().stops > 0 }
}

private func testMouseClickShieldOwnership() throws {
    var state = MouseClickShieldState()

    try expectEqual(state.shouldSwallow(eventType: .leftMouseDown, isInside: false), false)
    try expectEqual(state.shouldSwallow(eventType: .leftMouseDragged, isInside: true), false)
    try expectEqual(state.shouldSwallow(eventType: .leftMouseUp, isInside: true), false)

    try expectEqual(state.shouldSwallow(eventType: .leftMouseDown, isInside: true), true)
    try expectEqual(state.shouldSwallow(eventType: .leftMouseDragged, isInside: false), true)
    try expectEqual(state.shouldSwallow(eventType: .leftMouseUp, isInside: false), true)
    try expectEqual(state.shouldSwallow(eventType: .leftMouseUp, isInside: true), false)

    try expectEqual(state.shouldSwallow(eventType: .rightMouseDown, isInside: true), true)
    try expectEqual(state.shouldSwallow(eventType: .rightMouseDragged, isInside: false), true)
    try expectEqual(state.shouldSwallow(eventType: .rightMouseUp, isInside: false), true)

    _ = state.shouldSwallow(eventType: .leftMouseDown, isInside: true)
    _ = state.shouldSwallow(eventType: .rightMouseDown, isInside: true)
    state.reset()
    try expectEqual(state.shouldSwallow(eventType: .leftMouseUp, isInside: true), false)
    try expectEqual(state.shouldSwallow(eventType: .rightMouseUp, isInside: true), false)
}

private func testWindowLifecycleDefersWhileSessionInactive() throws {
    var state = DashboardWindowLifecycleState()

    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(state.handle(.sessionResigned), [.hide])
    try expectEqual(state.handle(.repositionRequested), [])
    try expectEqual(state.handle(.repositionRequested), [])
    try expect(state.hasPendingReposition, "inactive screen changes should remain pending")
    try expect(!state.canPresentWindow, "inactive session must block presentation")

    try expectEqual(state.handle(.sessionBecameActive), [.repositionAndShow])
    try expectEqual(state.handle(.sessionBecameActive), [])
    try expect(!state.hasPendingReposition, "restoring should consume the pending reposition")
}

private func testWindowLifecycleWakeAndUnlockOrdering() throws {
    var wakeFirst = DashboardWindowLifecycleState()
    try expectEqual(wakeFirst.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(wakeFirst.handle(.sessionResigned), [.hide])
    try expectEqual(wakeFirst.handle(.screensSlept), [])
    try expectEqual(wakeFirst.handle(.screensWoke), [])
    try expectEqual(wakeFirst.handle(.sessionBecameActive), [.repositionAndShow])
    try expectEqual(wakeFirst.handle(.repositionRequested), [.reposition])

    var unlockFirst = DashboardWindowLifecycleState()
    try expectEqual(unlockFirst.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(unlockFirst.handle(.screensSlept), [.hide])
    try expectEqual(unlockFirst.handle(.sessionResigned), [])
    try expectEqual(unlockFirst.handle(.sessionBecameActive), [])
    try expectEqual(unlockFirst.handle(.screensWoke), [.repositionAndShow])
    try expectEqual(unlockFirst.handle(.screensWoke), [])
}

private func testWindowLifecycleDefersRetriesWhileScreensSleep() throws {
    var state = DashboardWindowLifecycleState()
    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(state.handle(.screensSlept), [.hide])

    try expectEqual(state.handle(.repositionRequested), [])
    try expectEqual(state.handle(.repositionRequested), [])
    try expectEqual(state.handle(.repositionRequested), [])
    try expect(state.hasPendingReposition, "display retries should stay pending while screens sleep")

    try expectEqual(state.handle(.screensWoke), [.repositionAndShow])
    try expectEqual(state.handle(.screensWoke), [])
}

private func testWindowLifecycleStartsLocked() throws {
    var state = DashboardWindowLifecycleState(isScreenLocked: true)

    try expect(!state.canPresentWindow, "initial lock state must block presentation")
    try expectEqual(state.handle(.repositionRequested), [])
    try expect(state.hasPendingReposition, "initial reposition should remain pending while locked")

    try expectEqual(state.handle(.screenLockChanged(false)), [.repositionAndShow])
    try expectEqual(state.handle(.screenLockChanged(false)), [])
}

private func testWindowLifecycleWaitsForUnlockAfterWake() throws {
    var state = DashboardWindowLifecycleState()

    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(state.handle(.screenLockChanged(true)), [.hide])
    try expectEqual(state.handle(.screensSlept), [])
    try expectEqual(state.handle(.screensWoke), [])
    try expectEqual(state.handle(.repositionRequested), [])
    try expect(state.isScreenLocked, "screen wake must not clear the lock state")
    try expect(state.hasPendingReposition, "wake reposition should remain pending until unlock")

    try expectEqual(state.handle(.screenLockChanged(false)), [.repositionAndShow])
    try expectEqual(state.handle(.screenLockChanged(false)), [])
}

private func testWindowLifecycleSeparatesSessionAndScreenLock() throws {
    var state = DashboardWindowLifecycleState()

    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(state.handle(.screenLockChanged(true)), [.hide])
    try expectEqual(state.handle(.sessionResigned), [])
    try expectEqual(state.handle(.screenLockChanged(false)), [])
    try expect(!state.canPresentWindow, "unlock must not activate a resigned user session")
    try expectEqual(state.handle(.sessionBecameActive), [.repositionAndShow])

    try expectEqual(state.handle(.sessionResigned), [.hide])
    try expectEqual(state.handle(.screenLockChanged(true)), [])
    try expectEqual(state.handle(.sessionBecameActive), [])
    try expect(!state.canPresentWindow, "active session must not override screen lock")
    try expectEqual(state.handle(.screenLockChanged(false)), [.repositionAndShow])
}

private func testWindowLifecycleWaitsForTargetDisplay() throws {
    var state = DashboardWindowLifecycleState()

    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(state.handle(.targetUnavailable), [.hidePreservingStartupRetries])
    try expect(state.hasPendingReposition, "missing target should keep reposition pending")
    try expect(!state.isWindowPresented, "missing target should not remain presented")

    try expectEqual(state.handle(.targetUnavailable), [])
    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expectEqual(state.handle(.repositionRequested), [.reposition])
}

private func testWindowLifecyclePreservesStartupRecovery() throws {
    var state = DashboardWindowLifecycleState()

    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expect(state.acceptsPointerInput, "presentation attempts should enable input only while considered visible")
    try expectEqual(state.handle(.targetUnavailable), [.hidePreservingStartupRetries])
    try expect(state.hasPendingReposition, "a failed display attempt must leave recovery pending")
    try expect(!state.acceptsPointerInput, "a hidden window must ignore pointer input")

    try expectEqual(state.handle(.repositionRequested), [.repositionAndShow])
    try expect(state.acceptsPointerInput, "a later successful retry should restore input")
    try expectEqual(state.handle(.screensSlept), [.hide])
    try expect(!state.acceptsPointerInput, "sleep must suspend pointer input")
}

private func testScreenLockMonitorStateMapping() throws {
    try expectEqual(ScreenLockMonitor.isLocked(stateValue: 0), false)
    try expectEqual(ScreenLockMonitor.isLocked(stateValue: 1), true)
    try expectEqual(ScreenLockMonitor.isLocked(stateValue: UInt64.max), true)
    try expectEqual(
        ScreenLockMonitor.defaultEdgeNotificationNames,
        ["com.apple.sessionagent.screenIsUnlocked"]
    )
}

private func testScreenLockMonitorRegistration() throws {
    let monitor = ScreenLockMonitor(
        notificationName: "dev.danbao.glancepane.tests.screen-lock.\(UUID().uuidString)",
        edgeNotificationNames: []
    )
    let initialState = try monitor.start { _ in }
    try expectEqual(initialState, false)
    monitor.stop()
    monitor.stop()
}

private func testScreenLockMonitorUnlockEdge() throws {
    let stateName = "dev.danbao.glancepane.tests.screen-lock-state.\(UUID().uuidString)"
    let unlockName = "dev.danbao.glancepane.tests.screen-unlocked.\(UUID().uuidString)"
    let callbackReceived = DispatchSemaphore(value: 0)
    let monitor = ScreenLockMonitor(
        notificationName: stateName,
        edgeNotificationNames: [unlockName],
        callbackQueue: DispatchQueue(label: "dev.danbao.glancepane.tests.screen-lock-callback")
    )

    _ = try monitor.start { isLocked in
        if !isLocked {
            callbackReceived.signal()
        }
    }

    try expectEqual(notify_post(unlockName), UInt32(0))
    try expectEqual(callbackReceived.wait(timeout: .now() + 2), .success)
    monitor.stop()
}

@MainActor
private func testSettingsAndLoginItemLiveState() async throws {
    let login = MockLoginItemService(status: .disabled)
    var savedConfig: AppConfig?
    let model = SettingsViewModel(
        config: .default,
        displays: [],
        loginStatus: login.status,
        onConfigChange: { savedConfig = $0 },
        onLoginChange: { enabled in try login.setEnabled(enabled) },
        onOpenLoginSettings: {},
        onOpenConfigFolder: {},
        onImportConfig: {},
        onExportConfig: {},
        onResetConfig: {}
    )

    model.binding(\.appearance.theme).wrappedValue = .terminal
    try expectEqual(savedConfig?.appearance.theme, .terminal)
    model.setLaunchAtLogin(true)
    model.updateLoginStatus(login.status)
    try expectEqual(model.loginStatus, .enabled)
    try expectEqual(login.setCalls, [true])
}

@MainActor
private func testShowWeatherPageRespectsRefreshInterval() async throws {
    let directory = try makeTestDirectory("weather-page-interval")
    let store = ConfigStore(configDirectoryURL: directory)
    let counter = TestRequestCounter()
    let client = MockHTTPClient { request in
        if request.url?.host == "api.open-meteo.com" {
            await counter.increment()
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"UTC\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":20,\"weather_code\":0}}"
            )
        }
        return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":25}}")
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

    try await eventually { model.weatherStatus == .live }
    let initialCount = await counter.value
    try expectEqual(initialCount, 1)

    model.showPage(.clock)
    model.showPage(.weather)
    model.showPage(.clock)
    model.showPage(.weather)
    try await Task.sleep(nanoseconds: 60_000_000)

    let afterNavigationCount = await counter.value
    try expectEqual(afterNavigationCount, 1)
}

@MainActor
private func testHidingMarketPageStopsPolling() async throws {
    let directory = try makeTestDirectory("market-hidden-stops")
    let store = ConfigStore(configDirectoryURL: directory)
    let counter = TestRequestCounter()
    let client = MockHTTPClient { request in
        await counter.increment()
        return try httpResponse(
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

    try expectEqual(model.stockStatus, .hidden)
    let hiddenCount = await counter.value
    try expectEqual(hiddenCount, 0)

    model.setPage(.market, enabled: true)
    try await eventually { model.stockStatus == .live }
    let enabledCount = await counter.value
    try expect(enabledCount >= 1, "enabling market page must fetch quotes")
}

@MainActor
private func testDashboardPresentationPauseAndResume() async throws {
    let directory = try makeTestDirectory("presentation-pause")
    let store = ConfigStore(configDirectoryURL: directory)
    let sampler = CountingSystemMetricsSampler()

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
    try expectEqual(initialCount, 0)

    model.setPresentationActive(true)
    try await eventually { await sampler.sampleCount >= 1 }
    let activeCount = await sampler.sampleCount

    model.setPresentationActive(false)
    try await Task.sleep(nanoseconds: 80_000_000)
    let pausedCount = await sampler.sampleCount
    try expectEqual(pausedCount, activeCount)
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

    try expectEqual(model.disconnectedConfiguredDisplay?.id, "missing-display-uuid")
    try expectEqual(model.disconnectedConfiguredDisplay?.label, "Unavailable: Desk Mini")

    // Typing spaces and commas into draft properties must not save or normalize mid-edit.
    model.draftWeatherLocationName = "San "
    try expectEqual(model.draftWeatherLocationName, "San ")
    try expectEqual(savedConfigs.count, 0)

    model.draftWeatherLocationName = "San Francisco"
    model.draftMarketSymbols = "AAPL, "
    try expectEqual(model.draftMarketSymbols, "AAPL, ")
    try expectEqual(savedConfigs.count, 0)

    model.draftMarketSymbols = "AAPL, nvda"
    model.commitAllDrafts()
    try expectEqual(savedConfigs.count, 1)
    try expectEqual(model.config.weather.location.name, "San Francisco")
    try expectEqual(model.config.market.symbols, ["AAPL", "NVDA"])
    try expectEqual(model.draftMarketSymbols, "AAPL, NVDA")
}

@MainActor
private func testDisplayResumeAfterHiddenDoesNotTriggerImmediateRest() async throws {
    let dir = try makeTestDirectory("display-resume")
    let store = ConfigStore(configDirectoryURL: dir)
    let sampler = CountingSystemMetricsSampler()

    var currentNow = Date(timeIntervalSince1970: 1_700_000_000)
    var config = AppConfig.default
    config.pages.enabled = [.clock]
    config.market.enabled = false
    config.agents.codex.enabled = false
    config.protection.mode = .strong
    config.protection.rest.afterSeconds = 3
    config.protection.rest.durationSeconds = 1
    config.protection.dim.afterSeconds = 60

    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        metricsService: sampler,
        now: { currentNow }
    )
    defer { model.stop() }

    model.start()
    try expect(!model.isResting, "fresh start should not be resting")

    // Exact Issue #33 scenario: hide for 5.3s (> 3s display + 1s rest), then show again.
    currentNow = currentNow.addingTimeInterval(0.5)
    model.setPresentationActive(false)
    currentNow = currentNow.addingTimeInterval(5.3)
    model.setPresentationActive(true)

    try expect(!model.isResting, "resuming after a 5.3s hidden interval must not trigger an immediate full rest")
    try expectEqual(model.dimOpacity, 0)

    // Short hide (< rest duration): hidden time must not count toward display cycle time.
    var shortConfig = config
    shortConfig.protection.rest.afterSeconds = 3
    shortConfig.protection.rest.durationSeconds = 10
    _ = model.apply(config: shortConfig)
    currentNow = currentNow.addingTimeInterval(2.0)
    model.setPresentationActive(false)
    currentNow = currentNow.addingTimeInterval(5.0)
    model.setPresentationActive(true)
    try expect(!model.isResting, "brief hidden time shorter than rest duration must not advance burn-in cycle into rest")
}

@MainActor
private func testSettingsRefreshPreservesPendingDraftsAndExportCommitsDrafts() async throws {
    var savedConfig = AppConfig.default
    savedConfig.weather.location.name = "Tokyo"
    savedConfig.market.symbols = ["AAPL"]
    var exportedLocationName: String?

    let model = SettingsViewModel(
        config: savedConfig,
        displays: [],
        loginStatus: .disabled,
        onConfigChange: { savedConfig = $0 },
        onLoginChange: { _ in },
        onOpenLoginSettings: {},
        onOpenConfigFolder: {},
        onImportConfig: {},
        onExportConfig: { exportedLocationName = savedConfig.weather.location.name },
        onResetConfig: {}
    )

    // Edit drafts without submitting.
    model.draftWeatherLocationName = "San Francisco"
    model.draftMarketSymbols = "AAPL, NVDA, "

    // Unrelated display availability refresh must preserve pending edits.
    let newDisplay = DisplayDescriptor(
        persistentID: "display-new",
        displayID: 7,
        name: "Desk Mini",
        frame: CGRect(x: 0, y: 0, width: 1280, height: 720),
        scaleFactor: 2,
        isMain: false
    )
    model.refresh(config: savedConfig, displays: [newDisplay], loginStatus: .enabled)
    try expectEqual(model.draftWeatherLocationName, "San Francisco")
    try expectEqual(model.draftMarketSymbols, "AAPL, NVDA, ")
    try expectEqual(model.displays, [newDisplay])
    try expectEqual(model.loginStatus, .enabled)

    // Export in the same tab must commit visible pending edits first.
    model.exportConfig()
    try expectEqual(exportedLocationName, "San Francisco")
    try expectEqual(savedConfig.market.symbols, ["AAPL", "NVDA"])

    // Explicit full-config replacement (Import / Reset / Reload) resets pending drafts.
    model.draftWeatherLocationName = "Unsaved City"
    model.refresh(
        config: AppConfig.default,
        displays: [newDisplay],
        loginStatus: .enabled,
        preservePendingDrafts: false
    )
    try expectEqual(model.draftWeatherLocationName, AppConfig.default.weather.location.name)
}

@MainActor
private func testCustomOutOfRangeIntervalsNormalizeAndFormatSafely() throws {
    let hugeRotation = PageRotationConfig(enabled: true, intervalSeconds: 1e30).normalized()
    try expectEqual(hugeRotation.intervalSeconds, PageRotationConfig.maxIntervalSeconds)

    let hugeProcess = ProcessMonitoringConfig(enabled: true, refreshIntervalSeconds: 1e30, limit: 5).normalized()
    try expectEqual(hugeProcess.refreshIntervalSeconds, ProcessMonitoringConfig.maxRefreshIntervalSeconds)

    // Direct formatting must never trap even for unnormalized out-of-Int-range doubles.
    try expectEqual(SettingsViewModel.formattedCustomInterval(45), "Custom (45s)")
    try expect(SettingsViewModel.formattedCustomInterval(1e30).hasPrefix("Custom ("), "huge finite value should format safely")
    try expect(SettingsViewModel.formattedCustomInterval(Double.greatestFiniteMagnitude).hasPrefix("Custom ("), "greatestFiniteMagnitude should format safely")
    try expect(SettingsViewModel.formattedCustomInterval(Double(Int.max)).hasPrefix("Custom ("), "Double(Int.max) should format safely")
    try expectEqual(SettingsViewModel.formattedCustomInterval(.nan), "Custom")
    try expectEqual(SettingsViewModel.formattedCustomInterval(.infinity), "Custom")
}

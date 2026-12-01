import AppKit
import Darwin
import Foundation
import SwiftUI

func issue33RegressionTestCases() -> [TestCase] {
    [
        TestCase("issue 33: display resume after hidden cycle does not trigger immediate rest") {
            try await testDisplayResumeAfterHiddenDoesNotTriggerImmediateRest()
        },
        TestCase("issue 33: canceled market refresh cannot overwrite newer cache") {
            try await testCanceledMarketRefreshCannotOverwriteNewerCache()
        },
        TestCase("issue 33: canceled Codex refresh cannot overwrite newer cache") {
            try await testCanceledCodexRefreshCannotOverwriteNewerCache()
        },
        TestCase("issue 33: settings refresh preserves pending drafts and export commits drafts") {
            try await testSettingsRefreshPreservesPendingDraftsAndExportCommitsDrafts()
        },
        TestCase("issue 33: network collector distinguishes counter reset from wrap") {
            try testNetworkCollectorDistinguishesCounterResetFromWrap()
        },
        TestCase("issue 33: custom out-of-range intervals normalize and format safely") {
            try await testCustomOutOfRangeIntervalsNormalizeAndFormatSafely()
        },
        TestCase("issue 33: config export supports 214-character and long valid filenames") {
            try testConfigExportSupportsLongValidFilenames()
        },
        TestCase("issue 33: config backups preserve colliding same-second files") {
            try testConfigBackupsPreserveCollidingSameSecondFiles()
        },
        TestCase("issue 33: Codex todayTokens agrees with chart on duplicate date buckets") {
            try testCodexTodayTokensMatchesChartOnDuplicateBuckets()
        },
        TestCase("issue 33: Codex streaming framer is O(N) and session collector bounds reads") {
            try testCodexStreamingFramerAndSessionCollectorBounds()
        },
        TestCase("issue 33 follow-up: interface reset with nonzero traffic rebaselines without history spike") {
            try testInterfaceResetWithNonzeroTrafficRebaselinesWithoutHistorySpike()
        },
        TestCase("issue 33 follow-up: slow upgrade quit preserves automatic launch across deadline and honors disable") {
            try await testSlowUpgradeQuitPreservesAutomaticLaunchAndHonorsDisable()
        },
        TestCase("issue 33 follow-up: canceled Codex startup cannot block newer run from persisting cache") {
            try await testCanceledCodexStartupCannotBlockNewerCacheWrite()
        },
        TestCase("issue 38: quit preserves fallback on early retry exhaustion and reports approval or errors") {
            try await testIssue38QuitPreservesFallbackOnEarlyRetryExhaustionAndReportsFailures()
        },
        TestCase("an active fallback login item is shown as enabled and can be turned off") {
            try await testCanDisableActiveFallbackLoginItem()
        },
        TestCase("pending watchdog approval stays visible in controls while fallback login is enabled") {
            try await testPendingWatchdogApprovalExposedWhileFallbackIsEnabled()
        },
        TestCase("issue 39: same-index reset with growing packets and generation change stay out of history") {
            try testIssue39SameIndexResetAndGenerationInvalidationStayOutOfHistory()
        }
    ]
}

@MainActor
private func testCanDisableActiveFallbackLoginItem() throws {
    let directory = try makeIssue33TempDirectory("disable-active-fallback")
    let scenarios: [(watchdogStatus: AppServiceStatus, expectedWatchdogUnregisters: Int, expectedFinalStatus: LoginItemStatus, expectedWatchdogStatusAfterDisable: AppServiceStatus, expectedApprovalPending: Bool)] = [
        (.notRegistered, 0, .disabled, .notRegistered, false),
        (.notFound, 0, .unavailable, .notFound, false),
        (.requiresApproval, 1, .disabled, .notRegistered, true)
    ]

    for scenario in scenarios {
        let watchdog = Issue33MockAppService(status: scenario.watchdogStatus)
        let fallback = Issue33MockAppService(status: .enabled)
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: fallback,
            configDirectoryURL: directory
        )

        let reportedStatus = service.status
        try issue33ExpectEqual(reportedStatus, .enabled)
        try issue33ExpectEqual(service.requiresWatchdogApproval, scenario.expectedApprovalPending)

        // The menu toggles the setting based on the reported status.
        try service.setEnabled(!reportedStatus.isEnabled)
        try issue33ExpectEqual(watchdog.unregisterCalls, scenario.expectedWatchdogUnregisters)
        try issue33ExpectEqual(watchdog.appServiceStatus, scenario.expectedWatchdogStatusAfterDisable)
        try issue33ExpectEqual(fallback.unregisterCalls, 1)
        try issue33ExpectEqual(fallback.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(service.status, scenario.expectedFinalStatus)
        try issue33ExpectEqual(service.requiresWatchdogApproval, false)
    }
}

@MainActor
private func testPendingWatchdogApprovalExposedWhileFallbackIsEnabled() throws {
    let directory = try makeIssue33TempDirectory("pending-watchdog-approval-fallback")
    let watchdog = Issue33MockAppService(status: .requiresApproval)
    let fallback = Issue33MockAppService(status: .enabled)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: fallback,
        configDirectoryURL: directory
    )

    try issue33ExpectEqual(service.status, .enabled)
    try issue33ExpectEqual(service.requiresWatchdogApproval, true)

    let viewModel = SettingsViewModel(
        config: .default,
        displays: [],
        loginStatus: service.status,
        requiresWatchdogApproval: service.requiresWatchdogApproval,
        onConfigChange: { _ in },
        onLoginChange: { enabled in try service.setEnabled(enabled) },
        onOpenLoginSettings: {},
        onOpenConfigFolder: {},
        onImportConfig: {},
        onExportConfig: {},
        onResetConfig: {}
    )
    try issue33ExpectEqual(viewModel.loginStatus, .enabled)
    try issue33ExpectEqual(viewModel.requiresWatchdogApproval, true)
    try issue33ExpectEqual(viewModel.showsLoginApprovalAction, true)
    try issue33ExpectEqual(viewModel.loginStatusSummary, "On (Watchdog Approval Required)")
    try issue33Expect(viewModel.loginApprovalNotice != nil, "settings should explain why watchdog approval is still needed")

    _ = NSApplication.shared
    let makeState: (LoginItemStatus, Bool) -> StatusBarController.MenuState = { status, requiresApproval in
        StatusBarController.MenuState(
            displayTitle: "Display: Test",
            pageDisplayTitle: "Clock",
            configPath: "/tmp/config.json",
            clickNavigationEnabled: true,
            autoPageRotation: true,
            pageOrder: DashboardPage.defaultOrder,
            enabledPages: Set(DashboardPage.defaultOrder),
            canMoveCurrentPageEarlier: false,
            canMoveCurrentPageLater: false,
            loginStatus: status,
            requiresWatchdogApproval: requiresApproval
        )
    }
    let controller = StatusBarController(
        stateProvider: { makeState(service.status, service.requiresWatchdogApproval) },
        actions: StatusBarController.Actions(
            onPreviousPage: {},
            onNextPage: {},
            onToggleAutoPageRotation: {},
            onTogglePageVisibility: { _ in },
            onMoveCurrentPageEarlier: {},
            onMoveCurrentPageLater: {},
            onResetPageOrder: {},
            onToggleClickNavigation: {},
            onRepositionWindow: {},
            onShowSettings: {},
            onToggleLaunchAtLogin: {},
            onOpenLoginItemsSettings: {},
            onReloadConfig: {},
            onOpenConfigFolder: {},
            onQuit: {},
            onMenuOpened: { _, _ in }
        )
    )

    let pendingMenu = NSMenu()
    controller.rebuildMenu(pendingMenu, state: makeState(.enabled, true))
    guard let pendingLoginItem = pendingMenu.items.first(where: { $0.title == "Launch at Login" }) else {
        throw TestFailure(message: "menu should contain Launch at Login item", file: #fileID, line: #line)
    }
    try issue33ExpectEqual(pendingLoginItem.state, .on)
    try issue33ExpectEqual(pendingLoginItem.isEnabled, true)
    guard let pendingNoticeItem = pendingMenu.items.first(where: { $0.title == "Crash Relaunch Needs Approval" }) else {
        throw TestFailure(message: "menu should surface pending watchdog approval notice while fallback is enabled", file: #fileID, line: #line)
    }
    try issue33ExpectEqual(pendingNoticeItem.isEnabled, false)
    guard let openSettingsItem = pendingMenu.items.first(where: { $0.title == "Open Login Items Settings" }) else {
        throw TestFailure(message: "menu should still expose Open Login Items Settings while watchdog awaits approval", file: #fileID, line: #line)
    }
    try issue33ExpectEqual(openSettingsItem.isEnabled, true)

    let healthyMenu = NSMenu()
    controller.rebuildMenu(healthyMenu, state: makeState(.enabled, false))
    try issue33Expect(healthyMenu.items.first(where: { $0.title == "Crash Relaunch Needs Approval" }) == nil, "healthy enabled menu should not show approval notice")
    try issue33Expect(healthyMenu.items.first(where: { $0.title == "Open Login Items Settings" }) == nil, "healthy enabled menu should not show Open Login Items Settings")

    let approvalOnlyMenu = NSMenu()
    controller.rebuildMenu(approvalOnlyMenu, state: makeState(.requiresApproval, true))
    guard let approvalOnlyLoginItem = approvalOnlyMenu.items.first(where: { $0.title == "Launch at Login" }) else {
        throw TestFailure(message: "approval-only menu should contain Launch at Login item", file: #fileID, line: #line)
    }
    try issue33ExpectEqual(approvalOnlyLoginItem.state, .mixed)
    try issue33Expect(approvalOnlyMenu.items.first(where: { $0.title == "Crash Relaunch Needs Approval" }) == nil, "approval-only state should not duplicate fallback approval notice")
    try issue33Expect(approvalOnlyMenu.items.first(where: { $0.title == "Open Login Items Settings" }) != nil, "approval-only state should expose Open Login Items Settings")

    // Disabling Launch at Login clears both fallback and pending watchdog approval state in Settings.
    viewModel.setLaunchAtLogin(false)
    viewModel.updateLoginStatus(service.status, requiresWatchdogApproval: service.requiresWatchdogApproval)
    try issue33ExpectEqual(viewModel.loginError, nil)
    try issue33ExpectEqual(viewModel.loginStatus, .disabled)
    try issue33ExpectEqual(viewModel.requiresWatchdogApproval, false)
    try issue33ExpectEqual(viewModel.showsLoginApprovalAction, false)
    try issue33ExpectEqual(viewModel.loginStatusSummary, "Off")
    try issue33ExpectEqual(viewModel.loginApprovalNotice, nil)
}

@MainActor
private func testDisplayResumeAfterHiddenDoesNotTriggerImmediateRest() async throws {
    let dir = try makeIssue33TempDirectory("display-resume")
    let store = ConfigStore(configDirectoryURL: dir)
    let sampler = Issue33MockMetricsSampler()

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
    try issue33Expect(!model.isResting, "fresh start should not be resting")

    // Exact Issue #33 scenario: hide for 5.3s (> 3s display + 1s rest), then show again.
    currentNow = currentNow.addingTimeInterval(0.5)
    model.setPresentationActive(false)
    currentNow = currentNow.addingTimeInterval(5.3)
    model.setPresentationActive(true)

    try issue33Expect(!model.isResting, "resuming after a 5.3s hidden interval must not trigger an immediate full rest")
    try issue33ExpectEqual(model.dimOpacity, 0)

    // Short hide (< rest duration): hidden time must not count toward display cycle time.
    var shortConfig = config
    shortConfig.protection.rest.afterSeconds = 3
    shortConfig.protection.rest.durationSeconds = 10
    _ = model.apply(config: shortConfig)
    currentNow = currentNow.addingTimeInterval(2.0)
    model.setPresentationActive(false)
    currentNow = currentNow.addingTimeInterval(5.0)
    model.setPresentationActive(true)
    try issue33Expect(!model.isResting, "brief hidden time shorter than rest duration must not advance burn-in cycle into rest")
}

private func testCanceledMarketRefreshCannotOverwriteNewerCache() async throws {
    let dir = try makeIssue33TempDirectory("market-cache-race")
    let cacheURL = dir.appendingPathComponent("stock-cache.json")

    let staleSecondGate = Issue33AsyncGate()
    let staleSecondStarted = Issue33AsyncFlag()
    let callCounter = Issue33RequestCounter()

    let client = Issue33MockHTTPClient { request in
        let urlString = request.url?.absoluteString ?? ""
        if urlString.contains("/v7/finance/quote") {
            throw URLError(.cannotFindHost)
        }
        let callIndex = await callCounter.increment(for: urlString)
        if urlString.contains("/AAPL?") {
            let price = callIndex == 1 ? 100.0 : 250.0
            return try issue33HTTPResponse(for: request, json: issue33YahooChartJSON(symbol: "AAPL", price: price))
        }
        if urlString.contains("/NVDA?") {
            if callIndex == 1 {
                await staleSecondStarted.mark()
                // Ignore task cancellation on purpose to simulate late network completion.
                await staleSecondGate.wait()
                return try issue33HTTPResponse(for: request, json: issue33YahooChartJSON(symbol: "NVDA", price: 500.0))
            }
            return try issue33HTTPResponse(for: request, json: issue33YahooChartJSON(symbol: "NVDA", price: 900.0))
        }
        throw URLError(.unsupportedURL)
    }

    let service = StockService(cacheURL: cacheURL, client: client)

    let staleTask = Task {
        await service.fetch(symbols: ["AAPL", "NVDA"])
    }
    try await issue33Eventually { await staleSecondStarted.value }

    // Cancel stale refresh (as hiding/locking the dashboard does).
    staleTask.cancel()
    service.cancelRequests()

    // Resume and run a fresh refresh that writes newer cache data.
    let freshResult = await service.fetch(symbols: ["AAPL", "NVDA"])
    guard case .success(let freshQuotes) = freshResult else {
        throw TestFailure(message: "fresh stock fetch should succeed", file: #fileID, line: #line)
    }
    try issue33ExpectEqual(freshQuotes.map(\.price), [250.0, 900.0])

    // Release the canceled request's late completion and wait for it to settle.
    await staleSecondGate.open()
    _ = await staleTask.value

    let cachedAfter = service.loadCached(symbols: ["AAPL", "NVDA"])
    try issue33ExpectEqual(cachedAfter.map(\.symbol), ["AAPL", "NVDA"])
    try issue33ExpectEqual(cachedAfter.map(\.price), [250.0, 900.0])
}

private func testCanceledCodexRefreshCannotOverwriteNewerCache() async throws {
    let dir = try makeIssue33TempDirectory("codex-cache-race")
    let cacheURL = dir.appendingPathComponent("codex-usage-cache.json")
    let fakeCLI = dir.appendingPathComponent("codex")
    try Data("#!/bin/sh\n".utf8).write(to: fakeCLI)

    let staleLimitsGate = Issue33AsyncGate()
    let staleLimitsStarted = Issue33AsyncFlag()
    let staleClient = Issue33MockCodexClient(
        usage: CodexAccountUsage(
            lifetimeTokens: 111,
            peakDailyTokens: 111,
            longestRunningTurnSeconds: 10,
            currentStreakDays: 1,
            longestStreakDays: 1,
            dailyUsage: []
        ),
        limitsHandler: {
            await staleLimitsStarted.mark()
            await staleLimitsGate.wait()
            throw CodexAppServerError.notRunning
        }
    )

    let freshClient = Issue33MockCodexClient(
        usage: CodexAccountUsage(
            lifetimeTokens: 999,
            peakDailyTokens: 999,
            longestRunningTurnSeconds: 20,
            currentStreakDays: 5,
            longestStreakDays: 5,
            dailyUsage: []
        ),
        limitsHandler: {
            CodexRateLimits(
                planType: "pro",
                isUnlimited: false,
                hasCredits: true,
                creditBalance: nil,
                primary: nil,
                secondary: nil
            )
        }
    )

    let staleService = CodexUsageService(
        cacheURL: cacheURL,
        makeClient: { _ in staleClient },
        resolveExecutable: { _, _ in fakeCLI }
    )
    let freshService = CodexUsageService(
        cacheURL: cacheURL,
        makeClient: { _ in freshClient },
        resolveExecutable: { _, _ in fakeCLI }
    )

    var config = CodexAgentConfig.default
    config.enabled = true
    config.codexHomePath = dir.path

    let staleTask = Task {
        await staleService.run(config: config) { _ in }
    }
    try await issue33Eventually { await staleLimitsStarted.value }

    // Hide/lock cancels and stops the stale Codex service.
    staleTask.cancel()
    await staleService.stop()

    // Resume starts a new service instance that writes fresh data to the same cacheURL.
    let freshUpdated = Issue33AsyncFlag()
    let freshTask = Task {
        await freshService.run(config: config) { snapshot in
            if snapshot.account?.lifetimeTokens == 999 {
                Task { await freshUpdated.mark() }
            }
        }
    }
    try await issue33Eventually { await freshUpdated.value }
    freshTask.cancel()
    await freshService.stop()
    await freshTask.value

    // Now let the canceled stale request finish its suspended rate-limit call.
    await staleLimitsGate.open()
    await staleTask.value

    let cachedData = try Data(contentsOf: cacheURL)
    let json = try JSONSerialization.jsonObject(with: cachedData) as? [String: Any]
    let account = json?["account"] as? [String: Any]
    let rateLimits = json?["rateLimits"] as? [String: Any]
    try issue33ExpectEqual((account?["lifetimeTokens"] as? NSNumber)?.int64Value, 999)
    try issue33ExpectEqual(rateLimits?["planType"] as? String, "pro")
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
    try issue33ExpectEqual(model.draftWeatherLocationName, "San Francisco")
    try issue33ExpectEqual(model.draftMarketSymbols, "AAPL, NVDA, ")
    try issue33ExpectEqual(model.displays, [newDisplay])
    try issue33ExpectEqual(model.loginStatus, .enabled)

    // Export in the same tab must commit visible pending edits first.
    model.exportConfig()
    try issue33ExpectEqual(exportedLocationName, "San Francisco")
    try issue33ExpectEqual(savedConfig.market.symbols, ["AAPL", "NVDA"])

    // Explicit full-config replacement (Import / Reset / Reload) resets pending drafts.
    model.draftWeatherLocationName = "Unsaved City"
    model.refresh(
        config: AppConfig.default,
        displays: [newDisplay],
        loginStatus: .enabled,
        preservePendingDrafts: false
    )
    try issue33ExpectEqual(model.draftWeatherLocationName, AppConfig.default.weather.location.name)
}

private func testNetworkCollectorDistinguishesCounterResetFromWrap() throws {
    let collector = NetworkCollector()

    // Sample 1: 50,000,000 received bytes at t = 100s establishes baseline (nil rate).
    let first = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 50_000_000, sent: 10_000_000, interfaceIndex: 6)],
            capturedAtUptime: 100.0
        )
    )
    try issue33Expect(first == nil, "initial baseline sample should return nil rate")

    // Sample 2: counter resets to 0 one second later (must return nil, NOT ~4.24 GB/s).
    let afterReset = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 0, sent: 0, interfaceIndex: 6)],
            capturedAtUptime: 101.0
        )
    )
    try issue33Expect(afterReset == nil, "reset to zero must return nil and rebaseline")

    // Sample 3 & 4: genuine 64-bit progression crossing UInt32.max reports exact delta.
    _ = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: UInt64(UInt32.max) - 500, sent: 0, interfaceIndex: 6)],
            capturedAtUptime: 102.0
        )
    )
    let afterBoundary = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: UInt64(UInt32.max) + 1_501, sent: 400, interfaceIndex: 6)],
            capturedAtUptime: 103.0
        )
    )
    try issue33ExpectEqual(afterBoundary?.down, 2_001)
    try issue33ExpectEqual(afterBoundary?.up, 400)

    // Reset to zero from a high counter also returns nil.
    let resetFromHigh = NetworkCollector.rates(
        from: NetworkCounterSample(index: 6, generation: 0, rxBytes: 3_500_000_000, txBytes: 0, rxPackets: 100, txPackets: 0, uptime: 10.0),
        to: NetworkCounterSample(index: 6, generation: 0, rxBytes: 0, txBytes: 0, rxPackets: 0, txPackets: 0, uptime: 11.0)
    )
    try issue33Expect(resetFromHigh == nil, "reset from high counter to zero must return nil")
}

@MainActor
private func testCustomOutOfRangeIntervalsNormalizeAndFormatSafely() throws {
    let hugeRotation = PageRotationConfig(enabled: true, intervalSeconds: 1e30).normalized()
    try issue33ExpectEqual(hugeRotation.intervalSeconds, PageRotationConfig.maxIntervalSeconds)

    let hugeProcess = ProcessMonitoringConfig(enabled: true, refreshIntervalSeconds: 1e30, limit: 5).normalized()
    try issue33ExpectEqual(hugeProcess.refreshIntervalSeconds, ProcessMonitoringConfig.maxRefreshIntervalSeconds)

    // Direct formatting must never trap even for unnormalized out-of-Int-range doubles.
    try issue33ExpectEqual(SettingsViewModel.formattedCustomInterval(45), "Custom (45s)")
    try issue33Expect(SettingsViewModel.formattedCustomInterval(1e30).hasPrefix("Custom ("), "huge finite value should format safely")
    try issue33Expect(SettingsViewModel.formattedCustomInterval(Double.greatestFiniteMagnitude).hasPrefix("Custom ("), "greatestFiniteMagnitude should format safely")
    try issue33Expect(SettingsViewModel.formattedCustomInterval(Double(Int.max)).hasPrefix("Custom ("), "Double(Int.max) should format safely")
    try issue33ExpectEqual(SettingsViewModel.formattedCustomInterval(.nan), "Custom")
    try issue33ExpectEqual(SettingsViewModel.formattedCustomInterval(.infinity), "Custom")
}

private func testConfigExportSupportsLongValidFilenames() throws {
    let dir = try makeIssue33TempDirectory("long-export-name")
    let store = ConfigStore(configDirectoryURL: dir.appendingPathComponent("config-dir", isDirectory: true))
    let exportDir = dir.appendingPathComponent("exports", isDirectory: true)
    try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

    let name214 = String(repeating: "a", count: 209) + ".json"
    try issue33ExpectEqual(name214.utf8.count, 214)
    let target214 = exportDir.appendingPathComponent(name214)

    try store.export(.default, to: target214)
    try issue33Expect(FileManager.default.fileExists(atPath: target214.path), "214-char export should succeed")
    let imported = try store.importConfig(from: target214)
    try issue33ExpectEqual(imported.schemaVersion, AppConfig.default.schemaVersion)

    let attrs = try FileManager.default.attributesOfItem(atPath: target214.path)
    let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    try issue33ExpectEqual(mode & 0o777, 0o600)

    let name240 = String(repeating: "b", count: 235) + ".json"
    let target240 = exportDir.appendingPathComponent(name240)
    try store.export(.default, to: target240)
    try issue33Expect(FileManager.default.fileExists(atPath: target240.path), "240-char export should succeed")
}

private func testConfigBackupsPreserveCollidingSameSecondFiles() throws {
    let dir = try makeIssue33TempDirectory("backup-collisions")
    let store = ConfigStore(configDirectoryURL: dir)

    // Two invalid configs loaded within the same second must create two distinct backups.
    try SecureFileStore.write(Data("{bad-first".utf8), to: store.configURL)
    _ = store.load()
    try SecureFileStore.write(Data("{bad-second".utf8), to: store.configURL)
    _ = store.load()

    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    let invalidBackups = names.filter { $0.hasPrefix("config.invalid-") }.sorted()
    try issue33ExpectEqual(invalidBackups.count, 2)
    let contents = Set(try invalidBackups.map {
        try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)
    })
    try issue33ExpectEqual(contents, Set(["{bad-first", "{bad-second"]))

    // Direct SecureFileStore.copy must refuse to overwrite an existing destination by default.
    let src = dir.appendingPathComponent("src.txt")
    let dst = dir.appendingPathComponent("dst.txt")
    try SecureFileStore.write(Data("original".utf8), to: dst)
    try SecureFileStore.write(Data("replacement".utf8), to: src)
    var threwEExist = false
    do {
        try SecureFileStore.copy(from: src, to: dst)
    } catch let error as NSError {
        threwEExist = (error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST))
    }
    try issue33Expect(threwEExist, "SecureFileStore.copy must fail with EEXIST instead of overwriting")
    try issue33ExpectEqual(try String(contentsOf: dst, encoding: .utf8), "original")
}

private func testCodexTodayTokensMatchesChartOnDuplicateBuckets() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
    let todayKey = CodexDailyUsage.dateKey(for: now, calendar: calendar)

    let account = CodexAccountUsage(
        lifetimeTokens: 1_000,
        peakDailyTokens: 500,
        longestRunningTurnSeconds: 60,
        currentStreakDays: 2,
        longestStreakDays: 3,
        dailyUsage: [
            CodexDailyUsage(date: todayKey, tokens: 200),
            CodexDailyUsage(date: todayKey, tokens: 150)
        ]
    )

    let todayTotal = account.todayTokens(now: now, calendar: calendar)
    let chartToday = account.recentDailyUsage(days: 3, now: now, calendar: calendar).last?.tokens
    try issue33ExpectEqual(todayTotal, 350)
    try issue33ExpectEqual(chartToday, 350)
}

private func testCodexStreamingFramerAndSessionCollectorBounds() throws {
    // Part A: CodexLineFramer scans a 512 KiB chunked line in strictly O(N) (no rescanning).
    var framer = CodexLineFramer(maxBufferBytes: 1_024 * 1_024)
    let chunkSize = 4_096
    let chunkCount = 128 // 512 KiB
    let chunk = Data(repeating: 0x61, count: chunkSize)
    for _ in 0..<chunkCount {
        let emitted = try framer.append(chunk)
        try issue33Expect(emitted.isEmpty, "unfinished line chunks should not emit lines early")
    }
    let finalLines = try framer.append(Data([0x0A]))
    try issue33ExpectEqual(finalLines.count, 1)
    try issue33ExpectEqual(finalLines[0].count, chunkSize * chunkCount)
    try issue33ExpectEqual(framer.totalBytesScanned, chunkSize * chunkCount + 1)

    var smallFramer = CodexLineFramer(maxBufferBytes: 128)
    var threwOverflow = false
    do {
        _ = try smallFramer.append(Data(repeating: 0x62, count: 129))
    } catch {
        threwOverflow = true
    }
    try issue33Expect(threwOverflow, "framer must reject lines exceeding maxBufferBytes")

    // Part B: CodexSessionCollector streams with explicit per-read and per-line bounds.
    let dir = try makeIssue33TempDirectory("codex-session-bounds")
    let sessionsDir = dir.appendingPathComponent("sessions/2026/11/30", isDirectory: true)
    try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    let sessionFile = sessionsDir.appendingPathComponent("rollout-large.jsonl")

    let now = Date()
    let timestamp = ISO8601DateFormatter().string(from: now)
    let metaLine = "{\"timestamp\":\"\(timestamp)\",\"type\":\"session_meta\",\"payload\":{\"id\":\"sess-large\",\"cwd\":\"/tmp/demo\"}}\n"
    let oversizedLine = "{\"timestamp\":\"\(timestamp)\",\"type\":\"response_item\",\"payload\":\"" + String(repeating: "x", count: 1_500_000) + "\"}\n"
    let tokenLine1 = "{\"timestamp\":\"\(timestamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"model_context_window\":200000,\"last_token_usage\":{\"total_tokens\":4000,\"input_tokens\":3000,\"cached_input_tokens\":1000,\"output_tokens\":1000,\"reasoning_output_tokens\":200},\"total_token_usage\":{\"total_tokens\":12000}}}}\n"

    var initialData = Data(metaLine.utf8)
    initialData.append(Data(oversizedLine.utf8))
    initialData.append(Data(tokenLine1.utf8))
    try initialData.write(to: sessionFile)

    let readChunkLimit = 16_384
    let lineBufferLimit = 65_536
    let collector = CodexSessionCollector(
        codexHomeURL: dir,
        discoveryIntervalSeconds: 0,
        initialTailByteLimit: 4_000_000,
        readChunkByteLimit: readChunkLimit,
        maxBufferedLineBytes: lineBufferLimit
    )

    let firstSessions = collector.collect(limit: 3, showProjectNames: true, now: now)
    try issue33ExpectEqual(firstSessions.count, 1)
    try issue33ExpectEqual(firstSessions[0].id, "sess-large")
    try issue33ExpectEqual(firstSessions[0].sessionTotalTokens, 12_000)
    try issue33Expect(collector.maxObservedReadBytes <= readChunkLimit, "per-read allocation \(collector.maxObservedReadBytes) exceeded \(readChunkLimit)")
    try issue33Expect(collector.maxObservedBufferBytes <= lineBufferLimit + 1, "line buffer \(collector.maxObservedBufferBytes) exceeded \(lineBufferLimit + 1)")

    // Append another large oversized line + updated token_count to test incremental update() streaming bound.
    let tokenLine2 = "{\"timestamp\":\"\(timestamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"model_context_window\":200000,\"last_token_usage\":{\"total_tokens\":6000,\"input_tokens\":4500,\"cached_input_tokens\":1500,\"output_tokens\":1500,\"reasoning_output_tokens\":300},\"total_token_usage\":{\"total_tokens\":25000}}}}\n"
    let handle = try FileHandle(forWritingTo: sessionFile)
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data(oversizedLine.utf8))
    try handle.write(contentsOf: Data(tokenLine2.utf8))

    let secondSessions = collector.collect(limit: 3, showProjectNames: true, now: now)
    try issue33ExpectEqual(secondSessions.count, 1)
    try issue33ExpectEqual(secondSessions[0].sessionTotalTokens, 25_000)
    try issue33Expect(collector.maxObservedReadBytes <= readChunkLimit, "incremental read allocation exceeded \(readChunkLimit)")
    try issue33Expect(collector.maxObservedBufferBytes <= lineBufferLimit + 1, "incremental line buffer exceeded \(lineBufferLimit + 1)")
}

private func testInterfaceResetWithNonzeroTrafficRebaselinesWithoutHistorySpike() throws {
    let collector = NetworkCollector()
    let historyStore = MetricHistoryStore()
    let historyConfig = HistoryConfig.default
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func recordSample(_ speed: (down: Double, up: Double)?, at offset: TimeInterval) -> SystemHistory {
        let timestamp = baseDate.addingTimeInterval(offset)
        var snapshot = SystemSnapshot.empty
        snapshot.capturedAt = timestamp
        snapshot.metricStates[.network] = .active(at: timestamp)
        snapshot.network.downBytesPerSecond = speed?.down ?? 0
        snapshot.network.upBytesPerSecond = speed?.up ?? 0
        snapshot.network.hasRateSample = speed != nil
        return historyStore.record(snapshot: snapshot, config: historyConfig, at: timestamp)
    }

    // Exact follow-up #1 reproduction:
    // 3,200,000,000 -> 1,000 bytes two seconds later must return nil and rebaseline instead of ~547 MB/s.
    let first = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 3_200_000_000, sent: 500_000, interfaceIndex: 6)],
            capturedAtUptime: 100.0
        )
    )
    try issue33Expect(first == nil, "first observation must establish baseline with nil rate")
    _ = recordSample(first, at: 0)

    let afterResetTwoSeconds = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 1_000, sent: 200, interfaceIndex: 6)],
            capturedAtUptime: 102.0
        )
    )
    try issue33Expect(afterResetTwoSeconds == nil, "counter drop with fresh nonzero traffic must return nil")
    _ = recordSample(afterResetTwoSeconds, at: 2)

    // Next sample after rebaseline measures normal traffic from 1,000 -> 5,000 over 2 seconds (2,000 B/s).
    let afterRebaseline = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 5_000, sent: 1_200, interfaceIndex: 6)],
            capturedAtUptime: 104.0
        )
    )
    try issue33ExpectEqual(afterRebaseline?.down, 2_000)
    try issue33ExpectEqual(afterRebaseline?.up, 500)
    let history = recordSample(afterRebaseline, at: 4)
    try issue33ExpectEqual(history.samples.map(\.networkDownBytesPerSecond), [nil, nil, 2_000])

    // Recreated same-named interface (new kernel index) returns nil even with nonzero/higher traffic.
    let recreatedCollector = NetworkCollector()
    _ = recreatedCollector.sampleSpeed(
        from: NetworkByteSample(
            interface: "utun0",
            countersByInterface: [
                "utun0": InterfaceByteCounters(
                    received: 3_200_000_000,
                    sent: 100,
                    interfaceIndex: 12,
                    receivedPackets: 2_500_000,
                    sentPackets: 10
                )
            ],
            capturedAtUptime: 200.0
        )
    )
    let recreated = recreatedCollector.sampleSpeed(
        from: NetworkByteSample(
            interface: "utun0",
            countersByInterface: [
                "utun0": InterfaceByteCounters(
                    received: 1_000,
                    sent: 9_000,
                    interfaceIndex: 14,
                    receivedPackets: 2,
                    sentPackets: 20
                )
            ],
            capturedAtUptime: 202.0
        )
    )
    try issue33Expect(recreated == nil, "recreated interface index must return nil and rebaseline")

    let afterRecreateIncrement = recreatedCollector.sampleSpeed(
        from: NetworkByteSample(
            interface: "utun0",
            countersByInterface: [
                "utun0": InterfaceByteCounters(
                    received: 3_000,
                    sent: 10_000,
                    interfaceIndex: 14,
                    receivedPackets: 5,
                    sentPackets: 25
                )
            ],
            capturedAtUptime: 203.0
        )
    )
    try issue33ExpectEqual(afterRecreateIncrement?.down, 2_000)
    try issue33ExpectEqual(afterRecreateIncrement?.up, 1_000)

    // Live macOS NET_RT_IFLIST2 sampling remains healthy.
    try issue33Expect(collector.readInterfaceCountersViaSysctl(matching: nil) != nil, "NET_RT_IFLIST2 sysctl should succeed on macOS")
    _ = collector.sample()
}

@MainActor
private func testSlowUpgradeQuitPreservesAutomaticLaunchAndHonorsDisable() async throws {
    // Subcase A: Delayed unregistration completes AFTER the 5-second termination deadline.
    do {
        let dir = try makeIssue33TempDirectory("followup-quit-after-deadline")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = Issue33MockAppService(status: .notRegistered)
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.6+15",
            registrationRetryDelaysNanoseconds: [0],
            retrySleep: { _ in }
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
        try await issue33Eventually { watchdog.hasPendingUnregister }

        // Quitting suppresses relaunch for the current login session while deferring termination.
        let currentSessionPolicy = RelaunchPolicy(configDirectoryURL: dir, sessionIdentifier: 77)
        try currentSessionPolicy.suppress()

        var replies: [Bool] = []
        let immediate = coordinator.shouldTerminateImmediately { replies.append($0) }
        try issue33Expect(!immediate, "quit should defer while upgrade refresh is pending")
        try await issue33Eventually { timeoutContinuation != nil }

        // Expire the 5-second termination deadline before unregistration returns.
        timeoutContinuation?.resume(returning: ())
        timeoutContinuation = nil
        try await issue33Eventually { replies.count == 1 }
        try issue33ExpectEqual(replies, [true])
        try issue33Expect(currentSessionPolicy.isSuppressed, "current login session must remain suppressed after quit")

        // Delayed unregistration completes after the deadline.
        watchdog.completePendingUnregister()
        try await issue33Eventually { !coordinator.isPreparing }

        try issue33ExpectEqual(watchdog.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(watchdog.registerCalls, 0)
        try issue33ExpectEqual(legacy.appServiceStatus, .enabled)
        try issue33ExpectEqual(legacy.registerCalls, 1)
        try issue33ExpectEqual(try String(contentsOf: pendingURL, encoding: .utf8), "0.4.6+15")

        // Next login session is not suppressed; automatic launch via legacyMainAppService restores watchdog.
        let nextSessionPolicy = RelaunchPolicy(configDirectoryURL: dir, sessionIdentifier: 78)
        try issue33Expect(!nextSessionPolicy.isSuppressed, "next login session must not be suppressed")
        try await service.prepareForLaunch()

        try issue33ExpectEqual(watchdog.appServiceStatus, .enabled)
        try issue33ExpectEqual(watchdog.registerCalls, 1)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(legacy.unregisterCalls, 1)
        try issue33ExpectEqual(try String(contentsOf: versionURL, encoding: .utf8), "0.4.6+15")
        try issue33Expect(!FileManager.default.fileExists(atPath: pendingURL.path), "pending marker must clear once watchdog is restored")
    }

    // Subcase B: Unregistration completes BEFORE the termination deadline (normal fast path).
    do {
        let dir = try makeIssue33TempDirectory("followup-quit-before-deadline")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = Issue33MockAppService(status: .notRegistered)
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.6+15",
            registrationRetryDelaysNanoseconds: [0],
            retrySleep: { _ in }
        )

        let coordinator = LoginItemLaunchCoordinator(
            service: service,
            terminationTimeoutNanoseconds: 60_000_000_000
        )
        coordinator.startPreparation(onError: { _ in }, onStatusUpdate: { _ in })
        try await issue33Eventually { watchdog.hasPendingUnregister }

        var replies: [Bool] = []
        let immediate = coordinator.shouldTerminateImmediately { replies.append($0) }
        try issue33Expect(!immediate, "quit should wait for in-flight upgrade refresh")

        watchdog.completePendingUnregister()
        try await issue33Eventually { !coordinator.isPreparing && replies.count == 1 }

        try issue33ExpectEqual(replies, [true])
        try issue33ExpectEqual(watchdog.appServiceStatus, .enabled)
        try issue33ExpectEqual(watchdog.registerCalls, 1)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(legacy.registerCalls, 0)
        try issue33Expect(!FileManager.default.fileExists(atPath: pendingURL.path), "fast completion must clear pending marker")
    }

    // Subcase C: Explicit user disable during slow upgrade must NOT install a fallback login item.
    do {
        let dir = try makeIssue33TempDirectory("followup-quit-explicit-disable")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = Issue33MockAppService(status: .notRegistered)
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.6+15"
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
        try await issue33Eventually { watchdog.hasPendingUnregister }

        try service.setEnabled(false)

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }
        try await issue33Eventually { timeoutContinuation != nil }

        timeoutContinuation?.resume(returning: ())
        timeoutContinuation = nil
        try await issue33Eventually { replies.count == 1 }

        watchdog.completePendingUnregister()
        try await issue33Eventually { !coordinator.isPreparing }

        try issue33ExpectEqual(replies, [true])
        try issue33ExpectEqual(watchdog.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(watchdog.registerCalls, 0)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(legacy.registerCalls, 0)
        try issue33Expect(!FileManager.default.fileExists(atPath: pendingURL.path), "explicit disable must keep pending marker cleared")
        try issue33Expect(!FileManager.default.fileExists(atPath: versionURL.path), "explicit disable must keep version marker cleared")
    }

    // Subcase D: Explicit disable then re-enable while old unregistration is still hung preserves fallback on timeout.
    do {
        let dir = try makeIssue33TempDirectory("followup-quit-reenable-timeout")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = Issue33MockAppService(status: .notRegistered)
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.6+15",
            registrationRetryDelaysNanoseconds: [0],
            retrySleep: { _ in }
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
        try await issue33Eventually { watchdog.hasPendingUnregister }

        try service.setEnabled(false)
        try service.setEnabled(true)

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }
        try await issue33Eventually { timeoutContinuation != nil }

        timeoutContinuation?.resume(returning: ())
        timeoutContinuation = nil
        try await issue33Eventually { replies.count == 1 }

        // Old unregistration completes late and clears the newly registered watchdog.
        watchdog.completePendingUnregister()
        try await issue33Eventually { !coordinator.isPreparing }

        try issue33ExpectEqual(watchdog.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(legacy.appServiceStatus, .enabled)

        // Next launch automatically restores the watchdog and removes the temporary legacy fallback.
        try await service.prepareForLaunch()
        try issue33ExpectEqual(watchdog.appServiceStatus, .enabled)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
    }
}

private func testCanceledCodexStartupCannotBlockNewerCacheWrite() async throws {
    func verifySchedule(label: String, releaseOldBeforeNewCompletes: Bool) async throws {
        let dir = try makeIssue33TempDirectory("followup-codex-startup-\(label)")
        let cacheURL = dir.appendingPathComponent("codex-usage-cache.json")
        let fakeCLI = dir.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: fakeCLI)

        let oldLoadStarted = Issue33AsyncFlag()
        let oldLoadGate = Issue33AsyncGate()
        let newLimitsStarted = Issue33AsyncFlag()
        let newLimitsGate = Issue33AsyncGate()

        let oldClient = Issue33MockCodexClient(
            usage: CodexAccountUsage(
                lifetimeTokens: 50,
                peakDailyTokens: 50,
                longestRunningTurnSeconds: 5,
                currentStreakDays: 1,
                longestStreakDays: 1,
                dailyUsage: []
            ),
            limitsHandler: {
                CodexRateLimits(
                    planType: "old-plan",
                    isUnlimited: false,
                    hasCredits: false,
                    creditBalance: nil,
                    primary: nil,
                    secondary: nil
                )
            }
        )

        let newClient = Issue33MockCodexClient(
            usage: CodexAccountUsage(
                lifetimeTokens: 200,
                peakDailyTokens: 200,
                longestRunningTurnSeconds: 15,
                currentStreakDays: 3,
                longestStreakDays: 3,
                dailyUsage: []
            ),
            limitsHandler: {
                await newLimitsStarted.mark()
                await newLimitsGate.wait()
                return CodexRateLimits(
                    planType: "pro",
                    isUnlimited: false,
                    hasCredits: true,
                    creditBalance: nil,
                    primary: nil,
                    secondary: nil
                )
            }
        )

        let oldService = CodexUsageService(
            cacheURL: cacheURL,
            makeClient: { _ in oldClient },
            resolveExecutable: { _, _ in fakeCLI },
            loadCacheData: { url in
                await oldLoadStarted.mark()
                await oldLoadGate.wait()
                return try? Data(contentsOf: url)
            }
        )
        let newService = CodexUsageService(
            cacheURL: cacheURL,
            makeClient: { _ in newClient },
            resolveExecutable: { _, _ in fakeCLI }
        )

        var config = CodexAgentConfig.default
        config.enabled = true
        config.codexHomePath = dir.path
        let runConfig = config

        // 1. Start old run and hold it right after it begins loading its local cache.
        let oldTask = Task {
            await oldService.run(config: runConfig) { _ in }
        }
        try await issue33Eventually { await oldLoadStarted.value }

        // 2. Cancel the old run and start a new one, holding the new run's final response.
        oldTask.cancel()

        let newUpdates = Issue33SnapshotBox()
        let newTask = Task {
            await newService.run(config: runConfig) { snapshot in
                Task { await newUpdates.store(snapshot) }
            }
        }
        try await issue33Eventually { await newLimitsStarted.value }

        if releaseOldBeforeNewCompletes {
            // 3. Stop/release the canceled old run BEFORE the new run completes.
            await oldService.stop()
            await oldLoadGate.open()
            await oldTask.value

            // 4. Complete the new run.
            await newLimitsGate.open()
        } else {
            // Control schedule: complete the new run before releasing the canceled old run.
            await newLimitsGate.open()
            try await issue33Eventually {
                let latest = await newUpdates.latest
                return latest?.status == .live && latest?.account?.lifetimeTokens == 200
            }
            await oldService.stop()
            await oldLoadGate.open()
            await oldTask.value
        }

        try await issue33Eventually {
            let latest = await newUpdates.latest
            return latest?.status == .live
                && latest?.account?.lifetimeTokens == 200
                && latest?.rateLimits?.planType == "pro"
        }

        newTask.cancel()
        await newService.stop()
        await newTask.value

        try issue33Expect(
            FileManager.default.fileExists(atPath: cacheURL.path),
            "cache file must be persisted for schedule \(label)"
        )
        let cachedData = try Data(contentsOf: cacheURL)
        let json = try JSONSerialization.jsonObject(with: cachedData) as? [String: Any]
        let account = json?["account"] as? [String: Any]
        let rateLimits = json?["rateLimits"] as? [String: Any]
        try issue33ExpectEqual((account?["lifetimeTokens"] as? NSNumber)?.int64Value, 200)
        try issue33ExpectEqual(rateLimits?["planType"] as? String, "pro")

        // Verify a later run with network/app-server unavailable reads the persisted cache.
        let offlineClient = Issue33MockCodexClient(
            usage: CodexAccountUsage(
                lifetimeTokens: 0,
                peakDailyTokens: 0,
                longestRunningTurnSeconds: 0,
                currentStreakDays: 0,
                longestStreakDays: 0,
                dailyUsage: []
            ),
            startHandler: { throw CodexAppServerError.notRunning },
            limitsHandler: { throw CodexAppServerError.notRunning }
        )
        let offlineService = CodexUsageService(
            cacheURL: cacheURL,
            makeClient: { _ in offlineClient },
            resolveExecutable: { _, _ in fakeCLI }
        )
        let offlineUpdates = Issue33SnapshotBox()
        let offlineTask = Task {
            await offlineService.run(config: runConfig) { snapshot in
                Task { await offlineUpdates.store(snapshot) }
            }
        }
        try await issue33Eventually {
            let latest = await offlineUpdates.latest
            return latest?.status == .cached
                && latest?.account?.lifetimeTokens == 200
                && latest?.rateLimits?.planType == "pro"
        }
        offlineTask.cancel()
        await offlineService.stop()
        await offlineTask.value
    }

    try await verifySchedule(label: "old-released-first", releaseOldBeforeNewCompletes: true)
    try await verifySchedule(label: "new-completed-first", releaseOldBeforeNewCompletes: false)
}

@MainActor
private func testIssue38QuitPreservesFallbackOnEarlyRetryExhaustionAndReportsFailures() async throws {
    // Subcase 1: Watchdog registration retries exhaust BEFORE the 5-second termination deadline;
    // fallback must become enabled before the exit reply, cleanup must not register it again,
    // current-session Quit stays suppressed, and later watchdog recovery reconciles the fallback.
    do {
        let dir = try makeIssue33TempDirectory("issue38-early-retry-exhaustion")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(
            status: .enabled,
            statusAfterRegister: .notFound
        )
        let legacy = Issue33MockAppService(status: .notRegistered)
        var retryContinuation: CheckedContinuation<Void, Error>?
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.7+16",
            registrationRetryDelaysNanoseconds: [250_000_000],
            retrySleep: { _ in
                try await withCheckedThrowingContinuation { continuation in
                    retryContinuation = continuation
                }
            }
        )

        var timeoutArmed = false
        var timeoutContinuation: CheckedContinuation<Void, Error>?
        let coordinator = LoginItemLaunchCoordinator(
            service: service,
            terminationTimeoutNanoseconds: 5_000_000_000,
            sleep: { _ in
                timeoutArmed = true
                try await withCheckedThrowingContinuation { continuation in
                    timeoutContinuation = continuation
                }
            }
        )

        var recordedErrors: [Error] = []
        coordinator.startPreparation(
            onError: { recordedErrors.append($0) },
            onStatusUpdate: { _ in }
        )
        try await issue33Eventually { retryContinuation != nil }
        try issue33ExpectEqual(watchdog.registerCalls, 1)
        try issue33ExpectEqual(legacy.registerCalls, 0)

        let currentSessionPolicy = RelaunchPolicy(configDirectoryURL: dir, sessionIdentifier: 81)
        try currentSessionPolicy.suppress()

        var replies: [Bool] = []
        var legacyStatusAtReply: AppServiceStatus?
        var legacyRegisterCallsAtReply: Int?
        let immediate = coordinator.shouldTerminateImmediately { shouldTerminate in
            legacyStatusAtReply = legacy.appServiceStatus
            legacyRegisterCallsAtReply = legacy.registerCalls
            replies.append(shouldTerminate)
        }
        try issue33Expect(!immediate, "quit should defer during watchdog registration retry backoff")
        try await issue33Eventually { timeoutArmed }

        // Exhaust retries BEFORE the 5-second deadline fires.
        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await issue33Eventually { !coordinator.isPreparing && replies.count == 1 }

        // Timeout was canceled without ever firing; fallback became enabled BEFORE the exit reply.
        timeoutContinuation?.resume(throwing: CancellationError())
        timeoutContinuation = nil
        try issue33ExpectEqual(replies, [true])
        try issue33ExpectEqual(watchdog.registerCalls, 2)
        try issue33ExpectEqual(watchdog.appServiceStatus, .notFound)
        try issue33ExpectEqual(legacyStatusAtReply, .enabled)
        try issue33ExpectEqual(legacyRegisterCallsAtReply, 1)
        try issue33ExpectEqual(coordinator.lastTerminationPreservationOutcome, .preserved)
        try issue33Expect(coordinator.lastTerminationPreservationOutcome.isEligibleForAutomaticLaunch, "enabled fallback should be eligible for automatic launch")
        try issue33Expect(currentSessionPolicy.isSuppressed, "explicit quit must remain suppressed for current session")
        try issue33ExpectEqual(try String(contentsOf: pendingURL, encoding: .utf8), "0.4.7+16")

        // Subsequent teardown cleanup must not attempt another fallback registration.
        coordinator.cancelAll()
        try issue33ExpectEqual(legacy.registerCalls, 1)

        // Later launch where watchdog succeeds reconciles and unregisters the temporary fallback.
        watchdog.statusAfterRegister = .enabled
        try await service.prepareForLaunch()
        try issue33ExpectEqual(watchdog.appServiceStatus, .enabled)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(legacy.unregisterCalls, 1)
        try issue33ExpectEqual(try String(contentsOf: versionURL, encoding: .utf8), "0.4.7+16")
        try issue33Expect(!FileManager.default.fileExists(atPath: pendingURL.path), "pending marker must clear after watchdog recovery")
        try issue33ExpectEqual(recordedErrors.count, 1)
    }

    // Subcase 2: OS places fallback login item into .requiresApproval; it is NOT eligible for
    // automatic launch, the failure to preserve automatic launch is reported, and consent is not bypassed.
    do {
        let dir = try makeIssue33TempDirectory("issue38-fallback-requires-approval")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(status: .enabled, statusAfterRegister: .notFound)
        let legacy = Issue33MockAppService(status: .notRegistered, statusAfterRegister: .requiresApproval)
        var retryContinuation: CheckedContinuation<Void, Error>?
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.7+16",
            registrationRetryDelaysNanoseconds: [250_000_000],
            retrySleep: { _ in
                try await withCheckedThrowingContinuation { continuation in
                    retryContinuation = continuation
                }
            }
        )

        let coordinator = LoginItemLaunchCoordinator(
            service: service,
            terminationTimeoutNanoseconds: 60_000_000_000
        )

        var recordedErrors: [Error] = []
        coordinator.startPreparation(
            onError: { recordedErrors.append($0) },
            onStatusUpdate: { _ in }
        )
        try await issue33Eventually { retryContinuation != nil }

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }

        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await issue33Eventually { !coordinator.isPreparing && replies.count == 1 }

        try issue33ExpectEqual(replies, [true])
        try issue33ExpectEqual(legacy.registerCalls, 1)
        try issue33ExpectEqual(legacy.appServiceStatus, .requiresApproval)
        try issue33ExpectEqual(coordinator.lastTerminationPreservationOutcome, .requiresApproval)
        try issue33Expect(!coordinator.lastTerminationPreservationOutcome.isEligibleForAutomaticLaunch, "requiresApproval must not be treated as eligible for automatic launch")
        try issue33Expect(
            recordedErrors.contains { ($0 as? LoginItemServiceError) == .fallbackRequiresApproval },
            "requiresApproval fallback outcome must be reported via onError"
        )

        coordinator.cancelAll()
        try issue33ExpectEqual(legacy.registerCalls, 1)

        // Later successful watchdog registration cleans up the leftover requiresApproval fallback.
        watchdog.statusAfterRegister = .enabled
        try await service.prepareForLaunch()
        try issue33ExpectEqual(watchdog.appServiceStatus, .enabled)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(legacy.unregisterCalls, 1)
    }

    // Subcase 3: OS throws an error when registering fallback; Quit still completes, failure is
    // reported via onError, and cleanup does not retry registration.
    do {
        let dir = try makeIssue33TempDirectory("issue38-fallback-register-error")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let osError = NSError(
            domain: "GlancePaneTest",
            code: 91,
            userInfo: [NSLocalizedDescriptionKey: "BTM rejected registration"]
        )
        let watchdog = Issue33MockAppService(status: .enabled, statusAfterRegister: .notFound)
        let legacy = Issue33MockAppService(status: .notRegistered, registerError: osError)
        var retryContinuation: CheckedContinuation<Void, Error>?
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.7+16",
            registrationRetryDelaysNanoseconds: [250_000_000],
            retrySleep: { _ in
                try await withCheckedThrowingContinuation { continuation in
                    retryContinuation = continuation
                }
            }
        )

        let coordinator = LoginItemLaunchCoordinator(
            service: service,
            terminationTimeoutNanoseconds: 60_000_000_000
        )

        var recordedErrors: [Error] = []
        coordinator.startPreparation(
            onError: { recordedErrors.append($0) },
            onStatusUpdate: { _ in }
        )
        try await issue33Eventually { retryContinuation != nil }

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }

        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await issue33Eventually { !coordinator.isPreparing && replies.count == 1 }

        try issue33ExpectEqual(replies, [true])
        try issue33ExpectEqual(legacy.registerCalls, 1)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(coordinator.lastTerminationPreservationOutcome, .failed("BTM rejected registration"))
        try issue33Expect(!coordinator.lastTerminationPreservationOutcome.isEligibleForAutomaticLaunch, "failed fallback must not be eligible for automatic launch")
        try issue33Expect(
            recordedErrors.contains { ($0 as? LoginItemServiceError) == .fallbackRegistrationFailed("BTM rejected registration") },
            "fallback registration error must be reported via onError"
        )

        coordinator.cancelAll()
        try issue33ExpectEqual(legacy.registerCalls, 1)
    }

    // Subcase 4: Explicit user disable during retry backoff keeps fallback disabled.
    do {
        let dir = try makeIssue33TempDirectory("issue38-explicit-disable-during-retry")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = Issue33MockAppService(status: .enabled, statusAfterRegister: .notFound)
        let legacy = Issue33MockAppService(status: .notRegistered)
        var retryContinuation: CheckedContinuation<Void, Error>?
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: legacy,
            registrationVersionURL: versionURL,
            refreshPendingURL: pendingURL,
            currentBuildIdentifier: "0.4.7+16",
            registrationRetryDelaysNanoseconds: [250_000_000],
            retrySleep: { _ in
                try await withCheckedThrowingContinuation { continuation in
                    retryContinuation = continuation
                }
            }
        )

        let coordinator = LoginItemLaunchCoordinator(
            service: service,
            terminationTimeoutNanoseconds: 60_000_000_000
        )
        coordinator.startPreparation(onError: { _ in }, onStatusUpdate: { _ in })
        try await issue33Eventually { retryContinuation != nil }

        try service.setEnabled(false)

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }

        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await issue33Eventually { !coordinator.isPreparing && replies.count == 1 }

        try issue33ExpectEqual(replies, [true])
        try issue33ExpectEqual(legacy.registerCalls, 0)
        try issue33ExpectEqual(legacy.appServiceStatus, .notRegistered)
        try issue33ExpectEqual(watchdog.registerCalls, 1)
        try issue33ExpectEqual(watchdog.unregisterCalls, 0)
        try issue33ExpectEqual(watchdog.appServiceStatus, .notFound)
        try issue33ExpectEqual(coordinator.lastTerminationPreservationOutcome, .notNeeded)
    }
}

private func testIssue39SameIndexResetAndGenerationInvalidationStayOutOfHistory() throws {
    // 1. Exact Issue #39 reproduction: same index, rxBytes drops 3,200,000,000 -> 140,800,000
    // while rxPackets overtakes 2,100,000 -> 2,200,000 over two seconds. Must return nil (no ~618 MB/s spike).
    let beforeReset = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 3_200_000_000,
        txBytes: 500_000,
        rxPackets: 2_100_000,
        txPackets: 4_000,
        uptime: 100.0
    )
    let afterSameIndexReset = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 140_800_000,
        txBytes: 500_000,
        rxPackets: 2_200_000,
        txPackets: 4_000,
        uptime: 102.0
    )
    try issue33Expect(
        NetworkCollector.rates(from: beforeReset, to: afterSameIndexReset) == nil,
        "same-index reset must return nil even when rxPackets increased"
    )

    // 2. Changed generation with the same index must return nil even when ALL FOUR counters increased.
    let afterGenerationBumpAllIncreased = NetworkCounterSample(
        index: 6,
        generation: 2,
        rxBytes: 3_200_500_000,
        txBytes: 600_000,
        rxPackets: 2_250_000,
        txPackets: 5_000,
        uptime: 104.0
    )
    try issue33Expect(
        NetworkCollector.rates(from: beforeReset, to: afterGenerationBumpAllIncreased) == nil,
        "changed generation with same index must return nil even when all four counters increased"
    )

    // 3. Genuine 64-bit increase crossing 32-bit and signed 32-bit bounds:
    // 3,200,000,000 -> 5,494,967,296 over 2 seconds reports 1,147,483,648 B/s (~9.18 Gbps).
    let beforeBoundary = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 3_200_000_000,
        txBytes: 1_000,
        rxPackets: 2_100_000,
        txPackets: 10,
        uptime: 200.0
    )
    let afterBoundary = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 5_494_967_296,
        txBytes: 1_000,
        rxPackets: 3_700_000,
        txPackets: 10,
        uptime: 202.0
    )
    let boundaryRate = NetworkCollector.rates(from: beforeBoundary, to: afterBoundary)
    try issue33ExpectEqual(boundaryRate?.down, 1_147_483_648.0)
    try issue33ExpectEqual(boundaryRate?.up, 0.0)

    // 4. End-to-end integration through NetworkCollector -> NetworkStats -> MetricHistoryStore -> HistorySparkline:
    // verify missing/reset/generation-invalidated intervals stay nil in history and never scale chart around a false peak.
    let collector = NetworkCollector()
    let historyStore = MetricHistoryStore()
    let historyConfig = HistoryConfig.default
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func feed(_ sample: NetworkByteSample, at offset: TimeInterval) -> (rate: (down: Double, up: Double)?, history: SystemHistory) {
        let rate = collector.sampleSpeed(from: sample)
        let timestamp = baseDate.addingTimeInterval(offset)
        var snapshot = SystemSnapshot.empty
        snapshot.capturedAt = timestamp
        snapshot.metricStates[.network] = .active(at: timestamp)
        snapshot.network.downBytesPerSecond = rate?.down ?? 0
        snapshot.network.upBytesPerSecond = rate?.up ?? 0
        snapshot.network.hasRateSample = rate != nil
        let history = historyStore.record(snapshot: snapshot, config: historyConfig, at: timestamp)
        return (rate, history)
    }

    let initialGen = collector.currentGeneration(for: "en0")

    // t = 0: initial baseline (nil rate)
    let step0 = feed(
        NetworkByteSample(
            interface: "en0",
            countersByInterface: [
                "en0": InterfaceByteCounters(
                    received: 3_199_996_000,
                    sent: 499_000,
                    interfaceIndex: 6,
                    generation: initialGen,
                    receivedPackets: 2_099_990,
                    sentPackets: 3_990
                )
            ],
            capturedAtUptime: 100.0
        ),
        at: 0
    )
    try issue33Expect(step0.rate == nil, "baseline observation must return nil")

    // t = 2: normal traffic (+4,000 B over 2s -> 2,000 B/s)
    let step1 = feed(
        NetworkByteSample(
            interface: "en0",
            countersByInterface: [
                "en0": InterfaceByteCounters(
                    received: 3_200_000_000,
                    sent: 500_000,
                    interfaceIndex: 6,
                    generation: initialGen,
                    receivedPackets: 2_100_000,
                    sentPackets: 4_000
                )
            ],
            capturedAtUptime: 102.0
        ),
        at: 2
    )
    try issue33ExpectEqual(step1.rate?.down, 2_000)
    try issue33ExpectEqual(step1.rate?.up, 500)

    // t = 4: same-index reset with growing packets (must return nil, NOT 617,883,648 B/s, and replace baseline)
    let step2 = feed(
        NetworkByteSample(
            interface: "en0",
            countersByInterface: [
                "en0": InterfaceByteCounters(
                    received: 140_800_000,
                    sent: 500_000,
                    interfaceIndex: 6,
                    generation: initialGen,
                    receivedPackets: 2_200_000,
                    sentPackets: 4_000
                )
            ],
            capturedAtUptime: 104.0
        ),
        at: 4
    )
    try issue33Expect(step2.rate == nil, "same-index reset with growing packets must return nil")

    // t = 6: observed lifecycle event bumps generation; all four counters increase, yet interval must return nil
    collector.recordInterfaceLifecycleEvent(for: "en0")
    let bumpedGen = collector.currentGeneration(for: "en0")
    try issue33Expect(bumpedGen != initialGen, "lifecycle event must advance collector generation")
    let step3 = feed(
        NetworkByteSample(
            interface: "en0",
            countersByInterface: [
                "en0": InterfaceByteCounters(
                    received: 140_900_000,
                    sent: 510_000,
                    interfaceIndex: 6,
                    generation: bumpedGen,
                    receivedPackets: 2_200_500,
                    sentPackets: 4_100
                )
            ],
            capturedAtUptime: 106.0
        ),
        at: 6
    )
    try issue33Expect(step3.rate == nil, "generation change with same index must return nil even when all counters grow")

    // t = 8: normal traffic after rebaseline (+8,000 B over 2s -> 4,000 B/s)
    let step4 = feed(
        NetworkByteSample(
            interface: "en0",
            countersByInterface: [
                "en0": InterfaceByteCounters(
                    received: 140_908_000,
                    sent: 512_000,
                    interfaceIndex: 6,
                    generation: bumpedGen,
                    receivedPackets: 2_200_510,
                    sentPackets: 4_105
                )
            ],
            capturedAtUptime: 108.0
        ),
        at: 8
    )
    try issue33ExpectEqual(step4.rate?.down, 4_000)
    try issue33ExpectEqual(step4.rate?.up, 1_000)

    // Verify history omitted all invalid/reset intervals and HistorySparkline scales around 4,000 B/s (not 618 MB/s).
    try issue33ExpectEqual(
        step4.history.samples.map(\.networkDownBytesPerSecond),
        [nil, 2_000, nil, nil, 4_000]
    )
    let sparkline = HistorySparkline(
        samples: step4.history.samples,
        primary: \.networkDownBytesPerSecond,
        secondary: \.networkUpBytesPerSecond,
        primaryColor: .blue,
        secondaryColor: .red
    )
    try issue33Expect(
        abs(sparkline.resolvedMaximum - (4_000.0 * 1.12)) < 0.001,
        "sparkline must scale to true peak (4480 B/s), got \(sparkline.resolvedMaximum)"
    )
}

private actor Issue33AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for continuation in pending {
            continuation.resume()
        }
    }
}

private actor Issue33AsyncFlag {
    private(set) var value = false
    func mark() { value = true }
}

private actor Issue33SnapshotBox {
    private(set) var latest: CodexUsageSnapshot?
    func store(_ snapshot: CodexUsageSnapshot) {
        latest = snapshot
    }
}

private actor Issue33RequestCounter {
    private var counts: [String: Int] = [:]
    func increment(for key: String) -> Int {
        let next = (counts[key] ?? 0) + 1
        counts[key] = next
        return next
    }
}

private final class Issue33MockHTTPClient: HTTPClient {
    private let handler: (URLRequest) async throws -> (Data, URLResponse)

    init(handler: @escaping (URLRequest) async throws -> (Data, URLResponse)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await handler(request)
    }
}

private actor Issue33MockMetricsSampler: SystemMetricsSampling {
    func sample(config: AppConfig, force: Bool, at sampledAt: Date) async -> SystemSnapshot {
        .empty
    }

    func handleSystemWake() async {}
}

@MainActor
private final class Issue33MockAppService: AppServiceControlling {
    var appServiceStatus: AppServiceStatus
    var statusAfterRegister: AppServiceStatus
    var registerError: Error?
    var registerCalls = 0
    var unregisterCalls = 0
    private let suspendUnregisterAndWait: Bool
    private var unregisterContinuation: CheckedContinuation<Void, Error>?

    var hasPendingUnregister: Bool { unregisterContinuation != nil }

    init(
        status: AppServiceStatus,
        statusAfterRegister: AppServiceStatus = .enabled,
        registerError: Error? = nil,
        suspendUnregisterAndWait: Bool = false
    ) {
        appServiceStatus = status
        self.statusAfterRegister = statusAfterRegister
        self.registerError = registerError
        self.suspendUnregisterAndWait = suspendUnregisterAndWait
    }

    func registerService() throws {
        registerCalls += 1
        if let registerError {
            throw registerError
        }
        appServiceStatus = statusAfterRegister
    }

    func unregisterService() throws {
        unregisterCalls += 1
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

private final class Issue33MockCodexClient: CodexAccountFetching {
    private let usage: CodexAccountUsage
    private let startHandler: () async throws -> Void
    private let limitsHandler: () async throws -> CodexRateLimits

    init(
        usage: CodexAccountUsage,
        startHandler: @escaping () async throws -> Void = {},
        limitsHandler: @escaping () async throws -> CodexRateLimits
    ) {
        self.usage = usage
        self.startHandler = startHandler
        self.limitsHandler = limitsHandler
    }

    func start() async throws { try await startHandler() }
    func fetchUsage() async throws -> CodexAccountUsage { usage }
    func fetchRateLimits() async throws -> CodexRateLimits { try await limitsHandler() }
    func stop() async {}
}

private func issue33YahooChartJSON(symbol: String, price: Double) -> String {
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

private func issue33HTTPResponse(for request: URLRequest, json: String, statusCode: Int = 200) throws -> (Data, URLResponse) {
    guard let url = request.url,
          let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil) else {
        throw URLError(.badURL)
    }
    return (Data(json.utf8), response)
}

private func makeIssue33TempDirectory(_ label: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("glancepane-issue33-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func issue33Eventually(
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

private func issue33Expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: String = #fileID,
    line: Int = #line
) throws {
    if !condition() {
        throw TestFailure(message: message, file: file, line: line)
    }
}

private func issue33ExpectEqual<T: Equatable>(
    _ lhs: T,
    _ rhs: T,
    file: String = #fileID,
    line: Int = #line
) throws {
    if lhs != rhs {
        throw TestFailure(message: "expected \(lhs) to equal \(rhs)", file: file, line: line)
    }
}

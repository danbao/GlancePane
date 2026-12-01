import AppKit
import Darwin
import Foundation
func loginItemAndWatchdogTestCases() -> [TestCase] {
    [
        TestCase("login item migrates legacy main app registration") {
            try await testLoginItemMigratesLegacyRegistration()
        },
        TestCase("login item refreshes watchdog after app upgrade") {
            try await testLoginItemRefreshesWatchdogAfterUpgrade()
        },
        TestCase("login item retries a transient watchdog refresh failure") {
            try await testLoginItemRetriesTransientWatchdogRefreshFailure()
        },
        TestCase("login item does not record a failed watchdog refresh") {
            try await testLoginItemDoesNotRecordFailedWatchdogRefresh()
        },
        TestCase("login item preserves current registration and user choice") {
            try await testLoginItemPreservesCurrentRegistrationAndUserChoice()
        },
        TestCase("login item disable wins over an in-flight upgrade refresh") {
            try await testLoginItemDisableWinsOverInFlightRefresh()
        },
        TestCase("login item re-enable wins over an in-flight upgrade refresh") {
            try await testLoginItemReenableWinsOverInFlightRefresh()
        },
        TestCase("login item clears stale pending marker and reconciles unregister errors") {
            try await testLoginItemUnregisterFailureClearsStalePendingMarkerAndReconcilesRace()
        },
        TestCase("login item disable handles partial unregister errors safely") {
            try await testLoginItemDisableUnregistersWatchdogDespiteLegacyError()
        },
        TestCase("login item preparation cancellation exits cleanly") {
            try await testLoginItemPreparationCancellationExitsCleanly()
        },
        TestCase("relaunch policy distinguishes quit from crash") {
            try testRelaunchPolicySuppression()
        },
        TestCase("watchdog relaunches crashes but not explicit quits") {
            try testWatchdogRelaunchDecision()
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
        },
        TestCase("issue 33 follow-up: slow upgrade quit preserves automatic launch across deadline and honors disable") {
            try await testSlowUpgradeQuitPreservesAutomaticLaunchAndHonorsDisable()
        },
        TestCase("issue 38: quit preserves fallback on early retry exhaustion and reports approval or errors") {
            try await testIssue38QuitPreservesFallbackOnEarlyRetryExhaustionAndReportsFailures()
        },
        TestCase("an active fallback login item is shown as enabled and can be turned off") {
            try await testCanDisableActiveFallbackLoginItem()
        },
        TestCase("pending watchdog approval stays visible in controls while fallback login is enabled") {
            try await testPendingWatchdogApprovalExposedWhileFallbackIsEnabled()
        }
    ]
}

@MainActor
private func testLoginItemMigratesLegacyRegistration() async throws {
    let directory = try makeTestDirectory("login-item-migration")
    let watchdog = MockAppService(status: .notRegistered)
    let legacy = MockAppService(status: .enabled)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: legacy,
        registrationVersionURL: directory.appendingPathComponent("watchdog-version"),
        currentBuildIdentifier: "0.4.0+11"
    )

    try await service.prepareForLaunch()

    try expectEqual(watchdog.registerCalls, 1)
    try expectEqual(legacy.unregisterCalls, 1)
    try expectEqual(service.status, .enabled)

    try service.setEnabled(false)
    try expectEqual(watchdog.unregisterCalls, 1)
    try expectEqual(service.status, .disabled)

    let awaitingApproval = MockAppService(
        status: .notRegistered,
        statusAfterRegister: .requiresApproval
    )
    let retainedLegacy = MockAppService(status: .enabled)
    let approvalService = LoginItemService(
        watchdogService: awaitingApproval,
        legacyMainAppService: retainedLegacy,
        registrationVersionURL: directory.appendingPathComponent("approval-version"),
        currentBuildIdentifier: "0.4.0+11"
    )
    try await approvalService.prepareForLaunch()
    try expectEqual(retainedLegacy.unregisterCalls, 0)
    try expectEqual(approvalService.status, .enabled)
    try expectEqual(approvalService.requiresWatchdogApproval, true)
    try expectEqual(
        try String(contentsOf: directory.appendingPathComponent("approval-version"), encoding: .utf8),
        "0.4.0+11"
    )
}

@MainActor
private func testLoginItemRefreshesWatchdogAfterUpgrade() async throws {
    let directory = try makeTestDirectory("watchdog-upgrade")
    let registrationVersionURL = directory.appendingPathComponent("watchdog-registration-version")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: registrationVersionURL)

    let watchdog = MockAppService(status: .enabled)
    let legacy = MockAppService(status: .notRegistered)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: legacy,
        registrationVersionURL: registrationVersionURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    try await service.prepareForLaunch()

    try expectEqual(watchdog.unregisterAndWaitCalls, 1)
    try expectEqual(watchdog.registerCalls, 1)
    try expectEqual(watchdog.appServiceStatus, .enabled)
    try expectEqual(
        try String(contentsOf: registrationVersionURL, encoding: .utf8),
        "0.4.0+11"
    )
    try expectEqual(posixPermissions(at: registrationVersionURL), 0o600)
}

@MainActor
private func testLoginItemRetriesTransientWatchdogRefreshFailure() async throws {
    let directory = try makeTestDirectory("watchdog-upgrade-transient-failure")
    let registrationVersionURL = directory.appendingPathComponent("watchdog-registration-version")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: registrationVersionURL)

    let watchdog = MockAppService(
        status: .enabled,
        statusAfterRegister: .enabled,
        statusAfterRegisterQueue: [.notFound, .enabled]
    )
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: registrationVersionURL,
        currentBuildIdentifier: "0.4.0+11",
        registrationRetryDelaysNanoseconds: [0],
        retrySleep: { _ in }
    )

    try await service.prepareForLaunch()

    try expectEqual(watchdog.registerCalls, 2)
    try expectEqual(service.status, .enabled)
    try expectEqual(
        try String(contentsOf: registrationVersionURL, encoding: .utf8),
        "0.4.0+11"
    )
}

@MainActor
private func testLoginItemDoesNotRecordFailedWatchdogRefresh() async throws {
    let directory = try makeTestDirectory("watchdog-upgrade-failure")
    let registrationVersionURL = directory.appendingPathComponent("watchdog-registration-version")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: registrationVersionURL)

    let watchdog = MockAppService(status: .enabled, statusAfterRegister: .notFound)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: registrationVersionURL,
        currentBuildIdentifier: "0.4.0+11",
        registrationRetryDelaysNanoseconds: [0, 0],
        retrySleep: { _ in }
    )

    var refreshFailed = false
    do {
        try await service.prepareForLaunch()
    } catch {
        refreshFailed = true
    }

    try expect(refreshFailed, "an unavailable watchdog registration should fail preparation")
    try expectEqual(
        try String(contentsOf: registrationVersionURL, encoding: .utf8),
        "0.3.1+10"
    )
    let pendingURL = directory.appendingPathComponent(LoginItemService.refreshPendingFileName)
    try expectEqual(
        try String(contentsOf: pendingURL, encoding: .utf8),
        "0.4.0+11"
    )
    try expectEqual(watchdog.registerCalls, 3)
}

@MainActor
private func testLoginItemPreservesCurrentRegistrationAndUserChoice() async throws {
    let directory = try makeTestDirectory("watchdog-registration-choice")
    let currentVersionURL = directory.appendingPathComponent("current-version")
    try SecureFileStore.write(Data("0.4.0+11".utf8), to: currentVersionURL)

    let currentWatchdog = MockAppService(status: .enabled)
    let currentService = LoginItemService(
        watchdogService: currentWatchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: currentVersionURL,
        currentBuildIdentifier: "0.4.0+11"
    )
    try await currentService.prepareForLaunch()
    try expectEqual(currentWatchdog.unregisterCalls, 0)
    try expectEqual(currentWatchdog.registerCalls, 0)

    let disabledVersionURL = directory.appendingPathComponent("disabled-version")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: disabledVersionURL)
    let disabledWatchdog = MockAppService(status: .notRegistered)
    let disabledService = LoginItemService(
        watchdogService: disabledWatchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: disabledVersionURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    try await disabledService.prepareForLaunch()
    try expectEqual(disabledWatchdog.registerCalls, 0)
    try expectEqual(disabledService.status, .disabled)

    try disabledService.setEnabled(false)
    try expect(
        !FileManager.default.fileExists(atPath: disabledVersionURL.path),
        "disabling the watchdog should remove its registration version"
    )

    try disabledService.setEnabled(true)
    try expectEqual(disabledWatchdog.registerCalls, 1)
    try expectEqual(disabledService.status, .enabled)
    try expectEqual(
        try String(contentsOf: disabledVersionURL, encoding: .utf8),
        "0.4.0+11"
    )

    let revokedVersionURL = directory.appendingPathComponent("revoked-version")
    let revokedPendingURL = directory.appendingPathComponent("revoked-pending")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: revokedVersionURL)
    try SecureFileStore.write(Data("0.4.0+11".utf8), to: revokedPendingURL)
    let revokedWatchdog = MockAppService(status: .requiresApproval)
    let revokedService = LoginItemService(
        watchdogService: revokedWatchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: revokedVersionURL,
        refreshPendingURL: revokedPendingURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    try await revokedService.prepareForLaunch()
    try expectEqual(revokedWatchdog.unregisterAndWaitCalls, 0)
    try expectEqual(revokedWatchdog.registerCalls, 0)
    try expectEqual(revokedService.status, .requiresApproval)
    try expectEqual(
        try String(contentsOf: revokedVersionURL, encoding: .utf8),
        "0.3.1+10"
    )
    try expectEqual(
        try String(contentsOf: revokedPendingURL, encoding: .utf8),
        "0.4.0+11"
    )
}

@MainActor
private func testLoginItemDisableWinsOverInFlightRefresh() async throws {
    let directory = try makeTestDirectory("watchdog-refresh-disable-race")
    let registrationVersionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: registrationVersionURL)

    let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let legacy = MockAppService(status: .enabled)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: legacy,
        registrationVersionURL: registrationVersionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    let preparation = Task { @MainActor in
        try await service.prepareForLaunch()
    }
    for _ in 0..<100 where !watchdog.hasPendingUnregister {
        await Task.yield()
    }
    try expect(watchdog.hasPendingUnregister, "the upgrade refresh should be waiting for unregister")

    try service.setEnabled(false)
    watchdog.completePendingUnregister()
    try await preparation.value

    try expectEqual(watchdog.registerCalls, 0)
    try expectEqual(legacy.unregisterCalls, 1)
    try expectEqual(service.status, .disabled)
    try expect(
        !FileManager.default.fileExists(atPath: registrationVersionURL.path),
        "an explicit disable should clear the stored registration version"
    )
    try expect(
        !FileManager.default.fileExists(atPath: pendingURL.path),
        "an explicit disable should clear the pending refresh"
    )
}

@MainActor
private func testLoginItemReenableWinsOverInFlightRefresh() async throws {
    let directory = try makeTestDirectory("watchdog-refresh-reenable-race")
    let registrationVersionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: registrationVersionURL)

    let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let legacy = MockAppService(status: .enabled)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: legacy,
        registrationVersionURL: registrationVersionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.0+11",
        registrationRetryDelaysNanoseconds: [0],
        retrySleep: { _ in }
    )

    let preparation = Task { @MainActor in
        try await service.prepareForLaunch()
    }
    for _ in 0..<100 where !watchdog.hasPendingUnregister {
        await Task.yield()
    }
    try expect(watchdog.hasPendingUnregister, "the upgrade refresh should be waiting for unregister")

    try service.setEnabled(false)
    try service.setEnabled(true)
    watchdog.completePendingUnregister()
    try await preparation.value

    try expectEqual(watchdog.registerCalls, 2)
    try expectEqual(legacy.unregisterCalls, 1)
    try expectEqual(service.status, .enabled)
    try expectEqual(
        try String(contentsOf: registrationVersionURL, encoding: .utf8),
        "0.4.0+11"
    )
    try expect(
        !FileManager.default.fileExists(atPath: pendingURL.path),
        "the reconciled registration should clear the pending refresh"
    )
}

@MainActor
private func testLoginItemUnregisterFailureClearsStalePendingMarkerAndReconcilesRace() async throws {
    let directory = try makeTestDirectory("watchdog-unregister-error")
    let registrationVersionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: registrationVersionURL)

    let unregisterError = NSError(domain: "GlancePaneTest", code: 42)
    let watchdog = MockAppService(status: .enabled, unregisterAndWaitError: unregisterError)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: registrationVersionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    var threw = false
    do {
        try await service.prepareForLaunch()
    } catch {
        threw = true
    }

    try expect(threw, "a failed unregister should throw")
    try expectEqual(service.status, .enabled)
    try expect(
        !FileManager.default.fileExists(atPath: pendingURL.path),
        "failing unregister while watchdog stays registered must clear stale pending marker"
    )

    let raceVersionURL = directory.appendingPathComponent("race-version")
    let racePendingURL = directory.appendingPathComponent("race-pending")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: raceVersionURL)
    let racingWatchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let racingService = LoginItemService(
        watchdogService: racingWatchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: raceVersionURL,
        refreshPendingURL: racePendingURL,
        currentBuildIdentifier: "0.4.0+11",
        registrationRetryDelaysNanoseconds: [0],
        retrySleep: { _ in }
    )

    let preparation = Task { @MainActor in
        try await racingService.prepareForLaunch()
    }
    for _ in 0..<100 where !racingWatchdog.hasPendingUnregister {
        await Task.yield()
    }
    try expect(racingWatchdog.hasPendingUnregister, "refresh should suspend on unregister")

    try racingService.setEnabled(false)
    try racingService.setEnabled(true)
    racingWatchdog.completePendingUnregister(throwing: unregisterError)
    try await preparation.value

    try expectEqual(racingService.status, .enabled)
    try expectEqual(
        try String(contentsOf: raceVersionURL, encoding: .utf8),
        "0.4.0+11"
    )
    try expect(
        !FileManager.default.fileExists(atPath: racePendingURL.path),
        "reconciling after an unregister error should clear the pending marker"
    )
}

@MainActor
private func testLoginItemDisableUnregistersWatchdogDespiteLegacyError() throws {
    let directory = try makeTestDirectory("watchdog-disable-partial-error")
    let versionURL = directory.appendingPathComponent("watchdog-version")
    let pendingURL = directory.appendingPathComponent("watchdog-pending")
    try SecureFileStore.write(Data("0.4.0+11".utf8), to: versionURL)
    try SecureFileStore.write(Data("0.4.0+11".utf8), to: pendingURL)

    let legacyError = NSError(domain: "GlancePaneTest", code: 51)
    let watchdog = MockAppService(status: .enabled)
    let failingLegacy = MockAppService(status: .enabled, unregisterError: legacyError)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: failingLegacy,
        registrationVersionURL: versionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    var threwLegacyError = false
    do {
        try service.setEnabled(false)
    } catch {
        threwLegacyError = true
    }

    try expect(threwLegacyError, "legacy unregister error should still propagate")
    try expectEqual(watchdog.unregisterCalls, 1)
    try expectEqual(service.status, .enabled)
    try expect(!FileManager.default.fileExists(atPath: versionURL.path), "version marker should be removed once watchdog unregisters")
    try expect(!FileManager.default.fileExists(atPath: pendingURL.path), "pending marker should be removed on disable")

    let keepVersionURL = directory.appendingPathComponent("keep-version")
    let clearPendingURL = directory.appendingPathComponent("clear-pending")
    try SecureFileStore.write(Data("0.4.0+11".utf8), to: keepVersionURL)
    try SecureFileStore.write(Data("0.4.0+11".utf8), to: clearPendingURL)

    let watchdogError = NSError(domain: "GlancePaneTest", code: 52)
    let stuckWatchdog = MockAppService(status: .enabled, unregisterError: watchdogError)
    let legacy = MockAppService(status: .enabled)
    let stuckService = LoginItemService(
        watchdogService: stuckWatchdog,
        legacyMainAppService: legacy,
        registrationVersionURL: keepVersionURL,
        refreshPendingURL: clearPendingURL,
        currentBuildIdentifier: "0.4.0+11"
    )

    var threwWatchdogError = false
    do {
        try stuckService.setEnabled(false)
    } catch {
        threwWatchdogError = true
    }

    try expect(threwWatchdogError, "watchdog unregister error should propagate")
    try expectEqual(legacy.unregisterCalls, 1)
    try expectEqual(stuckService.status, .enabled)
    try expectEqual(
        try String(contentsOf: keepVersionURL, encoding: .utf8),
        "0.4.0+11"
    )
    try expect(
        !FileManager.default.fileExists(atPath: clearPendingURL.path),
        "pending marker should still be cleared even if watchdog unregister fails"
    )
}

@MainActor
private func testLoginItemPreparationCancellationExitsCleanly() async throws {
    let directory = try makeTestDirectory("watchdog-cancel-retry")
    let versionURL = directory.appendingPathComponent("watchdog-version")
    let pendingURL = directory.appendingPathComponent("watchdog-pending")
    try SecureFileStore.write(Data("0.3.1+10".utf8), to: versionURL)

    let watchdog = MockAppService(status: .enabled, statusAfterRegister: .notFound)
    var enteredRetrySleep = false
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
        registrationVersionURL: versionURL,
        refreshPendingURL: pendingURL,
        currentBuildIdentifier: "0.4.0+11",
        registrationRetryDelaysNanoseconds: [60_000_000_000],
        retrySleep: { nanoseconds in
            enteredRetrySleep = true
            try await Task.sleep(nanoseconds: nanoseconds)
        }
    )

    let preparation = Task { @MainActor in
        try await service.prepareForLaunch()
    }
    for _ in 0..<100 where !enteredRetrySleep {
        await Task.yield()
    }
    try expect(enteredRetrySleep, "upgrade refresh should enter retry sleep")

    preparation.cancel()
    try await preparation.value

    try expectEqual(watchdog.registerCalls, 1)
    try expectEqual(
        try String(contentsOf: versionURL, encoding: .utf8),
        "0.3.1+10"
    )
    try expectEqual(
        try String(contentsOf: pendingURL, encoding: .utf8),
        "0.4.0+11"
    )
}

private func testRelaunchPolicySuppression() throws {
    let directory = try makeTestDirectory("relaunch-policy")
    let policy = RelaunchPolicy(
        configDirectoryURL: directory,
        sessionIdentifier: 41
    )

    try expect(!policy.isSuppressed, "a fresh installation should permit relaunch")
    try policy.suppress()
    try expect(policy.isSuppressed, "an explicit quit should suppress watchdog relaunch")
    try expectEqual(posixPermissions(at: policy.markerURL), 0o600)
    try expectEqual(posixPermissions(at: directory), 0o700)
    let watchdogPolicy = RelaunchPolicy(
        configDirectoryURL: directory,
        sessionIdentifier: 41
    )
    try expect(
        watchdogPolicy.isSuppressed,
        "the watchdog should recognize an explicit quit written by another process"
    )
    let nextLoginPolicy = RelaunchPolicy(
        configDirectoryURL: directory,
        sessionIdentifier: 42
    )
    try expect(!nextLoginPolicy.isSuppressed, "quit suppression must not survive a new login")
    policy.resume()
    try expect(!policy.isSuppressed, "a manual launch should resume watchdog protection")

    try SecureFileStore.write(Data("not-a-marker".utf8), to: policy.markerURL)
    try expect(!policy.isSuppressed, "a corrupt marker should permit crash recovery")
    policy.resume()

    let crossProcessDirectory = try makeTestDirectory("relaunch-policy-cross-process")
    let livePolicy = RelaunchPolicy(configDirectoryURL: crossProcessDirectory)
    try livePolicy.suppress()

    let watchdogProcess = Process()
    watchdogProcess.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    watchdogProcess.arguments = [relaunchPolicyChildMode, crossProcessDirectory.path]
    watchdogProcess.standardOutput = FileHandle.nullDevice
    watchdogProcess.standardError = FileHandle.nullDevice
    try watchdogProcess.run()
    watchdogProcess.waitUntilExit()
    try expect(
        watchdogProcess.terminationStatus == 0,
        "a separate watchdog process should recognize the app's audit session"
    )
}

private func testWatchdogRelaunchDecision() throws {
    let directory = try makeTestDirectory("watchdog-relaunch")
    let policy = RelaunchPolicy(configDirectoryURL: directory, sessionIdentifier: 41)
    try policy.suppress()

    var openCalls = 0
    let appURL = directory.appendingPathComponent("GlancePane.app", isDirectory: true)
    let watchdog = WatchdogRelaunchController(
        relaunchPolicy: policy,
        isAppRunning: { false },
        applicationURL: { appURL },
        openApplication: { _ in openCalls += 1 }
    )

    watchdog.ensureAppIsRunning()
    try expectEqual(openCalls, 0)

    policy.resume()
    watchdog.ensureAppIsRunning()
    try expectEqual(openCalls, 1)

    let runningWatchdog = WatchdogRelaunchController(
        relaunchPolicy: policy,
        isAppRunning: { true },
        applicationURL: { appURL },
        openApplication: { _ in openCalls += 1 }
    )
    runningWatchdog.ensureAppIsRunning()
    try expectEqual(openCalls, 1)
}

@MainActor
private func testLoginItemCoordinatorDefersTerminationUntilUpgradeCompletes() async throws {
    let directory = try makeTestDirectory("coordinator-defer-quit")
    let versionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

    let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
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

    try await eventually { watchdog.hasPendingUnregister }

    var replies: [Bool] = []
    let immediate = coordinator.shouldTerminateImmediately { replies.append($0) }
    try expect(!immediate, "termination should defer while watchdog upgrade refresh is in flight")
    try expect(replies.isEmpty, "termination reply should wait for upgrade refresh to complete")

    watchdog.completePendingUnregister()
    try await eventually { !coordinator.isPreparing && replies.count == 1 }

    try expect(recordedError == nil, "upgrade refresh should succeed without error")
    try expectEqual(replies, [true])
    try expectEqual(watchdog.registerCalls, 1)
    try expectEqual(service.status, .enabled)
    try expectEqual(observedStatuses, [.enabled])
    try expectEqual(try String(contentsOf: versionURL, encoding: .utf8), "0.4.4+12")
    try expect(
        !FileManager.default.fileExists(atPath: pendingURL.path),
        "completed upgrade refresh should clear pending marker before exit"
    )

    let immediateAfterFinish = coordinator.shouldTerminateImmediately { replies.append($0) }
    try expect(immediateAfterFinish, "termination should proceed immediately once preparation has finished")
    try expectEqual(replies, [true])
}

@MainActor
private func testLoginItemCoordinatorTimesOutBoundedOnHungTermination() async throws {
    let directory = try makeTestDirectory("coordinator-timeout-quit")
    let versionURL = directory.appendingPathComponent("watchdog-registration-version")
    let pendingURL = directory.appendingPathComponent("watchdog-registration-refresh-pending")
    try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

    let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: MockAppService(status: .notRegistered),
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
    try await eventually { watchdog.hasPendingUnregister }

    var replies: [Bool] = []
    let firstImmediate = coordinator.shouldTerminateImmediately { replies.append($0) }
    let secondImmediate = coordinator.shouldTerminateImmediately { replies.append($0) }
    try expect(!firstImmediate, "first quit request should defer")
    try expect(!secondImmediate, "duplicate quit request should also defer")
    try await eventually { timeoutContinuation != nil }

    timeoutContinuation?.resume(returning: ())
    timeoutContinuation = nil
    try await eventually { replies.count == 1 }

    try expectEqual(replies, [true])
    try expectEqual(
        try String(contentsOf: pendingURL, encoding: .utf8),
        "0.4.4+12"
    )

    watchdog.completePendingUnregister()
    try await eventually { !coordinator.isPreparing }
    try expectEqual(replies, [true])
}

private func testWatchdogMonitorRecoversImmediatelyOnProcessExitAndRespectsSuppressionAndCooldown() throws {
    let directory = try makeTestDirectory("watchdog-monitor-exit")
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

    try expectEqual(WatchdogMonitor.pollInterval, 5)

    monitor.check()
    try expectEqual(monitor.watchedProcessID, 101)
    try expectEqual(openCalls, 0)

    // Simulate kqueue NOTE_EXIT arriving before LaunchServices removes the exited PID.
    exitHandlers[101]?()
    try expectEqual(openCalls, 1)
    try expectEqual(monitor.watchedProcessID, 102)

    // Crash within the 5-second cooldown should wait for the next check instead of tight-looping.
    uptime = 101
    runningPIDs = []
    exitHandlers[102]?()
    try expectEqual(openCalls, 1)

    // Once cooldown elapses, the 5-second periodic check recovers cleanly.
    uptime = 105
    monitor.check()
    try expectEqual(openCalls, 2)
    try expectEqual(monitor.watchedProcessID, 103)

    // Explicit quit writes suppress-relaunch before exit; NOTE_EXIT must not relaunch.
    try policy.suppress()
    uptime = 120
    runningPIDs = []
    exitHandlers[103]?()
    try expectEqual(openCalls, 2)
    monitor.stop()
}

@MainActor
private func testWatchdogMonitorRealProcessExitNotification() async throws {
    let directory = try makeTestDirectory("watchdog-real-kqueue")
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
    try expectEqual(monitor.watchedProcessID, pid)

    try await eventually(timeoutSeconds: 3.0) { relaunched }
    try expect(relaunched, "kqueue DispatchSourceProcess should trigger immediate relaunch on child exit")
}

@MainActor
private func testSlowUpgradeQuitPreservesAutomaticLaunchAndHonorsDisable() async throws {
    // Subcase A: Delayed unregistration completes AFTER the 5-second termination deadline.
    do {
        let dir = try makeTestDirectory("followup-quit-after-deadline")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = MockAppService(status: .notRegistered)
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
        try await eventually { watchdog.hasPendingUnregister }

        // Quitting suppresses relaunch for the current login session while deferring termination.
        let currentSessionPolicy = RelaunchPolicy(configDirectoryURL: dir, sessionIdentifier: 77)
        try currentSessionPolicy.suppress()

        var replies: [Bool] = []
        let immediate = coordinator.shouldTerminateImmediately { replies.append($0) }
        try expect(!immediate, "quit should defer while upgrade refresh is pending")
        try await eventually { timeoutContinuation != nil }

        // Expire the 5-second termination deadline before unregistration returns.
        timeoutContinuation?.resume(returning: ())
        timeoutContinuation = nil
        try await eventually { replies.count == 1 }
        try expectEqual(replies, [true])
        try expect(currentSessionPolicy.isSuppressed, "current login session must remain suppressed after quit")

        // Delayed unregistration completes after the deadline.
        watchdog.completePendingUnregister()
        try await eventually { !coordinator.isPreparing }

        try expectEqual(watchdog.appServiceStatus, .notRegistered)
        try expectEqual(watchdog.registerCalls, 0)
        try expectEqual(legacy.appServiceStatus, .enabled)
        try expectEqual(legacy.registerCalls, 1)
        try expectEqual(try String(contentsOf: pendingURL, encoding: .utf8), "0.4.6+15")

        // Next login session is not suppressed; automatic launch via legacyMainAppService restores watchdog.
        let nextSessionPolicy = RelaunchPolicy(configDirectoryURL: dir, sessionIdentifier: 78)
        try expect(!nextSessionPolicy.isSuppressed, "next login session must not be suppressed")
        try await service.prepareForLaunch()

        try expectEqual(watchdog.appServiceStatus, .enabled)
        try expectEqual(watchdog.registerCalls, 1)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(legacy.unregisterCalls, 1)
        try expectEqual(try String(contentsOf: versionURL, encoding: .utf8), "0.4.6+15")
        try expect(!FileManager.default.fileExists(atPath: pendingURL.path), "pending marker must clear once watchdog is restored")
    }

    // Subcase B: Unregistration completes BEFORE the termination deadline (normal fast path).
    do {
        let dir = try makeTestDirectory("followup-quit-before-deadline")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = MockAppService(status: .notRegistered)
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
        try await eventually { watchdog.hasPendingUnregister }

        var replies: [Bool] = []
        let immediate = coordinator.shouldTerminateImmediately { replies.append($0) }
        try expect(!immediate, "quit should wait for in-flight upgrade refresh")

        watchdog.completePendingUnregister()
        try await eventually { !coordinator.isPreparing && replies.count == 1 }

        try expectEqual(replies, [true])
        try expectEqual(watchdog.appServiceStatus, .enabled)
        try expectEqual(watchdog.registerCalls, 1)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(legacy.registerCalls, 0)
        try expect(!FileManager.default.fileExists(atPath: pendingURL.path), "fast completion must clear pending marker")
    }

    // Subcase C: Explicit user disable during slow upgrade must NOT install a fallback login item.
    do {
        let dir = try makeTestDirectory("followup-quit-explicit-disable")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = MockAppService(status: .notRegistered)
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
        try await eventually { watchdog.hasPendingUnregister }

        try service.setEnabled(false)

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }
        try await eventually { timeoutContinuation != nil }

        timeoutContinuation?.resume(returning: ())
        timeoutContinuation = nil
        try await eventually { replies.count == 1 }

        watchdog.completePendingUnregister()
        try await eventually { !coordinator.isPreparing }

        try expectEqual(replies, [true])
        try expectEqual(watchdog.appServiceStatus, .notRegistered)
        try expectEqual(watchdog.registerCalls, 0)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(legacy.registerCalls, 0)
        try expect(!FileManager.default.fileExists(atPath: pendingURL.path), "explicit disable must keep pending marker cleared")
        try expect(!FileManager.default.fileExists(atPath: versionURL.path), "explicit disable must keep version marker cleared")
    }

    // Subcase D: Explicit disable then re-enable while old unregistration is still hung preserves fallback on timeout.
    do {
        let dir = try makeTestDirectory("followup-quit-reenable-timeout")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(status: .enabled, suspendUnregisterAndWait: true)
        let legacy = MockAppService(status: .notRegistered)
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
        try await eventually { watchdog.hasPendingUnregister }

        try service.setEnabled(false)
        try service.setEnabled(true)

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }
        try await eventually { timeoutContinuation != nil }

        timeoutContinuation?.resume(returning: ())
        timeoutContinuation = nil
        try await eventually { replies.count == 1 }

        // Old unregistration completes late and clears the newly registered watchdog.
        watchdog.completePendingUnregister()
        try await eventually { !coordinator.isPreparing }

        try expectEqual(watchdog.appServiceStatus, .notRegistered)
        try expectEqual(legacy.appServiceStatus, .enabled)

        // Next launch automatically restores the watchdog and removes the temporary legacy fallback.
        try await service.prepareForLaunch()
        try expectEqual(watchdog.appServiceStatus, .enabled)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
    }
}

@MainActor
private func testIssue38QuitPreservesFallbackOnEarlyRetryExhaustionAndReportsFailures() async throws {
    // Subcase 1: Watchdog registration retries exhaust BEFORE the 5-second termination deadline;
    // fallback must become enabled before the exit reply, cleanup must not register it again,
    // current-session Quit stays suppressed, and later watchdog recovery reconciles the fallback.
    do {
        let dir = try makeTestDirectory("issue38-early-retry-exhaustion")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(
            status: .enabled,
            statusAfterRegister: .notFound
        )
        let legacy = MockAppService(status: .notRegistered)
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
        try await eventually { retryContinuation != nil }
        try expectEqual(watchdog.registerCalls, 1)
        try expectEqual(legacy.registerCalls, 0)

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
        try expect(!immediate, "quit should defer during watchdog registration retry backoff")
        try await eventually { timeoutArmed }

        // Exhaust retries BEFORE the 5-second deadline fires.
        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await eventually { !coordinator.isPreparing && replies.count == 1 }

        // Timeout was canceled without ever firing; fallback became enabled BEFORE the exit reply.
        timeoutContinuation?.resume(throwing: CancellationError())
        timeoutContinuation = nil
        try expectEqual(replies, [true])
        try expectEqual(watchdog.registerCalls, 2)
        try expectEqual(watchdog.appServiceStatus, .notFound)
        try expectEqual(legacyStatusAtReply, .enabled)
        try expectEqual(legacyRegisterCallsAtReply, 1)
        try expectEqual(coordinator.lastTerminationPreservationOutcome, .preserved)
        try expect(coordinator.lastTerminationPreservationOutcome.isEligibleForAutomaticLaunch, "enabled fallback should be eligible for automatic launch")
        try expect(currentSessionPolicy.isSuppressed, "explicit quit must remain suppressed for current session")
        try expectEqual(try String(contentsOf: pendingURL, encoding: .utf8), "0.4.7+16")

        // Subsequent teardown cleanup must not attempt another fallback registration.
        coordinator.cancelAll()
        try expectEqual(legacy.registerCalls, 1)

        // Later launch where watchdog succeeds reconciles and unregisters the temporary fallback.
        watchdog.statusAfterRegister = .enabled
        try await service.prepareForLaunch()
        try expectEqual(watchdog.appServiceStatus, .enabled)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(legacy.unregisterCalls, 1)
        try expectEqual(try String(contentsOf: versionURL, encoding: .utf8), "0.4.7+16")
        try expect(!FileManager.default.fileExists(atPath: pendingURL.path), "pending marker must clear after watchdog recovery")
        try expectEqual(recordedErrors.count, 1)
    }

    // Subcase 2: OS places fallback login item into .requiresApproval; it is NOT eligible for
    // automatic launch, the failure to preserve automatic launch is reported, and consent is not bypassed.
    do {
        let dir = try makeTestDirectory("issue38-fallback-requires-approval")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(status: .enabled, statusAfterRegister: .notFound)
        let legacy = MockAppService(status: .notRegistered, statusAfterRegister: .requiresApproval)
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
        try await eventually { retryContinuation != nil }

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }

        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await eventually { !coordinator.isPreparing && replies.count == 1 }

        try expectEqual(replies, [true])
        try expectEqual(legacy.registerCalls, 1)
        try expectEqual(legacy.appServiceStatus, .requiresApproval)
        try expectEqual(coordinator.lastTerminationPreservationOutcome, .requiresApproval)
        try expect(!coordinator.lastTerminationPreservationOutcome.isEligibleForAutomaticLaunch, "requiresApproval must not be treated as eligible for automatic launch")
        try expect(
            recordedErrors.contains { ($0 as? LoginItemServiceError) == .fallbackRequiresApproval },
            "requiresApproval fallback outcome must be reported via onError"
        )

        coordinator.cancelAll()
        try expectEqual(legacy.registerCalls, 1)

        // Later successful watchdog registration cleans up the leftover requiresApproval fallback.
        watchdog.statusAfterRegister = .enabled
        try await service.prepareForLaunch()
        try expectEqual(watchdog.appServiceStatus, .enabled)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(legacy.unregisterCalls, 1)
    }

    // Subcase 3: OS throws an error when registering fallback; Quit still completes, failure is
    // reported via onError, and cleanup does not retry registration.
    do {
        let dir = try makeTestDirectory("issue38-fallback-register-error")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let osError = NSError(
            domain: "GlancePaneTest",
            code: 91,
            userInfo: [NSLocalizedDescriptionKey: "BTM rejected registration"]
        )
        let watchdog = MockAppService(status: .enabled, statusAfterRegister: .notFound)
        let legacy = MockAppService(status: .notRegistered, registerError: osError)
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
        try await eventually { retryContinuation != nil }

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }

        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await eventually { !coordinator.isPreparing && replies.count == 1 }

        try expectEqual(replies, [true])
        try expectEqual(legacy.registerCalls, 1)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(coordinator.lastTerminationPreservationOutcome, .failed("BTM rejected registration"))
        try expect(!coordinator.lastTerminationPreservationOutcome.isEligibleForAutomaticLaunch, "failed fallback must not be eligible for automatic launch")
        try expect(
            recordedErrors.contains { ($0 as? LoginItemServiceError) == .fallbackRegistrationFailed("BTM rejected registration") },
            "fallback registration error must be reported via onError"
        )

        coordinator.cancelAll()
        try expectEqual(legacy.registerCalls, 1)
    }

    // Subcase 4: Explicit user disable during retry backoff keeps fallback disabled.
    do {
        let dir = try makeTestDirectory("issue38-explicit-disable-during-retry")
        let versionURL = dir.appendingPathComponent("watchdog-registration-version")
        let pendingURL = dir.appendingPathComponent("watchdog-registration-refresh-pending")
        try SecureFileStore.write(Data("0.4.2+10".utf8), to: versionURL)

        let watchdog = MockAppService(status: .enabled, statusAfterRegister: .notFound)
        let legacy = MockAppService(status: .notRegistered)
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
        try await eventually { retryContinuation != nil }

        try service.setEnabled(false)

        var replies: [Bool] = []
        _ = coordinator.shouldTerminateImmediately { replies.append($0) }

        retryContinuation?.resume(returning: ())
        retryContinuation = nil
        try await eventually { !coordinator.isPreparing && replies.count == 1 }

        try expectEqual(replies, [true])
        try expectEqual(legacy.registerCalls, 0)
        try expectEqual(legacy.appServiceStatus, .notRegistered)
        try expectEqual(watchdog.registerCalls, 1)
        try expectEqual(watchdog.unregisterCalls, 0)
        try expectEqual(watchdog.appServiceStatus, .notFound)
        try expectEqual(coordinator.lastTerminationPreservationOutcome, .notNeeded)
    }
}

@MainActor
private func testCanDisableActiveFallbackLoginItem() throws {
    let directory = try makeTestDirectory("disable-active-fallback")
    let scenarios: [(watchdogStatus: AppServiceStatus, expectedWatchdogUnregisters: Int, expectedFinalStatus: LoginItemStatus, expectedWatchdogStatusAfterDisable: AppServiceStatus, expectedApprovalPending: Bool)] = [
        (.notRegistered, 0, .disabled, .notRegistered, false),
        (.notFound, 0, .unavailable, .notFound, false),
        (.requiresApproval, 1, .disabled, .notRegistered, true)
    ]

    for scenario in scenarios {
        let watchdog = MockAppService(status: scenario.watchdogStatus)
        let fallback = MockAppService(status: .enabled)
        let service = LoginItemService(
            watchdogService: watchdog,
            legacyMainAppService: fallback,
            configDirectoryURL: directory
        )

        let reportedStatus = service.status
        try expectEqual(reportedStatus, .enabled)
        try expectEqual(service.requiresWatchdogApproval, scenario.expectedApprovalPending)

        // The menu toggles the setting based on the reported status.
        try service.setEnabled(!reportedStatus.isEnabled)
        try expectEqual(watchdog.unregisterCalls, scenario.expectedWatchdogUnregisters)
        try expectEqual(watchdog.appServiceStatus, scenario.expectedWatchdogStatusAfterDisable)
        try expectEqual(fallback.unregisterCalls, 1)
        try expectEqual(fallback.appServiceStatus, .notRegistered)
        try expectEqual(service.status, scenario.expectedFinalStatus)
        try expectEqual(service.requiresWatchdogApproval, false)
    }
}

@MainActor
private func testPendingWatchdogApprovalExposedWhileFallbackIsEnabled() throws {
    let directory = try makeTestDirectory("pending-watchdog-approval-fallback")
    let watchdog = MockAppService(status: .requiresApproval)
    let fallback = MockAppService(status: .enabled)
    let service = LoginItemService(
        watchdogService: watchdog,
        legacyMainAppService: fallback,
        configDirectoryURL: directory
    )

    try expectEqual(service.status, .enabled)
    try expectEqual(service.requiresWatchdogApproval, true)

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
    try expectEqual(viewModel.loginStatus, .enabled)
    try expectEqual(viewModel.requiresWatchdogApproval, true)
    try expectEqual(viewModel.showsLoginApprovalAction, true)
    try expectEqual(viewModel.loginStatusSummary, "On (Watchdog Approval Required)")
    try expect(viewModel.loginApprovalNotice != nil, "settings should explain why watchdog approval is still needed")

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
    try expectEqual(pendingLoginItem.state, .on)
    try expectEqual(pendingLoginItem.isEnabled, true)
    guard let pendingNoticeItem = pendingMenu.items.first(where: { $0.title == "Crash Relaunch Needs Approval" }) else {
        throw TestFailure(message: "menu should surface pending watchdog approval notice while fallback is enabled", file: #fileID, line: #line)
    }
    try expectEqual(pendingNoticeItem.isEnabled, false)
    guard let openSettingsItem = pendingMenu.items.first(where: { $0.title == "Open Login Items Settings" }) else {
        throw TestFailure(message: "menu should still expose Open Login Items Settings while watchdog awaits approval", file: #fileID, line: #line)
    }
    try expectEqual(openSettingsItem.isEnabled, true)

    let healthyMenu = NSMenu()
    controller.rebuildMenu(healthyMenu, state: makeState(.enabled, false))
    try expect(healthyMenu.items.first(where: { $0.title == "Crash Relaunch Needs Approval" }) == nil, "healthy enabled menu should not show approval notice")
    try expect(healthyMenu.items.first(where: { $0.title == "Open Login Items Settings" }) == nil, "healthy enabled menu should not show Open Login Items Settings")

    let approvalOnlyMenu = NSMenu()
    controller.rebuildMenu(approvalOnlyMenu, state: makeState(.requiresApproval, true))
    guard let approvalOnlyLoginItem = approvalOnlyMenu.items.first(where: { $0.title == "Launch at Login" }) else {
        throw TestFailure(message: "approval-only menu should contain Launch at Login item", file: #fileID, line: #line)
    }
    try expectEqual(approvalOnlyLoginItem.state, .mixed)
    try expect(approvalOnlyMenu.items.first(where: { $0.title == "Crash Relaunch Needs Approval" }) == nil, "approval-only state should not duplicate fallback approval notice")
    try expect(approvalOnlyMenu.items.first(where: { $0.title == "Open Login Items Settings" }) != nil, "approval-only state should expose Open Login Items Settings")

    // Disabling Launch at Login clears both fallback and pending watchdog approval state in Settings.
    viewModel.setLaunchAtLogin(false)
    viewModel.updateLoginStatus(service.status, requiresWatchdogApproval: service.requiresWatchdogApproval)
    try expectEqual(viewModel.loginError, nil)
    try expectEqual(viewModel.loginStatus, .disabled)
    try expectEqual(viewModel.requiresWatchdogApproval, false)
    try expectEqual(viewModel.showsLoginApprovalAction, false)
    try expectEqual(viewModel.loginStatusSummary, "Off")
    try expectEqual(viewModel.loginApprovalNotice, nil)
}

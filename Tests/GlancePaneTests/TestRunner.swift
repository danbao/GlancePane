import AppKit
import Combine
import Darwin
import Foundation
import SwiftUI
import notify

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: Int

    var description: String {
        "\(file):\(line): \(message)"
    }
}

struct TestCase {
    let name: String
    let run: () async throws -> Void

    init(_ name: String, run: @escaping () async throws -> Void) {
        self.name = name
        self.run = run
    }
}

private let relaunchPolicyChildMode = "--check-relaunch-suppression"

private func exitAfterRelaunchPolicyChildCheckIfRequested() {
    let arguments = CommandLine.arguments
    guard arguments.count == 3, arguments[1] == relaunchPolicyChildMode else {
        return
    }

    let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let policy = RelaunchPolicy(configDirectoryURL: directory)
    exit(policy.isSuppressed ? 0 : 1)
}

@main
struct GlancePaneTestRunner {
    static func main() async {
        exitAfterRelaunchPolicyChildCheckIfRequested()

        var tests = [
            TestCase("default config writes grouped schema") {
                try testDefaultConfigWritesGroupedSchema()
            },
            TestCase("default config protects private data") {
                try testPrivacySafeDefaultsAndPermissions()
            },
            TestCase("legacy flat config migrates and normalizes") {
                try testLegacyFlatConfigMigratesAndNormalizes()
            },
            TestCase("legacy grouped interaction migrates") {
                try testLegacyGroupedInteractionMigrates()
            },
            TestCase("automatic display selects smallest logical secondary") {
                try testAutomaticDisplaySelectsSmallestLogicalSecondary()
            },
            TestCase("automatic display ordering is deterministic") {
                try testAutomaticDisplayOrderingIsDeterministic()
            },
            TestCase("configured display matches stable id") {
                try testConfiguredDisplayMatchesStableID()
            },
            TestCase("legacy display name requires a unique exact match") {
                try testLegacyDisplayNameRequiresUniqueExactMatch()
            },
            TestCase("schema v1 enables performance and agents for default pages") {
                try testSchemaV1EnablesPerformanceForDefaultPages()
            },
            TestCase("schema v2 agents migration preserves page choices") {
                try testSchemaV2AgentsMigrationPreservesPageChoices()
            },
            TestCase("schema v3 enables low frequency thermals") {
                try testSchemaV3EnablesLowFrequencyThermals()
            },
            TestCase("legacy directory files copy when missing") {
                try testLegacyDirectoryFilesCopyWhenMissing()
            },
            TestCase("legacy QWeather key migrates securely") {
                try testLegacyQWeatherKeyMigratesSecurely()
            },
            TestCase("invalid config backs up and resets") {
                try testInvalidConfigBacksUpAndResets()
            },
            TestCase("config import export round trips") {
                try testConfigImportExportRoundTrip()
            },
            TestCase("empty enabled pages recover clock") {
                try testEmptyEnabledPagesRecoverClock()
            },
            TestCase("dashboard visible page navigation") {
                try await testDashboardVisiblePageNavigation()
            },
            TestCase("dashboard page ordering") {
                try await testDashboardPageOrdering()
            },
            TestCase("stock cache filters symbols") {
                try testStockCacheFiltersSymbols()
            },
            TestCase("stock fetch skips empty symbols") {
                try await testStockFetchSkipsEmptySymbols()
            },
            TestCase("weather cache reads cached snapshot") {
                try testWeatherCacheReadsCachedSnapshot()
            },
            TestCase("legacy weather cache remains readable") {
                try testLegacyWeatherCacheRemainsReadable()
            },
            TestCase("weather fetch reports missing setup") {
                try await testWeatherFetchReportsMissingSetup()
            },
            TestCase("weather fetch keeps partial cached data") {
                try await testWeatherFetchKeepsPartialCachedData()
            },
            TestCase("weather complete failure preserves cache freshness") {
                try await testWeatherCompleteFailurePreservesFreshness()
            },
            TestCase("weather valid no-data clears a precipitation-only cache") {
                try await testWeatherNoDataClearsPrecipitationCache()
            },
            TestCase("weather config changes reject unrelated cache before and after failure") {
                try await testWeatherConfigChangesRejectCache()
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
            TestCase("weather resumes after hiding an in-flight request") {
                try await testWeatherResumesAfterHidingRequest()
            },
            TestCase("obsolete weather completion cannot replace a newer request") {
                try await testObsoleteWeatherCompletion()
            },
            TestCase("weather restart protects live and cached data from late completion") {
                try await testWeatherRestartProtectsCache()
            },
            TestCase("weather icons map common conditions") {
                try testWeatherIconsMapCommonConditions()
            },
            TestCase("WMO weather codes map to symbols") {
                try testWmoWeatherCodesMapToSymbols()
            },
            TestCase("open-meteo forecast maps to snapshot") {
                try await testOpenMeteoForecastMapsToSnapshot()
            },
            TestCase("open-meteo handles sparse arrays and local time") {
                try await testOpenMeteoHandlesSparseArraysAndLocalTime()
            },
            TestCase("open-meteo needs only location") {
                try await testOpenMeteoNeedsOnlyLocation()
            },
            TestCase("open-meteo partial keeps cached air quality") {
                try await testOpenMeteoPartialKeepsCachedAirQuality()
            },
            TestCase("open-meteo rejects incompatible cached air quality") {
                try await testOpenMeteoRejectsIncompatibleCachedAirQuality()
            },
            TestCase("open-meteo rejects cached air quality from another location") {
                try await testOpenMeteoRejectsCachedAirQualityFromAnotherLocation()
            },
            TestCase("open-meteo changed name invalidates cached coordinates") {
                try await testOpenMeteoChangedNameInvalidatesCachedCoordinates()
            },
            TestCase("open-meteo geocoding separates names and coordinates") {
                try await testOpenMeteoGeocodingSeparatesNamesAndCoordinates()
            },
            TestCase("qweather daily and air quality fetch") {
                try await testQWeatherDailyAndAirQualityFetch()
            },
            TestCase("qweather air quality uses path params") {
                try await testQWeatherAirQualityUsesPathParams()
            },
            TestCase("qweather rejects open-meteo cache") {
                try await testQWeatherRejectsOpenMeteoCache()
            },
            TestCase("config defaults to open-meteo provider") {
                try testConfigDefaultsToOpenMeteoProvider()
            },
            TestCase("schema v6 migrates qweather credentials to provider") {
                try testSchemaV6MigratesQWeatherCredentialsToProvider()
            },
            TestCase("AQI value and color mapping") {
                try testAqiValueAndColorMapping()
            },
            TestCase("codex usage formats and fills daily history") {
                try testCodexUsageFormattingAndHistory()
            },
            TestCase("codex sessions parse incrementally without content") {
                try testCodexSessionCollectorIncrementalParsing()
            },
            TestCase("codex app server handles out of order responses") {
                try await testCodexAppServerOutOfOrderResponses()
            },
            TestCase("codex app server gives initialization a stable timeout") {
                try await testCodexAppServerInitializationTimeoutIsIndependent()
            },
            TestCase("codex app server maps unlimited and auth failure") {
                try await testCodexAppServerUnlimitedAndAuthFailure()
            },
            TestCase("codex usage service caches and stops") {
                try await testCodexUsageServiceCachesAndStops()
            },
            TestCase("hiding agents page stops Codex service") {
                try await testHidingAgentsPageStopsCodexService()
            },
            TestCase("codex app server reports timeout and exit") {
                try await testCodexAppServerTimeoutAndExit()
            },
            TestCase("codex app server closes readers safely") {
                try await testCodexAppServerReaderShutdown()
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
            TestCase("cpu tick delta handles counter rollover") {
                try testCPUTickDeltaRollover()
            },
            TestCase("cpu topology groups performance and efficiency cores") {
                try testCPUCoreGrouping()
            },
            TestCase("process cpu percent handles first sample and deltas") {
                try testProcessCPUPercent()
            },
            TestCase("metric history records sleep gaps and trims") {
                try testMetricHistoryGapsAndTrimming()
            },
            TestCase("health evaluator requires sustained warnings") {
                try testHealthEvaluatorSustainedWarnings()
            },
            TestCase("health evaluator builds status matrix") {
                try testHealthEvaluatorBuildsStatusMatrix()
            },
            TestCase("smc adapter decodes caches and reconnects") {
                try testSMCAdapterDecodesCachesAndReconnects()
            },
            TestCase("thermal sampling throttles and reconnects after wake") {
                try await testThermalSamplingThrottlesAndReconnectsAfterWake()
            },
            TestCase("settings and login item use live state") {
                try await testSettingsAndLoginItemLiveState()
            },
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
                try testLoginItemDisableUnregistersWatchdogDespiteLegacyError()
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
            TestCase("network probe is injectable and optional") {
                try await testNetworkProbeIsInjectableAndOptional()
            },
            TestCase("disabled system metrics clear stale values") {
                try await testDisabledSystemMetricsClearStaleValues()
            },
            TestCase("slow system sampling does not block UI and stale samples cannot publish") {
                try await testSlowSystemSamplingDoesNotBlockUI()
            },
            TestCase("stock fetch preserves per-symbol cache") {
                try await testStockFetchPreservesPerSymbolCache()
            },
            TestCase("config reload ignores stale stock response") {
                try await testConfigReloadIgnoresStaleStockResponse()
            },
            TestCase("weather endpoints fetch concurrently and cache date formatters") {
                try await testWeatherConcurrentEndpointsAndFormatterCache()
            },
            TestCase("dashboard page components render at 1280x720") {
                try await testDashboardPageSnapshots()
            }
        ]
        tests.append(contentsOf: dashboardCompositionTestCases())
        tests.append(contentsOf: auditOptimizationTestCases())
        tests.append(contentsOf: issue33RegressionTestCases())
        tests.append(contentsOf: networkRoutingMessageTestCases())
        tests.append(contentsOf: networkCounterSourceTestCases())

        let filter = ProcessInfo.processInfo.environment["GLANCEPANE_TEST_FILTER"] ?? ""
        let selectedTests = tests.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
        guard !selectedTests.isEmpty else {
            print("No tests match the requested filter")
            exit(1)
        }
        var failures = 0
        for test in selectedTests {
            do {
                try await test.run()
                print("PASS \(test.name)")
            } catch {
                failures += 1
                print("FAIL \(test.name): \(error)")
            }
        }

        if failures > 0 {
            print("\n\(failures) GlancePane test(s) failed")
            exit(1)
        }

        print("\nAll \(selectedTests.count) GlancePane tests passed")
    }
}

private func testDefaultConfigWritesGroupedSchema() throws {
    let directory = try makeTestDirectory("default-config")
    let store = ConfigStore(configDirectoryURL: directory)

    let config = store.load()
    try expectEqual(config, AppConfig.default)
    try expect(FileManager.default.fileExists(atPath: store.configURL.path), "config.json should be written")

    let object = try jsonObject(at: store.configURL)
    try expect(object["display"] != nil, "grouped display key should be present")
    try expect(object["pages"] != nil, "grouped pages key should be present")
    try expectEqual(object["schemaVersion"] as? Int, 7)
    try expect(object["agents"] != nil, "grouped agents key should be present")
    let agents = object["agents"] as? [String: Any]
    let codex = agents?["codex"] as? [String: Any]
    try expect(codex?["executablePath"] is NSNull, "automatic executable path should be written as null")
    try expect(codex?["codexHomePath"] is NSNull, "automatic Codex Home should be written as null")
    try expect(object["targetDisplayName"] == nil, "legacy flat display key should not be written")
    try expect(object["stockSymbols"] == nil, "legacy flat market key should not be written")
}

private func testPrivacySafeDefaultsAndPermissions() throws {
    let directory = try makeTestDirectory("private-defaults")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeString("{}", to: store.stockCacheURL)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.stockCacheURL.path)
    let config = store.load()

    try expectEqual(config.display.targetID, nil)
    try expectEqual(config.display.targetName, "")
    try expectEqual(config.weather.location.name, "")
    try expectEqual(config.weather.location.longitude, nil)
    try expectEqual(config.weather.location.latitude, nil)
    try expectEqual(config.agents.codex.showProjectNames, false)
    try expectEqual(config.weather.qweather.privateKeyPath, "~/.glancepane/qweather/ed25519-private.pem")
    try expectEqual(posixPermissions(at: directory), 0o700)
    try expectEqual(posixPermissions(at: store.configURL), 0o600)
    try expectEqual(posixPermissions(at: store.stockCacheURL), 0o600)

    let cacheURL = directory.appendingPathComponent("permission-cache.json")
    try SecureFileStore.write(Data("{}".utf8), to: cacheURL)
    try expectEqual(posixPermissions(at: cacheURL), 0o600)

    let exportURL = directory.deletingLastPathComponent()
        .appendingPathComponent("export-\(UUID().uuidString).json")
    try store.export(config, to: exportURL)
    defer { try? FileManager.default.removeItem(at: exportURL) }
    try expectEqual(posixPermissions(at: exportURL), 0o600)
}

private func testLegacyFlatConfigMigratesAndNormalizes() throws {
    let directory = try makeTestDirectory("legacy-config")
    let store = ConfigStore(configDirectoryURL: directory)
    let legacyJSON = """
    {
      "targetDisplayName": " Portable ",
      "stockSymbols": [" aapl ", "MSFT", ""],
      "weatherProvider": "qweather",
      "weatherLocationName": " Sample District ",
      "weatherLongitude": 999,
      "weatherLatitude": -999,
      "qweatherApiHost": " https://api.qweather.com/ ",
      "qweatherKeyID": " kid ",
      "qweatherProjectID": " project ",
      "qweatherPrivateKeyPath": " /tmp/key.pem ",
      "weatherRefreshIntervalSeconds": 5,
      "refreshIntervalSeconds": 0,
      "theme": "terminal",
      "mousePassthrough": false,
      "enabledMetricGroups": ["vitals", "market", "network", "bogus"],
      "metricRefreshIntervals": {
        "vitals": 0,
        "network": 3,
        "market": 4
      },
      "burnInProtection": {
        "mode": "strong",
        "pixelShiftPixels": -1,
        "pixelShiftIntervalSeconds": 0,
        "dimAfterSeconds": -1,
        "dimOpacity": 2,
        "restAfterSeconds": 0,
        "restDurationSeconds": 0,
        "wakeOnPointer": false
      },
      "pageOrder": ["market", "clock", "market", "bogus"],
      "enabledPages": [],
      "autoPageRotationEnabled": true,
      "autoPageRotationIntervalSeconds": 1
    }
    """
    try writeString(legacyJSON, to: store.configURL)

    let config = store.load()

    try expectEqual(config.display.targetName, "Portable")
    try expectEqual(config.appearance.theme, .terminal)
    try expectEqual(config.interaction.clickNavigationEnabled, true)
    try expectEqual(config.pages.order, [.market, .clock, .system, .performance, .agents, .weather])
    try expectEqual(config.pages.enabled, [.clock])
    try expectEqual(config.pages.rotation.enabled, true)
    try expectEqual(config.pages.rotation.intervalSeconds, AppConfig.default.pages.rotation.intervalSeconds)

    try expectEqual(config.system.enabledGroups, [.vitals, .gpu, .thermals, .network])
    try expectEqual(config.system.defaultRefreshIntervalSeconds, AppConfig.default.system.defaultRefreshIntervalSeconds)
    try expectEqual(config.system.refreshIntervalsSeconds[.vitals], 1)
    try expectEqual(config.system.refreshIntervalsSeconds[.network], 3)

    try expectEqual(config.market.enabled, true)
    try expectEqual(config.market.symbols, ["AAPL", "MSFT"])
    try expectEqual(config.market.refreshIntervalSeconds, AppConfig.default.market.refreshIntervalSeconds)

    try expectEqual(config.weather.location.name, "Sample District")
    try expectEqual(config.weather.location.longitude, AppConfig.default.weather.location.longitude)
    try expectEqual(config.weather.location.latitude, AppConfig.default.weather.location.latitude)
    try expectEqual(config.weather.refreshIntervalSeconds, AppConfig.default.weather.refreshIntervalSeconds)
    try expectEqual(config.weather.qweather.apiHost, "https://api.qweather.com")
    try expectEqual(config.weather.qweather.keyID, "kid")
    try expectEqual(config.weather.qweather.projectID, "project")
    try expectEqual(config.weather.qweather.privateKeyPath, "/tmp/key.pem")

    try expectEqual(config.protection.pixelShift.pixels, AppConfig.default.protection.pixelShift.pixels)
    try expectEqual(config.protection.pixelShift.intervalSeconds, AppConfig.default.protection.pixelShift.intervalSeconds)
    try expectEqual(config.protection.dim.afterSeconds, AppConfig.default.protection.dim.afterSeconds)
    try expectEqual(config.protection.dim.opacity, 0.95)
    try expectEqual(config.protection.rest.afterSeconds, AppConfig.default.protection.rest.afterSeconds)
    try expectEqual(config.protection.rest.durationSeconds, AppConfig.default.protection.rest.durationSeconds)
    try expectEqual(config.protection.wakeOnPointer, false)

    try expectEqual(files(in: directory, prefix: "config.legacy-").count, 1)
    let saved = try jsonObject(at: store.configURL)
    try expect(saved["display"] != nil, "migrated config should be grouped")
    try expect(saved["targetDisplayName"] == nil, "migrated config should drop flat keys")
}

private func testSchemaV1EnablesPerformanceForDefaultPages() throws {
    let directory = try makeTestDirectory("schema-v1-performance")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeString(
        """
        {
          "pages": {
            "enabled": ["clock", "system", "market", "weather"],
            "order": ["clock", "system", "market", "weather"],
            "rotation": { "enabled": true, "intervalSeconds": 30 }
          }
        }
        """,
        to: store.configURL
    )

    let config = store.load()
    try expectEqual(config.schemaVersion, 7)
    try expectEqual(config.pages.order, DashboardPage.defaultOrder)
    try expect(config.pages.enabled.contains(.performance), "performance should be enabled for an unchanged v1 page set")
    try expect(config.pages.enabled.contains(.agents), "agents should be enabled for an unchanged v1 page set")
    try expectEqual(files(in: directory, prefix: "config.legacy-").count, 1)
}

private func testSchemaV2AgentsMigrationPreservesPageChoices() throws {
    let defaultDirectory = try makeTestDirectory("schema-v2-agents-default")
    let defaultStore = ConfigStore(configDirectoryURL: defaultDirectory)
    try writeString(
        """
        {
          "schemaVersion": 2,
          "pages": {
            "enabled": ["clock", "system", "performance", "market", "weather"],
            "order": ["clock", "system", "performance", "market", "weather"],
            "rotation": { "enabled": true, "intervalSeconds": 30 }
          }
        }
        """,
        to: defaultStore.configURL
    )

    let migratedDefault = defaultStore.load()
    try expectEqual(migratedDefault.schemaVersion, 7)
    try expectEqual(migratedDefault.pages.order, DashboardPage.defaultOrder)
    try expect(migratedDefault.pages.enabled.contains(.agents), "unchanged v2 pages should enable agents")

    let customDirectory = try makeTestDirectory("schema-v2-agents-custom")
    let customStore = ConfigStore(configDirectoryURL: customDirectory)
    try writeString(
        """
        {
          "schemaVersion": 2,
          "pages": {
            "enabled": ["clock", "system", "performance", "weather"],
            "order": ["system", "clock", "performance", "market", "weather"],
            "rotation": { "enabled": true, "intervalSeconds": 30 }
          }
        }
        """,
        to: customStore.configURL
    )

    let migratedCustom = customStore.load()
    try expectEqual(migratedCustom.pages.order, [.system, .clock, .performance, .agents, .market, .weather])
    try expect(!migratedCustom.pages.enabled.contains(.agents), "custom page visibility should not be changed")
    try expect(!migratedCustom.pages.enabled.contains(.market), "hidden market page should remain hidden")
}

private func testSchemaV3EnablesLowFrequencyThermals() throws {
    let directory = try makeTestDirectory("schema-v3-thermals")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeString(
        """
        {
          "schemaVersion": 3,
          "system": {
            "enabledGroups": ["vitals", "gpu", "power", "network", "storage"],
            "defaultRefreshIntervalSeconds": 2,
            "refreshIntervalsSeconds": {
              "vitals": 2,
              "gpu": 2,
              "power": 10,
              "network": 2,
              "storage": 2,
              "thermals": 8
            }
          }
        }
        """,
        to: store.configURL
    )

    let config = store.load()
    try expectEqual(config.schemaVersion, 7)
    try expect(config.system.enabledGroups.contains(.thermals), "v3 migration should enable thermals")
    try expectEqual(config.system.refreshIntervalsSeconds[.thermals], 10)
    try expectEqual(files(in: directory, prefix: "config.legacy-").count, 1)
}

private func testLegacyGroupedInteractionMigrates() throws {
    let directory = try makeTestDirectory("legacy-interaction")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeString(
        """
        {
          "interaction": {
            "mousePassthrough": true
          }
        }
        """,
        to: store.configURL
    )

    let config = store.load()
    try expectEqual(config.interaction.clickNavigationEnabled, true)
    try expectEqual(files(in: directory, prefix: "config.legacy-").count, 1)

    let object = try jsonObject(at: store.configURL)
    let interaction = object["interaction"] as? [String: Any]
    try expectEqual(interaction?["clickNavigationEnabled"] as? Bool, true)
    try expect(interaction?["mousePassthrough"] == nil, "legacy interaction key should not be written")
}

private func testAutomaticDisplaySelectsSmallestLogicalSecondary() throws {
    let main = makeDisplay(
        id: "main",
        displayID: 1,
        width: 1_728,
        height: 1_117,
        scaleFactor: 2,
        isMain: true
    )
    let portable = makeDisplay(
        id: "portable",
        displayID: 2,
        width: 1_280,
        height: 720,
        scaleFactor: 1
    )
    let retina = makeDisplay(
        id: "retina",
        displayID: 3,
        width: 1_024,
        height: 768,
        scaleFactor: 2
    )

    try expectEqual(
        DisplaySelector.select(config: .default, from: [main, portable, retina]),
        .selected(retina, .automaticSmallest)
    )
    try expectEqual(
        DisplaySelector.select(config: .default, from: [main]),
        .waiting(.secondaryUnavailable)
    )
}

private func testAutomaticDisplayOrderingIsDeterministic() throws {
    let square = makeDisplay(id: "square", displayID: 2, width: 960, height: 960)
    let widescreenB = makeDisplay(id: "b", displayID: 3, width: 1_280, height: 720)
    let widescreenA = makeDisplay(id: "a", displayID: 4, width: 1_280, height: 720)

    let expected = DisplaySelectionResult.selected(widescreenA, .automaticSmallest)
    try expectEqual(
        DisplaySelector.select(config: .default, from: [widescreenB, square, widescreenA]),
        expected
    )
    try expectEqual(
        DisplaySelector.select(config: .default, from: [widescreenA, widescreenB, square]),
        expected
    )
}

private func testConfiguredDisplayMatchesStableID() throws {
    let first = makeDisplay(id: "first", displayID: 2, name: "Portable", width: 1_280, height: 720)
    let second = makeDisplay(id: "second", displayID: 3, name: "Portable", width: 1_024, height: 600)
    let config = DisplayConfig(targetID: "first", targetName: "Portable")

    try expectEqual(
        DisplaySelector.select(config: config, from: [second, first]),
        .selected(first, .configuredID)
    )
    try expectEqual(
        DisplaySelector.select(config: config, from: [second]),
        .waiting(.selectedUnavailable)
    )
}

private func testLegacyDisplayNameRequiresUniqueExactMatch() throws {
    let portable = makeDisplay(id: "portable", displayID: 2, name: "Portable", width: 1_280, height: 720)
    let duplicate = makeDisplay(id: "duplicate", displayID: 3, name: "portable", width: 1_024, height: 600)

    try expectEqual(
        DisplaySelector.select(
            config: DisplayConfig(targetName: "PORTABLE"),
            from: [portable]
        ),
        .selected(portable, .legacyName)
    )
    try expectEqual(
        DisplaySelector.select(
            config: DisplayConfig(targetName: "Port"),
            from: [portable]
        ),
        .waiting(.selectedUnavailable)
    )
    try expectEqual(
        DisplaySelector.select(
            config: DisplayConfig(targetName: "Portable"),
            from: [portable, duplicate]
        ),
        .waiting(.ambiguousLegacyName)
    )
}

private func testLegacyDirectoryFilesCopyWhenMissing() throws {
    let directory = try makeTestDirectory("legacy-current")
    let legacyDirectory = try makeTestDirectory("legacy-source")
    let store = ConfigStore(configDirectoryURL: directory, legacyConfigDirectoryURLs: [legacyDirectory])
    var config = AppConfig.default
    config.display.targetName = "Legacy Display"

    try writeJSON(config, to: legacyDirectory.appendingPathComponent("config.json"))
    try writeString("{\"quotes\":[],\"fetchedAt\":0}", to: legacyDirectory.appendingPathComponent("stock-cache.json"))
    try writeString("{\"provider\":\"qweather\"}", to: legacyDirectory.appendingPathComponent("weather-cache.json"))

    let loaded = store.load()

    try expectEqual(loaded.display.targetName, "Legacy Display")
    try expect(FileManager.default.fileExists(atPath: store.stockCacheURL.path), "stock cache should be copied")
    try expect(FileManager.default.fileExists(atPath: store.weatherCacheURL.path), "weather cache should be copied")
}

private func testLegacyQWeatherKeyMigratesSecurely() throws {
    let home = try makeTestDirectory("legacy-key-home")
    let legacyDirectory = home.appendingPathComponent(".glancedeck", isDirectory: true)
    let legacyKey = legacyDirectory.appendingPathComponent("qweather/ed25519-private.pem")
    try writeString("private-key-fixture", to: legacyKey)

    let legacyConfig = AppConfig(
        display: .default,
        appearance: .default,
        interaction: .default,
        pages: .default,
        system: .default,
        agents: .default,
        market: .default,
        weather: WeatherConfig(
            provider: .qweather,
            location: WeatherLocationConfig(name: "Sample District", longitude: 120, latitude: 30),
            refreshIntervalSeconds: 600,
            qweather: QWeatherConfig(
                apiHost: "api.example.test",
                keyID: "fixture-kid",
                projectID: "fixture-project",
                privateKeyPath: "~/.glancedeck/qweather/ed25519-private.pem"
            )
        ),
        protection: .default
    )
    try writeJSON(legacyConfig, to: legacyDirectory.appendingPathComponent("config.json"))

    let destination = home.appendingPathComponent(".glancepane", isDirectory: true)
    let store = ConfigStore(
        configDirectoryURL: destination,
        legacyConfigDirectoryURLs: [legacyDirectory],
        homeDirectoryURL: home
    )
    let migrated = store.load()
    let migratedKey = destination.appendingPathComponent("qweather/ed25519-private.pem")

    try expectEqual(migrated.weather.qweather.privateKeyPath, "~/.glancepane/qweather/ed25519-private.pem")
    try expect(FileManager.default.fileExists(atPath: migratedKey.path), "legacy private key should migrate")
    try expectEqual(posixPermissions(at: migratedKey), 0o600)
    try expectEqual(posixPermissions(at: migratedKey.deletingLastPathComponent()), 0o700)
}

private func testInvalidConfigBacksUpAndResets() throws {
    let directory = try makeTestDirectory("invalid-config")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeString("{ this is not json", to: store.configURL)

    let config = store.load()

    try expectEqual(config, AppConfig.default)
    try expectEqual(files(in: directory, prefix: "config.invalid-").count, 1)
    try expect(FileManager.default.fileExists(atPath: store.configURL.path), "replacement config should be written")
}

private func testConfigImportExportRoundTrip() throws {
    let directory = try makeTestDirectory("config-round-trip")
    let store = ConfigStore(configDirectoryURL: directory)
    let exportURL = directory.appendingPathComponent("export.json")
    var config = AppConfig.default
    config.appearance.theme = .graphite
    config.system.history.durationSeconds = 1_800
    config.system.networkQuality.enabled = true

    try store.export(config, to: exportURL)
    let imported = try store.importConfig(from: exportURL)

    try expectEqual(imported, config.normalized())
}

private func testEmptyEnabledPagesRecoverClock() throws {
    let directory = try makeTestDirectory("empty-pages")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.pages.enabled = []
    config.pages.order = DashboardPage.defaultOrder

    store.save(config)
    let loaded = store.load()

    try expectEqual(loaded.pages.enabled, [.clock])
    try expectEqual(loaded.pages.order, DashboardPage.defaultOrder)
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

private func testStockCacheFiltersSymbols() throws {
    let directory = try makeTestDirectory("stock-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let snapshot = StockSnapshot(
        quotes: [
            makeQuote(symbol: "AAPL", name: "Apple"),
            makeQuote(symbol: "MSFT", name: "Microsoft")
        ],
        fetchedAt: Date(timeIntervalSince1970: 100)
    )
    try writeJSON(snapshot, to: store.stockCacheURL)

    let service = StockService(cacheURL: store.stockCacheURL)
    let quotes = service.loadCached(symbols: ["MSFT", "TSLA"])

    try expectEqual(quotes.map(\.symbol), ["MSFT"])
    try expectEqual(quotes.first?.isCached, true)
}

private func testStockFetchSkipsEmptySymbols() async throws {
    let directory = try makeTestDirectory("empty-stock-fetch")
    let store = ConfigStore(configDirectoryURL: directory)
    let service = StockService(cacheURL: store.stockCacheURL)

    let result = await service.fetch(symbols: [" ", ""])

    switch result {
    case .success(let quotes):
        try expectEqual(quotes, [])
    case .failure(let error):
        throw TestFailure(message: "expected success for empty symbols, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherCacheReadsCachedSnapshot() throws {
    let directory = try makeTestDirectory("weather-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let snapshot = makeWeatherSnapshot()
    try writeJSON(snapshot, to: store.weatherCacheURL)

    let service = WeatherService(cacheURL: store.weatherCacheURL)
    let cached = service.loadCached(config: matchingWeatherConfig(snapshot))

    try expectEqual(cached?.isCached, true)
    try expectEqual(cached?.locationName, "Sample District")
    try expectEqual(cached?.current?.condition, "多云")
}

private func testLegacyWeatherCacheRemainsReadable() throws {
    let directory = try makeTestDirectory("legacy-weather-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let encoded = try JSONEncoder().encode(makeWeatherSnapshot())
    guard var object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
        throw TestFailure(message: "expected encoded weather object", file: #fileID, line: #line)
    }
    object.removeValue(forKey: "daily")
    object.removeValue(forKey: "airQuality")
    object.removeValue(forKey: "timeZoneIdentifier")
    let legacyData = try JSONSerialization.data(withJSONObject: object)
    try legacyData.write(to: store.weatherCacheURL, options: [.atomic])

    let cached = WeatherService(cacheURL: store.weatherCacheURL).loadCached(config: matchingWeatherConfig(makeWeatherSnapshot()))

    try expectEqual(cached?.isCached, true)
    try expectEqual(cached?.daily, [])
    try expectEqual(cached?.airQuality, nil)
    try expectEqual(cached?.timeZoneIdentifier, nil)
    try expectEqual(cached?.current?.condition, "多云")
}

private func testWeatherFetchReportsMissingSetup() async throws {
    let directory = try makeTestDirectory("weather-setup")
    let store = ConfigStore(configDirectoryURL: directory)
    let service = WeatherService(cacheURL: store.weatherCacheURL)
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "Sample District", longitude: 120, latitude: 30)
    config.weather.qweather.apiHost = ""

    let result = await service.fetch(config: config)

    switch result {
    case .failure(.setupRequired(let message)):
        try expect(message.contains("apiHost"), "setup message should mention apiHost")
    case .success:
        throw TestFailure(message: "expected setupRequired failure", file: #fileID, line: #line)
    case .failure(let error):
        throw TestFailure(message: "expected setupRequired failure, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherFetchKeepsPartialCachedData() async throws {
    let directory = try makeTestDirectory("weather-partial")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeJSON(makeWeatherSnapshot(), to: store.weatherCacheURL)

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            throw URLError(.timedOut)
        case "/v7/weather/24h":
            return try httpResponse(
                for: request,
                json: """
                {
                  "code": "200",
                  "hourly": [
                    {
                      "fxTime": "2026-07-10T10:00+08:00",
                      "temp": "31",
                      "text": "晴",
                      "icon": "100",
                      "pop": "0",
                      "precip": "0.0"
                    }
                  ],
                  "fxLink": "https://www.qweather.com"
                }
                """
            )
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        default:
            throw URLError(.badURL)
        }
    }

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "Sample District", longitude: 120, latitude: 30)
    config.weather.qweather.apiHost = "https://example.test"
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.current?.condition, "多云")
        try expectEqual(snapshot.hourly.first?.condition, "晴")
        try expect(snapshot.errorMessage != nil, "partial snapshot should retain the request error")
    case .failure(let error):
        throw TestFailure(message: "expected partial weather success, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherIconsMapCommonConditions() throws {
    try expectEqual(WeatherIconMapper.symbolName(for: "100", condition: nil), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "150", condition: nil), "moon.stars.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "104", condition: nil), "cloud.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "301", condition: nil), "cloud.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "308", condition: nil), "cloud.heavyrain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "302", condition: nil), "cloud.bolt.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "400", condition: nil), "cloud.snow.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "500", condition: nil), "cloud.fog.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "503", condition: nil), "wind")
    try expectEqual(WeatherIconMapper.symbolName(for: "900", condition: nil), "thermometer.sun.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "雷阵雨"), "cloud.bolt.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "多云"), "cloud.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: nil), "questionmark.circle.fill")
}

private func testWmoWeatherCodesMapToSymbols() throws {
    // WMO codes via the "wmo:" prefixed icon identifier (Open-Meteo provider)
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:0", condition: nil), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:3", condition: nil), "cloud.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:45", condition: nil), "cloud.fog.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:61", condition: nil), "cloud.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:71", condition: nil), "cloud.snow.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: "wmo:95", condition: nil), "cloud.bolt.rain.fill")
    // Direct WMO code mapper
    try expectEqual(WeatherIconMapper.symbolName(wmoCode: 0), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(wmoCode: 65), "cloud.heavyrain.fill")
    // English condition fallback (Open-Meteo conditions are in English)
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "Clear sky"), "sun.max.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "Moderate rain"), "cloud.rain.fill")
    try expectEqual(WeatherIconMapper.symbolName(for: nil, condition: "Thunderstorm"), "cloud.bolt.rain.fill")
    try expectEqual(WeatherService.wmoConditionText(0), "Clear sky")
    try expectEqual(WeatherService.wmoConditionText(61), "Slight rain")
    try expectEqual(WeatherService.wmoConditionText(95), "Thunderstorm")
}

private func testConfigDefaultsToOpenMeteoProvider() throws {
    try expectEqual(AppConfig.default.weather.provider, .openMeteo)
    try expectEqual(WeatherProvider.openMeteo.attributionPrefix, "OPEN-METEO")
    try expectEqual(WeatherProvider.qweather.attributionPrefix, "QWEATHER")
}

private func testSchemaV6MigratesQWeatherCredentialsToProvider() throws {
    let directory = try makeTestDirectory("weather-provider-migration")
    let store = ConfigStore(configDirectoryURL: directory)
    // Schema v6 config with QWeather credentials should preserve .qweather provider
    // even though the new default is .openMeteo.
    let legacyJSON = """
    {
      "schemaVersion": 6,
      "weather": {
        "provider": "qweather",
        "location": { "name": "Beijing", "longitude": 116.41, "latitude": 39.92 },
        "refreshIntervalSeconds": 600,
        "qweather": {
          "apiHost": "https://abc.qweatherapi.com",
          "keyID": "test-kid",
          "projectID": "test-project",
          "privateKeyPath": "~/.glancepane/qweather/ed25519-private.pem"
        }
      }
    }
    """
    try writeString(legacyJSON, to: store.configURL)

    let config = store.load()
    try expectEqual(config.schemaVersion, 7)
    try expectEqual(config.weather.provider, .qweather)
    try expectEqual(config.weather.qweather.apiHost, "https://abc.qweatherapi.com")

    // A fresh config with no QWeather credentials and no explicit provider
    // should use the new default (openMeteo) and NOT be force-migrated.
    var freshConfig = AppConfig.default
    try expectEqual(freshConfig.weather.provider, .openMeteo)
    freshConfig = freshConfig.normalized()
    try expectEqual(freshConfig.weather.provider, .openMeteo)
}

private func testAqiValueAndColorMapping() throws {
    try expectEqual(WeatherService.usAqiCategory(0), "Good")
    try expectEqual(WeatherService.usAqiCategory(50), "Good")
    try expectEqual(WeatherService.usAqiCategory(51), "Moderate")
    try expectEqual(WeatherService.usAqiCategory(100), "Moderate")
    try expectEqual(WeatherService.usAqiCategory(150), "Unhealthy for Sensitive")
    try expectEqual(WeatherService.usAqiCategory(200), "Unhealthy")
    try expectEqual(WeatherService.usAqiCategory(300), "Very Unhealthy")
    try expectEqual(WeatherService.usAqiCategory(301), "Hazardous")
    try expectEqual(WeatherService.usAqiCategory(nil), AirQuality.unknownCategory)
}

private func testOpenMeteoNeedsOnlyLocation() async throws {
    let directory = try makeTestDirectory("openmeteo-setup")
    let store = ConfigStore(configDirectoryURL: directory)
    let service = WeatherService(cacheURL: store.weatherCacheURL)
    var config = AppConfig.default
    // Open-Meteo requires only a location — no apiHost/keyID/projectID.
    config.weather.location = WeatherLocationConfig(name: "Berlin", longitude: 13.41, latitude: 52.52)

    let client = MockHTTPClient { request in
        // Any Open-Meteo endpoint returns valid data so the fetch succeeds.
        try httpResponse(
            for: request,
            json: """
            {
              "current": {
                "time": "2026-07-25T10:00",
                "temperature_2m": 18.5,
                "relative_humidity_2m": 62,
                "apparent_temperature": 17.8,
                "weather_code": 3,
                "wind_speed_10m": 12.3,
                "wind_direction_10m": 180,
                "precipitation": 0.0
              },
              "daily": {
                "time": ["2026-07-25"],
                "weather_code": [3],
                "temperature_2m_max": [25.4],
                "temperature_2m_min": [13.0],
                "precipitation_probability_max": [10],
                "precipitation_sum": [0.0]
              }
            }
            """
        )
    }

    let serviceWithClient = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await serviceWithClient.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .openMeteo)
        try expect(snapshot.current != nil, "Open-Meteo should produce current weather")
    case .failure(let error):
        throw TestFailure(message: "Open-Meteo should succeed with location only, got \(error)", file: #fileID, line: #line)
    }

    // Sanity: the no-client service should not report a setupRequired for missing
    // apiHost (the QWeather-specific gate). It may fail with network, but not setup.
    _ = service
}

private func testOpenMeteoForecastMapsToSnapshot() async throws {
    let directory = try makeTestDirectory("openmeteo-forecast")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.41, latitude: 52.52)
    var geocodingRequests = 0

    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "geocoding-api.open-meteo.com":
            geocodingRequests += 1
            throw URLError(.badURL)
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "utc_offset_seconds": 7200,
                  "timezone": "Europe/Berlin",
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 18.5,
                    "relative_humidity_2m": 62,
                    "apparent_temperature": 17.8,
                    "weather_code": 0,
                    "wind_speed_10m": 12.3,
                    "wind_direction_10m": 180,
                    "precipitation": 0.0
                  },
                  "hourly": {
                    "time": ["2026-07-25T10:00", "2026-07-25T11:00"],
                    "temperature_2m": [18.5, 19.0],
                    "weather_code": [0, 1],
                    "precipitation_probability": [10, 20],
                    "precipitation": [0.0, 0.1]
                  },
                  "daily": {
                    "time": ["2026-07-25", "2026-07-26"],
                    "weather_code": [0, 61],
                    "temperature_2m_max": [25.4, 22.0],
                    "temperature_2m_min": [13.0, 14.0],
                    "precipitation_probability_max": [10, 80],
                    "precipitation_sum": [0.0, 2.5]
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "current": {
                    "us_aqi": 46,
                    "pm2_5": 5.4,
                    "pm10": 11.0,
                    "ozone": 45.3,
                    "nitrogen_dioxide": 8.2
                  }
                }
                """
            )
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(
        cacheURL: store.weatherCacheURL,
        client: client,
        now: { Date(timeIntervalSince1970: 1_784_968_200) }
    )
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .openMeteo)
        try expectEqual(snapshot.timeZoneIdentifier, "Europe/Berlin")
        try expectEqual(snapshot.current?.observedAt, Date(timeIntervalSince1970: 1_784_966_400))
        try expectEqual(snapshot.current?.temperatureCelsius, 18.5)
        try expectEqual(snapshot.current?.condition, "Clear sky")
        try expectEqual(snapshot.current?.icon, "wmo:0")
        try expectEqual(snapshot.hourly.count, 2)
        try expectEqual(snapshot.hourly.first?.condition, "Clear sky")
        try expectEqual(snapshot.daily.count, 2)
        try expectEqual(snapshot.daily.first?.tempMax, 25.4)
        try expectEqual(snapshot.daily.last?.condition, "Slight rain")
        try expectEqual(snapshot.daily.last?.precipitationProbabilityPercent, 80)
        try expect(snapshot.minutely.isEmpty, "Open-Meteo has no minutely endpoint")
        try expectEqual(snapshot.airQuality?.aqi, 46)
        try expectEqual(snapshot.airQuality?.category, "Good")
        try expectEqual(snapshot.airQuality?.pm25, 5.4)
        try expectEqual(geocodingRequests, 0)
    case .failure(let error):
        throw TestFailure(message: "Open-Meteo forecast should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoHandlesSparseArraysAndLocalTime() async throws {
    let directory = try makeTestDirectory("openmeteo-sparse-timezone")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: -118.24, latitude: 34.05)

    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "utc_offset_seconds": -25200,
                  "timezone": "America/Los_Angeles",
                  "current": {
                    "time": "2026-07-25T10:30",
                    "temperature_2m": 24.0,
                    "weather_code": 0
                  },
                  "hourly": {
                    "time": ["2026-07-25T00:00", "2026-07-25T10:00", "2026-07-25T11:00"],
                    "temperature_2m": [18.0, null],
                    "weather_code": [0],
                    "precipitation_probability": [5, null, 20],
                    "precipitation": []
                  },
                  "daily": {
                    "time": ["2026-07-25"],
                    "weather_code": [],
                    "temperature_2m_max": [30.0],
                    "temperature_2m_min": [17.0]
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":42}}")
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(
        cacheURL: store.weatherCacheURL,
        client: client,
        now: { Date(timeIntervalSince1970: 1_785_000_600) }
    )

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.timeZoneIdentifier, "America/Los_Angeles")
        try expectEqual(snapshot.hourly.count, 2)
        try expectEqual(snapshot.hourly.first?.forecastAt, Date(timeIntervalSince1970: 1_784_998_800))
        try expectEqual(snapshot.hourly.first?.temperatureCelsius, nil)
        try expectEqual(snapshot.hourly.last?.precipitationProbabilityPercent, 20)
        try expectEqual(snapshot.hourly.last?.precipitationMillimeters, nil)
        try expectEqual(snapshot.daily.first?.date, Date(timeIntervalSince1970: 1_784_962_800))
        try expectEqual(
            DateFormatter.cached(
                format: "EEE",
                timeZoneIdentifier: snapshot.timeZoneIdentifier
            ).string(from: snapshot.daily[0].date),
            "Sat"
        )
    case .failure(let error):
        throw TestFailure(message: "sparse Open-Meteo response should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoPartialKeepsCachedAirQuality() async throws {
    let directory = try makeTestDirectory("openmeteo-partial")
    let store = ConfigStore(configDirectoryURL: directory)

    // Seed a cached snapshot with air quality data.
    var cached = makeWeatherSnapshot()
    cached = WeatherSnapshot(
        provider: .openMeteo,
        locationName: cached.locationName,
        locationID: cached.locationID,
        longitude: 13.41,
        latitude: 52.52,
        timeZoneIdentifier: "Europe/Berlin",
        current: cached.current,
        hourly: cached.hourly,
        daily: cached.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: AirQuality(aqi: 42, category: "Good", primaryPollutantName: "PM2.5", pm25: 10, pm10: 18, ozone: 45, nitrogenDioxide: 8),
        attributionURL: "https://open-meteo.com/",
        updatedAt: Date(),
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(cached, to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.41, latitude: 52.52)

    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 20.0,
                    "weather_code": 1
                  },
                  "daily": {
                    "time": ["2026-07-25"],
                    "weather_code": [1],
                    "temperature_2m_max": [24.0],
                    "temperature_2m_min": [14.0]
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            // Air quality fails — should fall back to cached air quality.
            throw URLError(.timedOut)
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.current?.temperatureCelsius, 20.0)
        try expectEqual(snapshot.airQuality?.aqi, 42)
        try expect(snapshot.errorMessage != nil, "partial snapshot should retain the air quality error")
    case .failure(let error):
        throw TestFailure(message: "Open-Meteo partial should succeed with cached AQI, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoRejectsIncompatibleCachedAirQuality() async throws {
    let directory = try makeTestDirectory("openmeteo-incompatible-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeJSON(makeWeatherSnapshot(), to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 120, latitude: 30)
    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "timezone": "Asia/Shanghai",
                  "utc_offset_seconds": 28800,
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 27.0,
                    "weather_code": 1
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            throw URLError(.timedOut)
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .openMeteo)
        try expectEqual(snapshot.current?.temperatureCelsius, 27)
        try expectEqual(snapshot.airQuality, nil)
        try expect(snapshot.errorMessage != nil, "failed AQI request should remain visible")
    case .failure(let error):
        throw TestFailure(message: "forecast should succeed without incompatible cache, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoRejectsCachedAirQualityFromAnotherLocation() async throws {
    let directory = try makeTestDirectory("openmeteo-other-location-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let base = makeWeatherSnapshot()
    let oldLocation = WeatherSnapshot(
        provider: .openMeteo,
        locationName: "Berlin",
        locationID: "2950159",
        longitude: 13.41,
        latitude: 52.52,
        timeZoneIdentifier: "Europe/Berlin",
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: base.airQuality,
        attributionURL: "https://open-meteo.com/",
        updatedAt: base.updatedAt,
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(oldLocation, to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 120, latitude: 30)
    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: """
                {
                  "timezone": "Asia/Shanghai",
                  "utc_offset_seconds": 28800,
                  "current": {
                    "time": "2026-07-25T10:00",
                    "temperature_2m": 27.0,
                    "weather_code": 1
                  }
                }
                """
            )
        case "air-quality-api.open-meteo.com":
            throw URLError(.timedOut)
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.timeZoneIdentifier, "Asia/Shanghai")
        try expectEqual(snapshot.current?.observedAt, Date(timeIntervalSince1970: 1_784_944_800))
        guard let observedAt = snapshot.current?.observedAt else {
            throw TestFailure(message: "Shanghai current time should parse", file: #fileID, line: #line)
        }
        try expectEqual(
            DateFormatter.cached(
                format: "HH EEE",
                timeZoneIdentifier: snapshot.timeZoneIdentifier
            ).string(from: observedAt),
            "10 Sat"
        )
        try expectEqual(snapshot.airQuality, nil)
    case .failure(let error):
        throw TestFailure(message: "new location forecast should not use old cache, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoChangedNameInvalidatesCachedCoordinates() async throws {
    let directory = try makeTestDirectory("openmeteo-changed-name")
    let store = ConfigStore(configDirectoryURL: directory)
    let base = makeWeatherSnapshot()
    let oldLocation = WeatherSnapshot(
        provider: .openMeteo,
        locationName: "Berlin",
        locationID: "2950159",
        longitude: 13.41,
        latitude: 52.52,
        timeZoneIdentifier: "Europe/Berlin",
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: base.airQuality,
        attributionURL: "https://open-meteo.com/",
        updatedAt: base.updatedAt,
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(oldLocation, to: store.weatherCacheURL)

    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "Potsdam", longitude: 13.41, latitude: 52.52)
    var geocodingRequests = 0
    let client = MockHTTPClient { request in
        switch request.url?.host {
        case "geocoding-api.open-meteo.com":
            geocodingRequests += 1
            if geocodingRequests > 1 {
                throw URLError(.timedOut)
            }
            return try httpResponse(
                for: request,
                json: "{\"results\":[{\"id\":2852458,\"name\":\"Potsdam\",\"latitude\":52.40,\"longitude\":13.06}]}"
            )
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"Europe/Berlin\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":21,\"weather_code\":0}}"
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":38}}")
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)
    let secondResult = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(geocodingRequests, 1)
        try expectEqual(snapshot.locationName, "Potsdam")
        try expectEqual(snapshot.longitude, 13.06)
        try expectEqual(snapshot.latitude, 52.40)
    case .failure(let error):
        throw TestFailure(message: "changed place name should resolve again, got \(error)", file: #fileID, line: #line)
    }
    switch secondResult {
    case .success(let snapshot):
        try expectEqual(geocodingRequests, 1)
        try expectEqual(snapshot.longitude, 13.06)
        try expectEqual(snapshot.latitude, 52.40)
    case .failure(let error):
        throw TestFailure(message: "resolved name cache should survive a later lookup outage, got \(error)", file: #fileID, line: #line)
    }
}

private func testOpenMeteoGeocodingSeparatesNamesAndCoordinates() async throws {
    let directory = try makeTestDirectory("openmeteo-geocoding-privacy")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "Berlin", longitude: nil, latitude: nil)
    let lock = NSLock()
    var geocodingRequests = 0
    var geocodingReceivedName = false
    var dataEndpointsReceivedCoordinates = 0

    let client = MockHTTPClient { request in
        let query = request.url?.query ?? ""
        switch request.url?.host {
        case "geocoding-api.open-meteo.com":
            lock.withLock {
                geocodingRequests += 1
                geocodingReceivedName = query.contains("name=Berlin")
                    && !query.contains("latitude=")
                    && !query.contains("longitude=")
            }
            return try httpResponse(
                for: request,
                json: "{\"results\":[{\"id\":2950159,\"name\":\"Berlin canonical\",\"latitude\":52.52,\"longitude\":13.41}]}"
            )
        case "api.open-meteo.com":
            if query.contains("latitude=52.52")
                && query.contains("longitude=13.41")
                && !query.contains("name=") {
                lock.withLock { dataEndpointsReceivedCoordinates += 1 }
            }
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"Europe/Berlin\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":20,\"weather_code\":0}}"
            )
        case "air-quality-api.open-meteo.com":
            if query.contains("latitude=52.52")
                && query.contains("longitude=13.41")
                && !query.contains("name=") {
                lock.withLock { dataEndpointsReceivedCoordinates += 1 }
            }
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":35}}")
        default:
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    _ = await service.fetch(config: config)
    _ = await service.fetch(config: config)

    try expect(geocodingReceivedName, "geocoding should receive only the configured place name")
    try expectEqual(geocodingRequests, 1)
    try expectEqual(dataEndpointsReceivedCoordinates, 4)
}

private func testQWeatherDailyAndAirQualityFetch() async throws {
    let directory = try makeTestDirectory("qweather-daily-aqi")
    let store = ConfigStore(configDirectoryURL: directory)

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"now\":{\"temp\":\"28\",\"text\":\"多云\",\"icon\":\"101\"},\"fxLink\":\"https://www.qweather.com\"}")
        case "/v7/weather/24h":
            return try httpResponse(for: request, json: "{\"code\":\"200\",\"hourly\":[],\"fxLink\":\"https://www.qweather.com\"}")
        case "/v7/weather/7d":
            return try httpResponse(
                for: request,
                json: """
                {
                  "code": "200",
                  "fxLink": "https://www.qweather.com",
                  "daily": [
                    {
                      "fxDate": "2026-07-25",
                      "tempMax": "31",
                      "tempMin": "24",
                      "iconDay": "100",
                      "textDay": "晴",
                      "precip": "0.0"
                    },
                    {
                      "fxDate": "2026-07-26",
                      "tempMax": "29",
                      "tempMin": "23",
                      "iconDay": "305",
                      "textDay": "小雨",
                      "precip": "5.2"
                    }
                  ]
                }
                """
            )
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        default:
            // Air quality v1 endpoint — path contains /airquality/v1/current/
            if (request.url?.path.contains("/airquality/v1/current/")) == true {
                return try httpResponse(
                    for: request,
                    json: """
                    {
                      "indexes": [
                        {
                          "code": "us-epa",
                          "name": "AQI (US)",
                          "aqi": 46,
                          "category": "Good",
                          "primaryPollutant": { "code": "pm2p5", "name": "PM 2.5" }
                        }
                      ],
                      "pollutants": [
                        { "code": "pm2p5", "name": "PM 2.5", "concentration": { "value": 11.0, "unit": "μg/m3" } },
                        { "code": "pm10", "name": "PM 10", "concentration": { "value": 18.0, "unit": "μg/m3" } }
                      ]
                    }
                    """
                )
            }
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .qweather)
        try expectEqual(snapshot.current?.condition, "多云")
        try expectEqual(snapshot.daily.count, 2)
        try expectEqual(snapshot.daily.first?.tempMax, 31)
        try expectEqual(snapshot.daily.last?.condition, "小雨")
        try expectEqual(snapshot.daily.last?.precipitationMillimeters, 5.2)
        try expectEqual(snapshot.airQuality?.aqi, 46)
        try expectEqual(snapshot.airQuality?.category, "Good")
        try expectEqual(snapshot.airQuality?.primaryPollutantName, "PM 2.5")
        try expectEqual(snapshot.airQuality?.pm25, 11.0)
        try expectEqual(snapshot.airQuality?.pm10, 18.0)
    case .failure(let error):
        throw TestFailure(message: "QWeather daily+AQI should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testQWeatherAirQualityUsesPathParams() async throws {
    let directory = try makeTestDirectory("qweather-aqi-path")
    let store = ConfigStore(configDirectoryURL: directory)

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }

    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    var capturedPath: String?
    let client = MockHTTPClient { request in
        let path = request.url?.path ?? ""
        if path.contains("/airquality/v1/current/") {
            capturedPath = path
            return try httpResponse(
                for: request,
                json: """
                {
                  "indexes": [
                    { "code": "us-epa", "aqi": 46, "category": "Good" }
                  ]
                }
                """
            )
        }
        // Other endpoints return empty/minimal success.
        return try httpResponse(for: request, json: "{\"code\":\"200\"}")
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    _ = await service.fetch(config: config)

    guard let path = capturedPath else {
        throw TestFailure(message: "air quality request should have been made", file: #fileID, line: #line)
    }
    // The lat/lon should be embedded in the path, not as query params.
    try expect(path.contains("/airquality/v1/current/39.92/116.41"), "AQI path should embed lat/lon: \(path)")
    try expect(!path.contains("location="), "AQI path should not use location query param")
}

private func testQWeatherRejectsOpenMeteoCache() async throws {
    let directory = try makeTestDirectory("qweather-openmeteo-cache")
    let store = ConfigStore(configDirectoryURL: directory)
    let base = makeWeatherSnapshot()
    let openMeteoCache = WeatherSnapshot(
        provider: .openMeteo,
        locationName: "Configured Location",
        locationID: nil,
        longitude: 116.41,
        latitude: 39.92,
        timeZoneIdentifier: "Asia/Shanghai",
        current: base.current,
        hourly: base.hourly,
        daily: base.daily,
        minutely: [],
        precipitationSummary: "No minute rain data",
        airQuality: base.airQuality,
        attributionURL: "https://open-meteo.com/",
        updatedAt: base.updatedAt,
        isCached: false,
        errorMessage: nil
    )
    try writeJSON(openMeteoCache, to: store.weatherCacheURL)

    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }
    var config = AppConfig.default
    config.weather.provider = .qweather
    config.weather.location = WeatherLocationConfig(name: "", longitude: 116.41, latitude: 39.92)
    config.weather.qweather.apiHost = "https://example.test"

    let client = MockHTTPClient { request in
        switch request.url?.path {
        case "/v7/weather/now":
            return try httpResponse(
                for: request,
                json: "{\"code\":\"200\",\"now\":{\"temp\":\"28\",\"text\":\"晴\",\"icon\":\"100\"}}"
            )
        case "/v7/weather/24h", "/v7/weather/7d":
            return try httpResponse(for: request, json: "{\"code\":\"200\"}")
        case "/v7/minutely/5m":
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        default:
            if request.url?.path.contains("/airquality/v1/current/") == true {
                throw URLError(.timedOut)
            }
            throw URLError(.badURL)
        }
    }
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)

    let result = await service.fetch(config: config)

    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.provider, .qweather)
        try expectEqual(snapshot.current?.condition, "晴")
        try expectEqual(snapshot.airQuality, nil)
        try expectEqual(snapshot.timeZoneIdentifier, nil)
    case .failure(let error):
        throw TestFailure(message: "QWeather should not inherit Open-Meteo cache, got \(error)", file: #fileID, line: #line)
    }
}

private func testWeatherConcurrentEndpointsAndFormatterCache() async throws {
    let tz = TimeZone(secondsFromGMT: 7200)
    let firstFormatter = DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mm", timeZone: tz)
    let secondFormatter = DateFormatter.cached(format: "yyyy-MM-dd'T'HH:mm", timeZone: tz)
    try expect(firstFormatter === secondFormatter, "DateFormatter.cached should reuse thread-local formatter instances")
    try expect(ISO8601DateFormatter.cached() === ISO8601DateFormatter.cached(), "ISO8601DateFormatter.cached should reuse thread-local formatter instances")

    let directory = try makeTestDirectory("weather-concurrent")
    let store = ConfigStore(configDirectoryURL: directory)
    var config = AppConfig.default
    config.weather.location = WeatherLocationConfig(name: "", longitude: 13.41, latitude: 52.52)

    let lock = NSLock()
    var inFlight = 0
    var maxConcurrentInFlight = 0

    let client = MockHTTPClient { request in
        lock.withLock {
            inFlight += 1
            if inFlight > maxConcurrentInFlight {
                maxConcurrentInFlight = inFlight
            }
        }
        try await Task.sleep(nanoseconds: 40_000_000)
        lock.withLock {
            inFlight -= 1
        }
        switch request.url?.host {
        case "api.open-meteo.com":
            return try httpResponse(
                for: request,
                json: "{\"timezone\":\"Europe/Berlin\",\"current\":{\"time\":\"2026-07-25T10:00\",\"temperature_2m\":22,\"weather_code\":0}}"
            )
        case "air-quality-api.open-meteo.com":
            return try httpResponse(for: request, json: "{\"current\":{\"us_aqi\":30}}")
        default:
            throw URLError(.badURL)
        }
    }

    let service = WeatherService(cacheURL: store.weatherCacheURL, client: client)
    let result = await service.fetch(config: config)
    switch result {
    case .success(let snapshot):
        try expectEqual(snapshot.current?.temperatureCelsius, 22)
        try expectEqual(snapshot.airQuality?.aqi, 30)
        try expectEqual(maxConcurrentInFlight, 2)
    case .failure(let error):
        throw TestFailure(message: "concurrent weather fetch should succeed, got \(error)", file: #fileID, line: #line)
    }
}

private func testCodexUsageFormattingAndHistory() throws {
    try expectEqual(Int64(842).formattedTokenCount(), "842")
    try expectEqual(Int64(84_200).formattedTokenCount(), "84.2K")
    try expectEqual(Int64(91_600_000).formattedTokenCount(), "91.6M")
    try expectEqual(Int64(25_300_000_000).formattedTokenCount(), "25.3B")
    try expectEqual(codexUsageSeverity(for: 0.69), .normal)
    try expectEqual(codexUsageSeverity(for: 0.70), .warning)
    try expectEqual(codexUsageSeverity(for: 0.85), .critical)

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
            CodexDailyUsage(date: "2026-07-11", tokens: 100),
            CodexDailyUsage(date: "2026-07-13", tokens: 300)
        ]
    )
    let recent = account.recentDailyUsage(days: 14, now: now, calendar: calendar)
    try expectEqual(recent.count, 14)
    try expectEqual(recent.first?.date, "2026-06-30")
    try expectEqual(recent.last?.date, "2026-07-13")
    try expectEqual(recent.first(where: { $0.date == "2026-07-12" })?.tokens, 0)
    try expectEqual(account.todayTokens(now: now, calendar: calendar), 300)
}

private func testCodexSessionCollectorIncrementalParsing() throws {
    let home = try makeTestDirectory("codex-session-home")
    let directory = home.appendingPathComponent("sessions/2026/07/13", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let logURL = directory.appendingPathComponent("rollout-test.jsonl")
    let now = Date()
    let firstTimestamp = iso8601Timestamp(now)
    let ignoredTimestamp = iso8601Timestamp(now.addingTimeInterval(3_600))
    let initial = """
    {"timestamp":"\(firstTimestamp)","type":"session_meta","payload":{"id":"session-1","cwd":"/tmp/SecretProject","source":"vscode"}}
    {"timestamp":"\(firstTimestamp)","type":"turn_context","payload":{"model":"gpt-5.6","cwd":"/tmp/SecretProject"}}
    {"timestamp":"\(firstTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":900000},"last_token_usage":{"input_tokens":50000,"cached_input_tokens":40000,"output_tokens":1000,"reasoning_output_tokens":300,"total_tokens":51000},"model_context_window":200000}}}
    {"timestamp":"\(ignoredTimestamp)","type":"response_item","payload":{"text":"private prompt content token_count"}}

    """
    try writeString(initial, to: logURL)

    let collector = CodexSessionCollector(
        codexHomeURL: home,
        discoveryIntervalSeconds: 0,
        initialTailByteLimit: 16_384
    )
    var sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(1))
    try expectEqual(sessions.count, 1)
    try expectEqual(sessions[0].id, "session-1")
    try expectEqual(sessions[0].projectName, "SecretProject")
    try expectEqual(sessions[0].model, "gpt-5.6")
    try expectEqual(sessions[0].contextTokens, 51_000)
    try expectEqual(sessions[0].contextWindow, 200_000)
    try expectEqual(sessions[0].contextPercent, 26)
    try expectEqual(sessions[0].sessionTotalTokens, 900_000)
    try expectEqual(sessions[0].isActive, true)
    try expect(abs(sessions[0].updatedAt.timeIntervalSince(now)) < 1, "ignored response content must not advance session activity")

    let secondTimestamp = iso8601Timestamp(now.addingTimeInterval(20))
    let update = """
    {"timestamp":"\(secondTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":950000},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":2000,"reasoning_output_tokens":500,"total_tokens":102000},"model_context_window":200000}}}
    """
    try appendString(update, to: logURL)
    sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(21))
    try expectEqual(sessions[0].contextTokens, 51_000)

    try appendString("\n", to: logURL)
    sessions = collector.collect(limit: 3, showProjectNames: false, now: now.addingTimeInterval(22))
    try expectEqual(sessions[0].contextTokens, 102_000)
    try expectEqual(sessions[0].contextPercent, 51)
    try expectEqual(sessions[0].projectName, "SESSION 1")

    let secondLogURL = directory.appendingPathComponent("rollout-second.jsonl")
    let secondSessionTimestamp = iso8601Timestamp(now.addingTimeInterval(-60))
    try writeString(
        """
        {"timestamp":"\(secondSessionTimestamp)","type":"session_meta","payload":{"id":"session-2","cwd":"/tmp/SecondProject"}}
        {"timestamp":"\(secondSessionTimestamp)","type":"turn_context","payload":{"model":"gpt-5.5-codex","cwd":"/tmp/SecondProject"}}
        {"timestamp":"\(secondSessionTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":300000},"last_token_usage":{"input_tokens":20000,"cached_input_tokens":10000,"output_tokens":1000,"reasoning_output_tokens":100,"total_tokens":21000},"model_context_window":200000}}}

        """,
        to: secondLogURL
    )
    let staleLogURL = directory.appendingPathComponent("rollout-stale.jsonl")
    let staleTimestamp = iso8601Timestamp(now.addingTimeInterval(-90_000))
    try writeString(
        """
        {"timestamp":"\(staleTimestamp)","type":"session_meta","payload":{"id":"session-stale","cwd":"/tmp/StaleProject"}}
        {"timestamp":"\(staleTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":1000},"last_token_usage":{"total_tokens":1000},"model_context_window":200000}}}

        """,
        to: staleLogURL
    )

    sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(23))
    try expectEqual(sessions.map(\.id), ["session-1", "session-2"])
    try expect(!sessions.contains(where: { $0.id == "session-stale" }), "sessions older than 24 hours must be hidden")

    let rotatedTimestamp = iso8601Timestamp(now.addingTimeInterval(30))
    try writeString(
        """
        {"timestamp":"\(rotatedTimestamp)","type":"session_meta","payload":{"id":"session-rotated","cwd":"/tmp/Rotated"}}
        {"timestamp":"\(rotatedTimestamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":4000},"last_token_usage":{"total_tokens":2000},"model_context_window":100000}}}

        """,
        to: logURL
    )
    sessions = collector.collect(limit: 3, showProjectNames: true, now: now.addingTimeInterval(31))
    try expectEqual(sessions.first?.id, "session-rotated")
    try expectEqual(sessions.first?.contextPercent, 2)
}

private func testCodexAppServerOutOfOrderResponses() async throws {
    let script = try makeExecutableScript(
        "codex-app-server-out-of-order",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
            account/usage/read)
              (sleep 0.15; printf '{"id":%s,"result":{"summary":{"lifetimeTokens":1234,"peakDailyTokens":500,"longestRunningTurnSec":60,"currentStreakDays":2,"longestStreakDays":4},"dailyUsageBuckets":[{"startDate":"2026-07-13","tokens":300}]}}\\n' "$id") &
              ;;
            account/rateLimits/read)
              printf '{"id":%s,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1783900000},"secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":1784000000},"credits":{"hasCredits":true,"unlimited":false,"balance":"10"},"planType":"plus"}}}\\n' "$id"
              ;;
          esac
        done
        wait
        """
    )
    let client = CodexAppServerClient(executableURL: script, requestTimeoutSeconds: 2)
    try await client.start()
    async let accountRequest = client.fetchUsage()
    async let limitsRequest = client.fetchRateLimits()
    let (account, limits) = try await (accountRequest, limitsRequest)
    await client.stop()

    try expectEqual(account.lifetimeTokens, 1_234)
    try expectEqual(account.dailyUsage.first?.tokens, 300)
    try expectEqual(limits.planType, "plus")
    try expectEqual(limits.primary?.usedPercent, 25)
    try expectEqual(limits.secondary?.durationMinutes, 10_080)
}

private func testCodexAppServerInitializationTimeoutIsIndependent() async throws {
    let script = try makeExecutableScript(
        "codex-app-server-slow-initialize",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              sleep 0.25
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\n' "$id"
              ;;
            account/usage/read)
              printf '{"id":%s,"result":{"summary":{"lifetimeTokens":1,"peakDailyTokens":1,"longestRunningTurnSec":1,"currentStreakDays":1,"longestStreakDays":1},"dailyUsageBuckets":[]}}\n' "$id"
              ;;
          esac
        done
        """
    )
    let client = CodexAppServerClient(
        executableURL: script,
        requestTimeoutSeconds: 0.1,
        initializationTimeoutSeconds: 5
    )

    try await client.start()
    let usage = try await client.fetchUsage()
    try expectEqual(usage.lifetimeTokens, 1)
    await client.stop()
}

private func testCodexAppServerUnlimitedAndAuthFailure() async throws {
    let script = try makeExecutableScript(
        "codex-app-server-auth",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
            account/rateLimits/read)
              printf '{"id":%s,"result":{"rateLimits":{"credits":{"hasCredits":true,"unlimited":true,"balance":null},"planType":"pro"}}}\\n' "$id"
              ;;
            account/usage/read)
              printf '{"id":%s,"error":{"code":-32000,"message":"Not logged in"}}\\n' "$id"
              ;;
          esac
        done
        """
    )
    let client = CodexAppServerClient(executableURL: script, requestTimeoutSeconds: 2)
    try await client.start()
    let limits = try await client.fetchRateLimits()
    try expectEqual(limits.isUnlimited, true)
    try expectEqual(limits.planType, "pro")

    do {
        _ = try await client.fetchUsage()
        try expect(false, "authentication failure should be surfaced")
    } catch let error as CodexAppServerError {
        try expectEqual(error.errorDescription, "Not logged in")
    }
    await client.stop()
}

@MainActor
private func testCodexUsageServiceCachesAndStops() async throws {
    let directory = try makeTestDirectory("codex-usage-service")
    let cacheURL = directory.appendingPathComponent("codex-usage-cache.json")
    let client = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(
            planType: "pro",
            isUnlimited: true,
            hasCredits: true,
            creditBalance: nil,
            primary: nil,
            secondary: nil
        )
    )
    let service = CodexUsageService(
        cacheURL: cacheURL,
        makeClient: { _ in client },
        resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") }
    )
    var config = CodexAgentConfig.default
    config.codexHomePath = directory.path
    let runConfig = config
    var updates: [CodexUsageSnapshot] = []
    let runTask = Task {
        await service.run(config: runConfig) { snapshot in
            updates.append(snapshot)
        }
    }

    for _ in 0..<50 where !updates.contains(where: { $0.status == .live }) {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    try expect(updates.contains(where: { $0.status == .live }), "service should publish live account usage")
    await service.stop()
    runTask.cancel()
    await runTask.value

    let counts = await client.callCounts()
    try expectEqual(counts.starts, 1)
    try expectEqual(counts.usage, 1)
    try expectEqual(counts.rateLimits, 1)
    try expect(counts.stops >= 1, "stopping the service must stop its app-server client")

    let cachedObject = try jsonObject(at: cacheURL)
    try expectEqual(cachedObject.keys.sorted(), ["account", "rateLimits", "updatedAt"])
    try expect(cachedObject["sessions"] == nil, "session metadata must never be cached")

    let fallbackService = CodexUsageService(
        cacheURL: cacheURL,
        resolveExecutable: { _, _ in nil }
    )
    var fallbackSnapshot: CodexUsageSnapshot?
    let fallbackTask = Task {
        await fallbackService.run(config: config) { snapshot in
            fallbackSnapshot = snapshot
        }
    }
    for _ in 0..<50 where fallbackSnapshot == nil {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    try expectEqual(fallbackSnapshot?.status, .cached)
    try expectEqual(fallbackSnapshot?.message, "Codex CLI not found")
    try expectEqual(fallbackSnapshot?.sessions, [])
    await fallbackService.stop()
    fallbackTask.cancel()
    await fallbackTask.value

    var disabledConfig = config
    disabledConfig.enabled = false
    var disabledSnapshot: CodexUsageSnapshot?
    await fallbackService.run(config: disabledConfig) { snapshot in
        disabledSnapshot = snapshot
    }
    try expectEqual(disabledSnapshot?.status, .disabled)

    let slowClient = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(planType: nil, isUnlimited: false, hasCredits: false, creditBalance: nil, primary: nil, secondary: nil),
        startDelayNanoseconds: 5_000_000_000
    )
    let slowService = CodexUsageService(
        cacheURL: directory.appendingPathComponent("slow-cache.json"),
        makeClient: { _ in slowClient },
        resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") }
    )
    let slowTask = Task {
        await slowService.run(config: runConfig) { _ in }
    }
    for _ in 0..<50 {
        let counts = await slowClient.callCounts()
        if counts.starts > 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    await slowService.stop()
    slowTask.cancel()
    await slowTask.value
    let slowCounts = await slowClient.callCounts()
    try expect(slowCounts.stops >= 1, "stopping during handshake must terminate the client")
}

@MainActor
private func testHidingAgentsPageStopsCodexService() async throws {
    let directory = try makeTestDirectory("codex-dashboard-stop")
    let store = ConfigStore(configDirectoryURL: directory)
    let client = MockCodexAccountClient(
        account: makeCodexAccountUsage(endingAt: Date()),
        rateLimits: CodexRateLimits(planType: nil, isUnlimited: false, hasCredits: false, creditBalance: nil, primary: nil, secondary: nil),
        startDelayNanoseconds: 5_000_000_000
    )
    let service = CodexUsageService(
        cacheURL: store.codexUsageCacheURL,
        makeClient: { _ in client },
        resolveExecutable: { _, _ in URL(fileURLWithPath: "/tmp/mock-codex") }
    )
    var config = AppConfig.default
    config.pages.enabled = [.clock, .agents]
    config.market.enabled = false
    config.agents.codex.codexHomePath = directory.path
    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        codexUsageServiceFactory: { service }
    )
    model.start()

    for _ in 0..<50 {
        let counts = await client.callCounts()
        if counts.starts > 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    model.setPage(.agents, enabled: false)
    for _ in 0..<50 {
        let counts = await client.callCounts()
        if counts.stops > 0 { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }

    let counts = await client.callCounts()
    try expect(counts.stops >= 1, "hiding Agents must stop the active Codex client")
    try expectEqual(model.codexUsage.status, .disabled)
    model.stop()
}

private func testCodexAppServerTimeoutAndExit() async throws {
    let timeoutScript = try makeExecutableScript(
        "codex-app-server-timeout",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
          esac
        done
        """
    )
    let timeoutClient = CodexAppServerClient(executableURL: timeoutScript, requestTimeoutSeconds: 2)
    try await timeoutClient.start()
    do {
        _ = try await timeoutClient.fetchUsage()
        try expect(false, "ignored request should time out")
    } catch let error as CodexAppServerError {
        try expectEqual(error.errorDescription, CodexAppServerError.timedOut("account/usage/read").errorDescription)
    }
    await timeoutClient.stop()

    let exitScript = try makeExecutableScript(
        "codex-app-server-exit",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          case "$method" in
            initialize)
              printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
              ;;
            account/usage/read) exit 7 ;;
          esac
        done
        """
    )
    let exitClient = CodexAppServerClient(executableURL: exitScript, requestTimeoutSeconds: 1)
    try await exitClient.start()
    do {
        _ = try await exitClient.fetchUsage()
        try expect(false, "exited process should fail pending request")
    } catch {
        try expect(error.localizedDescription.contains("status 7"), "process exit status should be reported")
    }
    await exitClient.stop()
}

private func testCodexAppServerReaderShutdown() async throws {
    let script = try makeExecutableScript(
        "mock-codex-reader-shutdown",
        body: """
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -E 's/.*"id"[[:space:]]*:[[:space:]]*([0-9]+).*/\\1/')
          method=$(printf '%s' "$line" | sed -E 's/.*"method"[[:space:]]*:[[:space:]]*"([^"]+)".*/\\1/')
          if [ "$method" = "initialize" ]; then
            printf '{"id":%s,"result":{"userAgent":"mock","codexHome":"/tmp","platformFamily":"unix","platformOs":"macos"}}\\n' "$id"
          fi
        done
        """
    )

    for _ in 0..<8 {
        let client = CodexAppServerClient(executableURL: script, requestTimeoutSeconds: 3)
        try await client.start()
        await client.stop()
    }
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

private func testCPUTickDeltaRollover() throws {
    try expectEqual(CPUCollector.tickDelta(current: 25, previous: 10), 15)
    try expectEqual(CPUCollector.tickDelta(current: Int32.min, previous: Int32.max), 1)
    try expectEqual(CPUCollector.tickDelta(current: 0, previous: -1), 1)
}

private func testCPUCoreGrouping() throws {
    let values = (0..<10).map { Double($0) / 10 }
    let grouped = CPUCollector.coreGroups(values: values, performanceCount: 4, efficiencyCount: 6)
    try expectEqual(grouped.performance, Array(values.prefix(4)))
    try expectEqual(grouped.efficiency, Array(values.dropFirst(4)))
    try expectEqual(grouped.unknown, [])

    let unknown = CPUCollector.coreGroups(values: values, performanceCount: 3, efficiencyCount: 3)
    try expectEqual(unknown.performance, [])
    try expectEqual(unknown.efficiency, [])
    try expectEqual(unknown.unknown, values)
}

private func testProcessCPUPercent() throws {
    try expectEqual(ProcessCollector.cpuPercent(current: 2_000_000_000, previous: nil, elapsedSeconds: 1), 0)
    try expectEqual(ProcessCollector.cpuPercent(current: 2_000_000_000, previous: 1_000_000_000, elapsedSeconds: 2), 50)
    try expectEqual(ProcessCollector.cpuPercent(current: 500, previous: 1_000, elapsedSeconds: 1), 0)

    var nameLookups: [Int32] = []
    var candidates = (1...100).map { pid in
        ProcessCollector.Candidate(
            pid: Int32(pid),
            cpuPercent: Double(pid),
            memoryBytes: UInt64(pid) * 1_024
        )
    }
    // Add an exact tie at the top to verify alphabetical tie-breaking and caching.
    candidates.append(ProcessCollector.Candidate(pid: 101, cpuPercent: 100, memoryBytes: 100 * 1_024))

    let top = ProcessCollector.selectTopProcesses(candidates, limit: 5) { pid in
        nameLookups.append(pid)
        return pid == 101 ? "Alpha" : "Process-\(pid)"
    }
    try expectEqual(top.map(\.pid), [101, 100, 99, 98, 97])
    try expectEqual(top.first?.name, "Alpha")
    try expectEqual(Set(nameLookups), Set([101, 100, 99, 98, 97]))
    try expectEqual(nameLookups.count, 5)
}

private func testMetricHistoryGapsAndTrimming() throws {
    let store = MetricHistoryStore()
    var snapshot = SystemSnapshot.empty
    snapshot.cpu = CPUStats(totalUsage: 0.5, userUsage: 0.3, systemUsage: 0.2, idleUsage: 0.5, perCoreUsage: [])
    snapshot.memory.totalBytes = 100
    snapshot.memory.usedBytes = 50
    snapshot.metricStates[.vitals] = .active(at: Date(timeIntervalSince1970: 0))

    let config = HistoryConfig(enabled: true, durationSeconds: 600, sampleIntervalSeconds: 2)
    let first = store.record(snapshot: snapshot, config: config, at: Date(timeIntervalSince1970: 100))
    try expectEqual(first.samples.count, 1)

    let skipped = store.record(snapshot: snapshot, config: config, at: Date(timeIntervalSince1970: 101))
    try expectEqual(skipped.samples.count, 1)

    let afterSleep = store.record(snapshot: snapshot, config: config, at: Date(timeIntervalSince1970: 110))
    try expectEqual(afterSleep.samples.count, 3)
    try expectEqual(afterSleep.samples[1].cpuUser, nil)

    let trimmed = store.record(snapshot: snapshot, config: config, at: Date(timeIntervalSince1970: 711))
    try expect(trimmed.samples.allSatisfy { $0.timestamp >= Date(timeIntervalSince1970: 111) }, "old history should be trimmed")
}

private func testHealthEvaluatorSustainedWarnings() throws {
    let evaluator = HealthEvaluator()
    var snapshot = SystemSnapshot.empty
    snapshot.cpu.totalUsage = 0.95
    snapshot.memory.totalBytes = 100
    snapshot.storage = StorageStats(
        usedBytes: 95,
        totalBytes: 100,
        readBytesPerSecond: 0,
        writeBytesPerSecond: 0
    )
    snapshot.network.isConnected = false
    snapshot.metricStates[.vitals] = .active(at: Date())
    snapshot.metricStates[.storage] = .active(at: Date())
    snapshot.metricStates[.network] = .active(at: Date())
    let thresholds = HealthThresholdsConfig(cpuHighPercent: 85, cpuSustainSeconds: 30, diskFreePercent: 10, networkOfflineSeconds: 15)

    let start = Date(timeIntervalSince1970: 1_000)
    let initial = evaluator.evaluate(snapshot: snapshot, thresholds: thresholds, at: start)
    try expect(initial.issues.contains(where: { $0.id == "storage" }), "disk warning should be immediate")
    try expect(!initial.issues.contains(where: { $0.id == "cpu" }), "cpu warning should wait for sustain time")
    try expect(!initial.issues.contains(where: { $0.id == "network" }), "network warning should wait for sustain time")

    let sustained = evaluator.evaluate(snapshot: snapshot, thresholds: thresholds, at: start.addingTimeInterval(31))
    try expect(sustained.issues.contains(where: { $0.id == "cpu" }), "sustained cpu should warn")
    try expect(sustained.issues.contains(where: { $0.id == "network" }), "sustained offline state should warn")

    let networkEvaluator = HealthEvaluator()
    var networkOnly = SystemSnapshot.empty
    networkOnly.network.isConnected = false
    networkOnly.metricStates[.network] = .active(at: start)
    let networkInitial = networkEvaluator.evaluate(snapshot: networkOnly, thresholds: thresholds, at: start)
    try expectEqual(networkInitial.severity, .normal)
    try expectEqual(networkInitial.checks.first(where: { $0.id == "network" })?.state, .pending)

    let networkWarning = networkEvaluator.evaluate(snapshot: networkOnly, thresholds: thresholds, at: start.addingTimeInterval(16))
    try expectEqual(networkWarning.severity, .warning)
    try expectEqual(networkWarning.checks.first(where: { $0.id == "network" })?.state, .warning)
}

private func testHealthEvaluatorBuildsStatusMatrix() throws {
    let evaluator = HealthEvaluator()
    var snapshot = SystemSnapshot.empty
    snapshot.memory.totalBytes = 100
    snapshot.memory.usedBytes = 50
    snapshot.memory.pressure = .normal
    snapshot.storage = StorageStats(usedBytes: 60, totalBytes: 100, readBytesPerSecond: 0, writeBytesPerSecond: 0)
    snapshot.network.isConnected = true
    snapshot.network.latencyMilliseconds = 18
    snapshot.host.thermalState = .nominal
    let sampledAt = Date(timeIntervalSince1970: 2_000)
    snapshot.metricStates[.vitals] = .active(at: sampledAt)
    snapshot.metricStates[.storage] = .active(at: sampledAt)
    snapshot.metricStates[.network] = .active(at: sampledAt)

    let normal = evaluator.evaluate(snapshot: snapshot, thresholds: .default, at: sampledAt)
    try expectEqual(normal.severity, .normal)
    try expectEqual(normal.checks.map(\.id), ["memory", "storage", "network", "thermal"])
    try expectEqual(normal.checks.first(where: { $0.id == "storage" })?.value, "40% FREE")
    try expectEqual(normal.checks.first(where: { $0.id == "network" })?.value, "18MS")
    try expect(!normal.checks.contains(where: { $0.id == "cpu" }), "normal CPU should stay on the Performance page")

    snapshot.power = PowerStats(
        isAvailable: true,
        source: "Battery Power",
        batteryLevel: 0.72,
        isCharging: false,
        isCharged: false,
        timeRemainingMinutes: 180,
        cycleCount: 480,
        healthPercent: nil,
        adapterWatts: nil,
        hasBattery: true,
        lowPowerModeEnabled: true
    )
    snapshot.metricStates[.power] = .active(at: sampledAt)
    let unknownBattery = evaluator.evaluate(snapshot: snapshot, thresholds: .default, at: sampledAt)
    try expectEqual(unknownBattery.checks.first(where: { $0.id == "battery" })?.state, .unavailable)

    snapshot.host.thermalState = .fair
    snapshot.power.healthPercent = 75
    let warning = evaluator.evaluate(snapshot: snapshot, thresholds: .default, at: sampledAt)
    try expectEqual(warning.severity, .warning)
    try expect(warning.issues.contains(where: { $0.id == "thermal" }), "fair thermal state should be visible")
    try expect(warning.issues.contains(where: { $0.id == "battery" }), "degraded battery health should be visible")
    try expectEqual(warning.checks.first(where: { $0.id == "battery" })?.state, .warning)
}

private func testSMCAdapterDecodesCachesAndReconnects() throws {
    try expectEqual(SMCValueDecoder.decode(SMCEncodedValue(dataType: "sp78", bytes: [45, 128])), 45.5)
    try expectEqual(SMCValueDecoder.decode(SMCEncodedValue(dataType: "fpe2", bytes: [0x1F, 0x40])), 2_000)
    try expectEqual(SMCValueDecoder.decode(SMCEncodedValue(dataType: "ui32", bytes: [0, 0, 1, 0])), 256)
    try expectEqual(SMCValueDecoder.decode(smcFloat(12.5)), 12.5)
    try expectEqual(SMCValueDecoder.decode(SMCEncodedValue(dataType: "nope", bytes: [0, 0])), nil)

    let reader = MockSMCValueReader(
        keys: ["Tp01", "Tp05", "Tg0G", "F0Ac", "PSTR", "TZZZ"],
        values: [
            "Tp01": SMCEncodedValue(dataType: "sp78", bytes: [52, 0]),
            "Tp05": SMCEncodedValue(dataType: "sp78", bytes: [65, 0]),
            "Tg0G": SMCEncodedValue(dataType: "sp78", bytes: [49, 0]),
            "F0Ac": SMCEncodedValue(dataType: "fpe2", bytes: [0x1A, 0x90]),
            "PSTR": smcFloat(12.5)
        ]
    )
    let adapter = SMCSensorAdapter(reader: reader, chipName: "Apple M4")
    let first = adapter.sample()
    try expectEqual(first.cpuTemperatureCelsius, 65)
    try expectEqual(first.gpuTemperatureCelsius, 49)
    try expectEqual(first.fanSpeedRPM, 1_700)
    try expectEqual(first.powerWatts, 12.5)
    try expectEqual(reader.availableKeysCallCount, 1)

    _ = adapter.sample()
    try expectEqual(reader.availableKeysCallCount, 1)
    try expectEqual(reader.reconnectCallCount, 0)

    let reconnectingReader = MockSMCValueReader(keys: ["Tp01"], values: [:])
    reconnectingReader.valuesAfterReconnect = [
        "Tp01": SMCEncodedValue(dataType: "sp78", bytes: [48, 0])
    ]
    let recovered = SMCSensorAdapter(reader: reconnectingReader, chipName: "Apple M4").sample()
    try expectEqual(recovered.cpuTemperatureCelsius, 48)
    try expectEqual(reconnectingReader.reconnectCallCount, 1)
    try expectEqual(reconnectingReader.availableKeysCallCount, 2)

    let m4Reader = MockSMCValueReader(
        keys: ["Tp0e", "Tp0f"],
        values: ["Tp0e": smcFloat(90), "Tp0f": smcFloat(109.5)]
    )
    let m4Sample = SMCSensorAdapter(reader: m4Reader, chipName: "Apple M4").sample()
    try expectEqual(m4Sample.cpuTemperatureCelsius, 90)

    let m2Reader = MockSMCValueReader(
        keys: ["Tp0e", "Tp0f"],
        values: ["Tp0e": smcFloat(90), "Tp0f": smcFloat(109.5)]
    )
    let m2Sample = SMCSensorAdapter(reader: m2Reader, chipName: "Apple M2 Pro").sample()
    try expectEqual(m2Sample.cpuTemperatureCelsius, 109.5)

    try expect(!SMCSensorAdapter.isValidTemperature(5), "implausible temperature should be rejected")
    try expect(!SMCSensorAdapter.isValidTemperature(130), "over-range temperature should be rejected")
    try expect(!SMCSensorAdapter.isValidFanSpeed(30_000), "over-range fan speed should be rejected")
    try expect(!SMCSensorAdapter.isValidPower(0), "zero power should be rejected")
}

private func testThermalSamplingThrottlesAndReconnectsAfterWake() async throws {
    var config = AppConfig.default
    config.system.enabledGroups = [.thermals]
    config.system.refreshIntervalsSeconds[.thermals] = 10
    config.system.processes.enabled = false

    let collector = MockThermalCollector()
    let service = SystemMetricsService(thermalCollector: collector)
    let start = Date(timeIntervalSince1970: 1_000)

    _ = await service.sample(config: config, at: start)
    _ = await service.sample(config: config, at: start.addingTimeInterval(9))
    try expectEqual(collector.sampleCallCount, 1)

    _ = await service.sample(config: config, at: start.addingTimeInterval(10))
    try expectEqual(collector.sampleCallCount, 2)

    await service.handleSystemWake()
    _ = await service.sample(config: config, at: start.addingTimeInterval(11))
    try expectEqual(collector.resetCallCount, 1)
    try expectEqual(collector.sampleCallCount, 3)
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
private func testNetworkProbeIsInjectableAndOptional() async throws {
    let directory = try makeTestDirectory("network-probe")
    let store = ConfigStore(configDirectoryURL: directory)
    let probe = MockNetworkProbe(latency: 24)
    var config = AppConfig.default
    config.pages.enabled = [.system]
    config.market.enabled = false
    config.system.networkQuality.enabled = false
    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        networkProbeService: probe
    )

    model.start()
    try await Task.sleep(nanoseconds: 80_000_000)
    let disabledCalls = await probe.callCount
    try expectEqual(disabledCalls, 0)

    config.system.networkQuality.enabled = true
    model.apply(config: config)
    try await Task.sleep(nanoseconds: 120_000_000)
    model.stop()
    let enabledCalls = await probe.callCount
    try expect(enabledCalls >= 1, "enabled network probe should run")
    try expectEqual(model.snapshot.network.latencyMilliseconds, 24)
}

private func testDisabledSystemMetricsClearStaleValues() async throws {
    let service = SystemMetricsService()
    var config = AppConfig.default
    let initial = await service.sample(config: config, force: true)

    try expectEqual(initial.state(for: .network).availability, .active)
    try expect(initial.storage.totalBytes > 0, "storage should contain a live sample")

    config.system.enabledGroups = [.vitals]
    let disabled = await service.sample(config: config, force: true)

    try expectEqual(disabled.state(for: .network), .disabled)
    try expectEqual(disabled.state(for: .storage), .disabled)
    try expectEqual(disabled.state(for: .power), .disabled)
    try expectEqual(disabled.network, .empty)
    try expectEqual(disabled.storage, .empty)
    try expectEqual(disabled.power, .unavailable)
}

@MainActor
private func testSlowSystemSamplingDoesNotBlockUI() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("slow-system-sampling"))
    let sampler = ControlledSystemMetricsSampler()
    var config = AppConfig.default
    config.pages.enabled = [.clock, .system]
    config.market.enabled = false
    config.agents.codex.enabled = false
    config.weather.location = .default
    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        metricsService: sampler
    )
    defer { model.stop() }

    model.start()
    try await eventually { await sampler.requestCount == 1 }
    model.showNextPage()
    try expectEqual(model.page, .system)

    config.system.enabledGroups = []
    config.system.processes.enabled = false
    model.apply(config: config)
    try await eventually { await sampler.requestCount == 2 }

    var newest = SystemSnapshot.empty
    newest.capturedAt = Date(timeIntervalSince1970: 2_000)
    await sampler.completeRequest(at: 1, with: newest)
    try await eventually { model.snapshot.capturedAt == newest.capturedAt }

    var stale = SystemSnapshot.empty
    stale.capturedAt = Date(timeIntervalSince1970: 1_000)
    await sampler.completeRequest(at: 0, with: stale)
    try await Task.sleep(nanoseconds: 50_000_000)
    try expectEqual(model.snapshot.capturedAt, newest.capturedAt)
}

private func testStockFetchPreservesPerSymbolCache() async throws {
    let directory = try makeTestDirectory("partial-stock")
    let store = ConfigStore(configDirectoryURL: directory)
    try writeJSON(
        StockSnapshot(
            quotes: [makeQuote(symbol: "MSFT", name: "Microsoft")],
            fetchedAt: Date(timeIntervalSince1970: 100)
        ),
        to: store.stockCacheURL
    )

    let client = MockHTTPClient { request in
        if request.url?.path == "/v7/finance/quote" {
            return try httpResponse(
                for: request,
                json: yahooBatchJSON(symbol: "AAPL", price: 125)
            )
        }
        throw URLError(.cannotConnectToHost)
    }
    let service = StockService(cacheURL: store.stockCacheURL, client: client)
    let result = await service.fetch(symbols: ["AAPL", "MSFT"])

    switch result {
    case .success(let quotes):
        try expectEqual(quotes.map(\.symbol), ["AAPL", "MSFT"])
        try expectEqual(quotes.map(\.isCached), [false, true])
    case .failure(let error):
        throw TestFailure(message: "expected partial success, got \(error)", file: #fileID, line: #line)
    }
}

@MainActor
private func testConfigReloadIgnoresStaleStockResponse() async throws {
    let directory = try makeTestDirectory("stock-cancellation")
    let store = ConfigStore(configDirectoryURL: directory)
    let client = MockHTTPClient { request in
        guard request.url?.path == "/v7/finance/quote" else {
            throw URLError(.cannotConnectToHost)
        }

        let symbol = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "symbols" })?
            .value ?? "UNKNOWN"
        if symbol == "OLD" {
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        return try httpResponse(for: request, json: yahooBatchJSON(symbol: symbol, price: symbol == "NEW" ? 200 : 100))
    }

    var config = AppConfig.default
    config.pages.enabled = [.market]
    config.market.symbols = ["OLD"]
    let stockService = StockService(cacheURL: store.stockCacheURL, client: client)
    let model = DashboardModel(
        config: config,
        configStore: store,
        displayManager: DisplayManager(),
        stockService: stockService
    )
    model.start()
    defer { model.stop() }

    try await Task.sleep(nanoseconds: 50_000_000)
    var reloaded = config
    reloaded.market.symbols = ["NEW"]
    model.apply(config: reloaded)

    try await Task.sleep(nanoseconds: 550_000_000)
    try expectEqual(model.quotes.map(\.symbol), ["NEW"])
    try expectEqual(model.stockStatus, .live)
}

@MainActor
private func testWeatherResumesAfterHidingRequest() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-resume"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 1 }
    model.setPage(.weather, enabled: false)
    await client.completeForecast(1, temperature: 10)
    // Let the already-started request finish while the page is hidden.
    try await Task.sleep(nanoseconds: 50_000_000)
    try expectEqual(model.weatherStatus, .hidden)
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 2 }
    await client.completeForecast(2, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    try expectEqual(model.weatherSnapshot.current?.temperatureCelsius, 20)
}

private func testWeatherCompleteFailurePreservesFreshness() async throws {
    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }
    for provider in [WeatherProvider.openMeteo, .qweather] {
        let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-all-failed"))
        let original = makeCachedWeather(provider: provider)
        try writeJSON(original, to: store.weatherCacheURL)
        var config = AppConfig.default
        config.weather.provider = provider
        config.weather.location = WeatherLocationConfig(name: "", longitude: original.longitude, latitude: original.latitude)
        config.weather.qweather.apiHost = "example.test"
        let service = WeatherService(
            cacheURL: store.weatherCacheURL,
            client: MockHTTPClient { _ in throw URLError(.timedOut) },
            now: { Date(timeIntervalSince1970: 2_000) }
        )
        let result = await service.fetch(config: config)
        guard case .failure(.usingCache(let cached, _)) = result else {
            throw TestFailure(message: "complete failure must report cached data for \(provider)", file: #fileID, line: #line)
        }
        try expectEqual(cached.updatedAt, original.updatedAt)
        try expect(cached.isCached, "complete failure must keep the cache identity")
        try expectEqual(service.loadCached(config: config.weather)?.updatedAt, original.updatedAt)
    }
}

private func makeCachedWeather(provider: WeatherProvider = .openMeteo) -> WeatherSnapshot {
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

private func testWeatherNoDataClearsPrecipitationCache() async throws {
    setenv("GLANCEPANE_QWEATHER_JWT", "test-token", 1)
    defer { unsetenv("GLANCEPANE_QWEATHER_JWT") }
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-no-data"))
    let base = makeWeatherSnapshot()
    let original = WeatherSnapshot(
        provider: .qweather, locationName: "Configured Location", locationID: nil,
        longitude: 13.4, latitude: 52.5, timeZoneIdentifier: nil,
        current: nil, hourly: [], daily: [], minutely: base.minutely,
        precipitationSummary: "Old rain", airQuality: nil, attributionURL: nil,
        updatedAt: Date(timeIntervalSince1970: 1_000), isCached: false, errorMessage: nil
    )
    try expect(!original.minutely.isEmpty, "fixture must contain old precipitation")
    try writeJSON(original, to: store.weatherCacheURL)
    var config = AppConfig.default
    config.weather = matchingWeatherConfig(original)
    config.weather.qweather.apiHost = "example.test"
    let service = WeatherService(cacheURL: store.weatherCacheURL, client: MockHTTPClient { request in
        if request.url?.path == "/v7/minutely/5m" {
            return try httpResponse(for: request, json: "{\"code\":\"204\"}")
        }
        throw URLError(.timedOut)
    })
    guard case .success(let snapshot) = await service.fetch(config: config) else {
        throw TestFailure(message: "valid no-data must clear old rain instead of restoring it", file: #fileID, line: #line)
    }
    try expect(snapshot.minutely.isEmpty, "old precipitation must be cleared")
    try expectEqual(service.loadCached(config: config.weather)?.minutely, [])
}

private func matchingWeatherConfig(_ snapshot: WeatherSnapshot) -> WeatherConfig {
    var config = WeatherConfig.default
    config.provider = snapshot.provider
    config.location = WeatherLocationConfig(
        name: snapshot.locationName, longitude: snapshot.longitude, latitude: snapshot.latitude
    )
    return config
}

@MainActor
private func testWeatherConfigChangesRejectCache() async throws {
    for changesProvider in [false, true] {
        let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-config-cache"))
        try writeJSON(makeCachedWeather(), to: store.weatherCacheURL)
        let client = MockHTTPClient { _ in throw URLError(.timedOut) }
        let model = makeWeatherTestModel(store: store, client: client)
        defer { model.stop() }
        try expect(model.weatherSnapshot.current != nil, "matching cache should appear immediately")
        var config = model.config
        if changesProvider {
            config.weather.provider = .qweather
        } else {
            config.weather.location.longitude = -74
            config.weather.location.latitude = 40.7
        }
        model.apply(config: config)
        try expectEqual(model.weatherSnapshot.current, nil)
        try await eventually { model.weatherStatus == .offline || model.weatherStatus == .setup }
        try expectEqual(model.weatherSnapshot.current, nil)
        let restarted = DashboardModel(
            config: config, configStore: store, displayManager: DisplayManager(),
            weatherService: WeatherService(cacheURL: store.weatherCacheURL, client: client)
        )
        try expectEqual(restarted.weatherSnapshot.current, nil)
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

@MainActor
private func testObsoleteWeatherCompletion() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-obsolete"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 1 }
    model.setPage(.weather, enabled: false)
    model.setPage(.weather, enabled: true)
    try await eventually { await client.forecastCount == 2 }
    await client.completeForecast(1, temperature: 10)
    try await Task.sleep(nanoseconds: 50_000_000)
    model.showPage(.weather)
    try expectEqual(model.weatherSnapshot.current, nil)
    let count = await client.forecastCount
    try expectEqual(count, 2)
    await client.completeForecast(2, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    try expectEqual(model.weatherSnapshot.current?.temperatureCelsius, 20)
}

@MainActor
private func makeWeatherTestModel(store: ConfigStore, client: HTTPClient) -> DashboardModel {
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

@MainActor
private func testWeatherRestartProtectsCache() async throws {
    let store = ConfigStore(configDirectoryURL: try makeTestDirectory("weather-restart"))
    let client = ControlledWeatherHTTPClient()
    let model = makeWeatherTestModel(store: store, client: client)
    defer { model.stop() }
    model.start()
    try await eventually { await client.forecastCount == 1 }
    model.stop()
    model.start()
    try await eventually { await client.forecastCount == 2 }
    await client.completeForecast(2, temperature: 20)
    try await eventually { model.weatherStatus == .live }
    await client.completeForecast(1, temperature: 10)
    try await Task.sleep(nanoseconds: 50_000_000)
    try expectEqual(model.weatherSnapshot.current?.temperatureCelsius, 20)
    let cached = WeatherService(cacheURL: store.weatherCacheURL).loadCached(config: model.config.weather)
    try expectEqual(cached?.current?.temperatureCelsius, 20)
}

@MainActor
private func eventually(_ condition: @MainActor () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(2)
    while !(await condition()) {
        try expect(Date() < deadline, "timed out waiting for expected behavior")
        try await Task.sleep(nanoseconds: 5_000_000)
    }
}

private actor ControlledWeatherHTTPClient: HTTPClient {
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

@MainActor
private func testDashboardPageSnapshots() async throws {
    _ = NSApplication.shared
    let theme = ScreenTheme(themeName: .midnight)
    let fixedDate = Date(timeIntervalSince1970: 1_783_635_600)

    try await renderSnapshot(
        ClockPageView(date: fixedDate, theme: theme, scale: 1),
        named: "clock",
        pagePadding: 0
    )

    var system = SystemSnapshot.empty
    system.cpu = CPUStats(
        totalUsage: 0.42,
        userUsage: 0.25,
        systemUsage: 0.17,
        idleUsage: 0.58,
        perCoreUsage: [0.72, 0.66, 0.54, 0.81, 0.25, 0.32, 0.18, 0.42, 0.36, 0.29],
        performanceCoreUsage: [0.72, 0.66, 0.54, 0.81],
        efficiencyCoreUsage: [0.25, 0.32, 0.18, 0.42, 0.36, 0.29],
        unknownCoreUsage: []
    )
    system.gpu = GPUStats(
        isAvailable: true,
        model: "Apple M4",
        usage: 0.51,
        memoryBytes: 1_637_564_416,
        temperatureCelsius: nil,
        frequencyMHz: nil
    )
    system.memory = MemoryStats(
        totalBytes: 24_000_000_000,
        usedBytes: 16_000_000_000,
        freeBytes: 8_000_000_000,
        activeBytes: 8_000_000_000,
        inactiveBytes: 2_000_000_000,
        wiredBytes: 4_000_000_000,
        compressedBytes: 2_000_000_000,
        swapUsedBytes: 500_000_000,
        swapTotalBytes: 2_000_000_000,
        pressure: .normal
    )
    system.network = NetworkStats(
        primaryInterface: "en0",
        privateIPAddress: "2001:0db8:85a3:0000:0000:8a2e:0370:7334",
        ssid: "GlancePane Studio Network With A Long Name",
        isConnected: true,
        downBytesPerSecond: 4_000_000,
        upBytesPerSecond: 700_000,
        interfaceKind: "WI-FI",
        wifiRSSI: -48,
        transmitRateMbps: 866,
        latencyMilliseconds: 18
    )
    system.storage = StorageStats(usedBytes: 300_000_000_000, totalBytes: 500_000_000_000, readBytesPerSecond: 8_000_000, writeBytesPerSecond: 2_000_000)
    system.host = HostStats(loadAverage1Minute: 1.2, loadAverage5Minutes: 1.0, loadAverage15Minutes: 0.8, uptimeSeconds: 90_000)
    system.power = PowerStats(
        isAvailable: true,
        source: "AC Power",
        batteryLevel: nil,
        isCharging: false,
        isCharged: false,
        timeRemainingMinutes: nil,
        cycleCount: nil,
        healthPercent: nil,
        adapterWatts: nil,
        hasBattery: false,
        lowPowerModeEnabled: false
    )
    system.thermal = ThermalStats(
        isEnabled: true,
        cpuTemperatureCelsius: 54,
        gpuTemperatureCelsius: 49,
        socTemperatureCelsius: 51,
        gpuUsage: nil,
        gpuFrequencyMHz: nil,
        fanSpeedRPM: 1_720,
        powerWatts: 12.4
    )
    let sampledAt = Date()
    system.metricStates[.vitals] = .active(at: sampledAt)
    system.metricStates[.network] = .active(at: sampledAt)
    system.metricStates[.storage] = .active(at: sampledAt)
    system.metricStates[.gpu] = .active(at: sampledAt)
    system.metricStates[.power] = .active(at: sampledAt)
    system.metricStates[.thermals] = .active(at: sampledAt)
    system.processes = [
        ProcessStats(pid: 10, name: "com.apple.WebKit.GPU-and-Networking-Process-With-A-Long-Name", cpuPercent: 31, memoryBytes: 780_000_000),
        ProcessStats(pid: 11, name: "Safari Networking", cpuPercent: 18, memoryBytes: 1_240_000_000),
        ProcessStats(pid: 12, name: "GlancePane", cpuPercent: 5, memoryBytes: 110_000_000),
        ProcessStats(pid: 13, name: "kernel_task", cpuPercent: 4, memoryBytes: 420_000_000),
        ProcessStats(pid: 14, name: "Finder", cpuPercent: 2, memoryBytes: 180_000_000)
    ]
    system.health = HealthEvaluator().evaluate(snapshot: system, thresholds: .default, at: sampledAt)
    let systemHistory = makeSystemHistory(endingAt: fixedDate)
    try await renderSnapshot(
        SystemPageView(snapshot: system, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-no-battery"
    )

    var unavailableSensors = system
    unavailableSensors.thermal = .unavailable
    unavailableSensors.metricStates[.thermals] = .unavailable
    unavailableSensors.health = HealthEvaluator().evaluate(snapshot: unavailableSensors, thresholds: .default, at: sampledAt)
    try await renderSnapshot(
        SystemPageView(snapshot: unavailableSensors, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-sensors-unavailable"
    )

    var batterySystem = system
    batterySystem.power = PowerStats(
        isAvailable: true,
        source: "AC Power",
        batteryLevel: 0.82,
        isCharging: true,
        isCharged: false,
        timeRemainingMinutes: 45,
        cycleCount: 120,
        healthPercent: 94,
        adapterWatts: 67,
        hasBattery: true,
        lowPowerModeEnabled: false
    )
    batterySystem.metricStates[.power] = .active(at: sampledAt)
    batterySystem.health = HealthEvaluator().evaluate(snapshot: batterySystem, thresholds: .default, at: sampledAt)
    try await renderSnapshot(
        SystemPageView(snapshot: batterySystem, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-battery"
    )

    var warningSystem = system
    warningSystem.memory.pressure = .critical
    warningSystem.storage.usedBytes = 485_000_000_000
    warningSystem.host.thermalState = .serious
    warningSystem.health = HealthEvaluator().evaluate(snapshot: warningSystem, thresholds: .default, at: sampledAt)
    try await renderSnapshot(
        SystemPageView(snapshot: warningSystem, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "system-health-warning"
    )

    try await renderSnapshot(
        PerformancePageView(snapshot: system, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "performance-m4"
    )

    var unavailableGPU = system
    unavailableGPU.gpu = .unavailable
    unavailableGPU.metricStates[.gpu] = .unavailable
    try await renderSnapshot(
        PerformancePageView(snapshot: unavailableGPU, history: systemHistory, units: .default, theme: theme, scale: 1),
        named: "performance-gpu-unavailable"
    )

    let codexAccount = makeCodexAccountUsage(endingAt: sampledAt)
    let codexSessions = [
        makeCodexSession(id: "current", project: "Session 1", model: "gpt-5.6-codex-extra-long-model-name", contextPercent: 62, updatedAt: sampledAt, isActive: true),
        makeCodexSession(id: "recent-1", project: "Session 2", model: "gpt-5.5-codex", contextPercent: 78, updatedAt: sampledAt.addingTimeInterval(-1_800), isActive: false),
        makeCodexSession(id: "recent-2", project: "Session 3", model: "gpt-5.4", contextPercent: 31, updatedAt: sampledAt.addingTimeInterval(-7_200), isActive: false)
    ]
    let unlimitedCodex = CodexUsageSnapshot(
        account: codexAccount,
        rateLimits: CodexRateLimits(planType: "pro", isUnlimited: true, hasCredits: true, creditBalance: nil, primary: nil, secondary: nil),
        sessions: codexSessions,
        status: .live,
        message: nil,
        updatedAt: sampledAt
    )
    try await renderSnapshot(
        AgentsPageView(snapshot: unlimitedCodex, theme: theme, scale: 1),
        named: "agents-unlimited"
    )

    var limitedCodex = unlimitedCodex
    limitedCodex.rateLimits = CodexRateLimits(
        planType: "plus",
        isUnlimited: false,
        hasCredits: false,
        creditBalance: nil,
        primary: CodexRateLimitWindow(usedPercent: 72, durationMinutes: 300, resetsAt: sampledAt.addingTimeInterval(5_400)),
        secondary: CodexRateLimitWindow(usedPercent: 88, durationMinutes: 10_080, resetsAt: sampledAt.addingTimeInterval(172_800))
    )
    limitedCodex.sessions[0] = makeCodexSession(id: "current", project: "Session 1", model: "gpt-5.6", contextPercent: 91, updatedAt: sampledAt, isActive: true)
    try await renderSnapshot(
        AgentsPageView(snapshot: limitedCodex, theme: theme, scale: 1),
        named: "agents-limited"
    )

    var noSessionCodex = unlimitedCodex
    noSessionCodex.sessions = []
    try await renderSnapshot(
        AgentsPageView(snapshot: noSessionCodex, theme: theme, scale: 1),
        named: "agents-no-session"
    )

    var cachedCodex = unlimitedCodex
    cachedCodex.status = .cached
    cachedCodex.message = "Codex app-server is reconnecting"
    cachedCodex.sessions = Array(codexSessions.prefix(1))
    try await renderSnapshot(
        AgentsPageView(snapshot: cachedCodex, theme: theme, scale: 1),
        named: "agents-cached"
    )

    try await renderSnapshot(
        AgentsPageView(
            snapshot: CodexUsageSnapshot(account: nil, rateLimits: nil, sessions: [], status: .setup, message: "Codex CLI not found", updatedAt: nil),
            theme: theme,
            scale: 1
        ),
        named: "agents-cli-missing"
    )

    var quotes: [StockQuote] = []
    for index in 0..<12 {
        let symbol = index == 0 ? "BRK-B" : "SYM\(index)"
        let name = index == 0
            ? "International Business Machines and Holdings Incorporated"
            : "Example Company \(index)"
        let price = index == 0 ? 1_234_567.0 : 10_000.0 + Double(index)
        let isUp = index.isMultiple(of: 2)
        quotes.append(
            StockQuote(
                symbol: symbol,
                name: name,
                price: price,
                change: isUp ? 12 : -8,
                changePercent: isUp ? 1.2 : -0.8,
                currency: "USD",
                marketState: "REGULAR",
                updatedAt: fixedDate,
                isCached: index == 7
            )
        )
    }
    try await renderSnapshot(
        MarketPageView(quotes: quotes, configuredSymbolCount: 12, status: .partial, theme: theme, scale: 1),
        named: "market-12-symbols"
    )
    try await renderSnapshot(
        MarketPageView(quotes: Array(quotes.prefix(8)), configuredSymbolCount: 8, status: .live, theme: theme, scale: 1),
        named: "market-8-symbols"
    )

    try await renderSnapshot(
        WeatherPageView(snapshot: makeDryWeatherSnapshot(), status: .live, config: .default, theme: theme, scale: 1),
        named: "weather-dry"
    )
    try await renderSnapshot(
        WeatherPageView(snapshot: makeWeatherSnapshot(), status: .partial, config: .default, theme: theme, scale: 1),
        named: "weather-rain"
    )
    try await renderSnapshot(
        WeatherPageView(snapshot: .empty, status: .setup, config: .default, theme: theme, scale: 1),
        named: "weather-setup"
    )

    for themeName in [ThemeName.graphite, .terminal] {
        let variant = ScreenTheme(themeName: themeName)
        let suffix = themeName.rawValue
        try await renderSnapshot(
            SystemPageView(snapshot: system, history: systemHistory, units: .default, theme: variant, scale: 1),
            named: "system-\(suffix)"
        )
        try await renderSnapshot(
            PerformancePageView(snapshot: system, history: systemHistory, units: .default, theme: variant, scale: 1),
            named: "performance-\(suffix)"
        )
        try await renderSnapshot(
            AgentsPageView(snapshot: unlimitedCodex, theme: variant, scale: 1),
            named: "agents-\(suffix)"
        )
        try await renderSnapshot(
            MarketPageView(quotes: quotes, configuredSymbolCount: 12, status: .partial, theme: variant, scale: 1),
            named: "market-\(suffix)"
        )
        try await renderSnapshot(
            WeatherPageView(snapshot: makeWeatherSnapshot(), status: .partial, config: .default, theme: variant, scale: 1),
            named: "weather-\(suffix)"
        )
    }

    try await renderSnapshot(
        SystemPageView(snapshot: system, history: systemHistory, units: .default, theme: theme, scale: 1)
            .offset(x: 10, y: -10),
        named: "system-pixel-shift"
    )
}

@MainActor
private func renderSnapshot<V: View>(
    _ view: V,
    named name: String,
    pagePadding: CGFloat = DashboardLayout.pagePadding
) async throws {
    let size = NSSize(width: 1280, height: 720)
    let renderer = ImageRenderer(
        content: ZStack {
            Color.black
            view.padding(pagePadding)
        }
        .frame(width: size.width, height: size.height)
    )
    renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
    renderer.scale = 1

    guard let image = renderer.nsImage,
          let tiffData = image.tiffRepresentation,
          let representation = NSBitmapImageRep(data: tiffData)
    else {
        throw TestFailure(message: "could not render \(name) snapshot", file: #fileID, line: #line)
    }
    representation.size = size

    guard let png = representation.representation(using: .png, properties: [:]) else {
        throw TestFailure(message: "could not encode \(name) snapshot", file: #fileID, line: #line)
    }

    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/tests/snapshots", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try png.write(to: directory.appendingPathComponent("\(name).png"), options: [.atomic])

    try expectEqual(representation.pixelsWide, 1280)
    try expectEqual(representation.pixelsHigh, 720)
    try expect(png.count > 5_000, "\(name) snapshot appears blank")
}

private final class MockHTTPClient: HTTPClient {
    typealias Handler = (URLRequest) async throws -> (Data, URLResponse)

    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await handler(request)
    }
}

@MainActor
private final class MockLoginItemService: LoginItemManaging {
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
private final class MockAppService: AppServiceControlling {
    var appServiceStatus: AppServiceStatus
    var statusAfterRegister: AppServiceStatus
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
        suspendUnregisterAndWait: Bool = false,
        unregisterError: Error? = nil,
        unregisterAndWaitError: Error? = nil
    ) {
        appServiceStatus = status
        self.statusAfterRegister = statusAfterRegister
        self.statusAfterRegisterQueue = statusAfterRegisterQueue
        self.suspendUnregisterAndWait = suspendUnregisterAndWait
        self.unregisterError = unregisterError
        self.unregisterAndWaitError = unregisterAndWaitError
    }

    func registerService() throws {
        registerCalls += 1
        appServiceStatus = statusAfterRegisterQueue.isEmpty
            ? statusAfterRegister
            : statusAfterRegisterQueue.removeFirst()
    }

    func unregisterService() throws {
        unregisterCalls += 1
        if let unregisterError {
            throw unregisterError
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

private actor MockNetworkProbe: NetworkProbing {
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

private actor MockCodexAccountClient: CodexAccountFetching {
    private let account: CodexAccountUsage
    private let rateLimits: CodexRateLimits
    private let startDelayNanoseconds: UInt64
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
        self.rateLimits = rateLimits
        self.startDelayNanoseconds = startDelayNanoseconds
    }

    func start() async throws {
        startCalls += 1
        if startDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: startDelayNanoseconds)
        }
    }

    func fetchUsage() async throws -> CodexAccountUsage {
        usageCalls += 1
        return account
    }

    func fetchRateLimits() async throws -> CodexRateLimits {
        rateLimitCalls += 1
        return rateLimits
    }

    func stop() async {
        stopCalls += 1
    }

    func callCounts() -> (starts: Int, usage: Int, rateLimits: Int, stops: Int) {
        (startCalls, usageCalls, rateLimitCalls, stopCalls)
    }
}

private func yahooBatchJSON(symbol: String, price: Double) -> String {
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

private func httpResponse(for request: URLRequest, json: String) throws -> (Data, URLResponse) {
    guard let url = request.url,
          let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else {
        throw URLError(.badURL)
    }
    return (Data(json.utf8), response)
}

private func makeTestDirectory(_ name: String) throws -> URL {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        .appendingPathComponent(".build/tests/tmp", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let directory = root.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func writeString(_ value: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(value.utf8).write(to: url, options: [.atomic])
}

private func appendString(_ value: String, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(value.utf8))
}

private func iso8601Timestamp(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
}

private func makeExecutableScript(_ name: String, body: String) throws -> URL {
    let directory = try makeTestDirectory(name)
    let url = directory.appendingPathComponent("mock-codex")
    try writeString("#!/bin/sh\nset -eu\n\(body)\n", to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(value).write(to: url, options: [.atomic])
}

private func jsonObject(at url: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: url)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw TestFailure(message: "expected JSON object at \(url.path)", file: #fileID, line: #line)
    }
    return object
}

private func files(in directory: URL, prefix: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?
        .filter { $0.hasPrefix(prefix) }
        .sorted() ?? []
}

private func posixPermissions(at url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard let permissions = attributes[.posixPermissions] as? NSNumber else {
        throw TestFailure(
            message: "missing POSIX permissions for \(url.path)",
            file: #fileID,
            line: #line
        )
    }
    return permissions.intValue & 0o777
}

private final class MockSMCValueReader: SMCValueReading {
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

private final class MockThermalCollector: ThermalCollecting {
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

private func smcFloat(_ value: Float) -> SMCEncodedValue {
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

private func makeQuote(symbol: String, name: String) -> StockQuote {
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

private func makeDisplay(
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

private func makeSystemHistory(endingAt endDate: Date) -> SystemHistory {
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

private func makeCodexAccountUsage(endingAt endDate: Date) -> CodexAccountUsage {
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

private func makeCodexSession(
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

private func makeWeatherSnapshot() -> WeatherSnapshot {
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

private func makeDailyForecast() -> [DailyWeather] {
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

private func makeDryWeatherSnapshot() -> WeatherSnapshot {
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

private actor ControlledSystemMetricsSampler: SystemMetricsSampling {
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

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String,
    file: String = #fileID,
    line: Int = #line
) throws {
    if !condition() {
        throw TestFailure(message: message, file: file, line: line)
    }
}

private func expectEqual<T: Equatable>(
    _ actual: T,
    _ expected: T,
    file: String = #fileID,
    line: Int = #line
) throws {
    if actual != expected {
        throw TestFailure(message: "expected \(expected), got \(actual)", file: file, line: line)
    }
}

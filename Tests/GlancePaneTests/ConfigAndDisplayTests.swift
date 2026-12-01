import Darwin
import Foundation
func configAndDisplayTestCases() -> [TestCase] {
    [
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
        TestCase("config defaults to open-meteo provider") {
            try testConfigDefaultsToOpenMeteoProvider()
        },
        TestCase("schema v6 migrates qweather credentials to provider") {
            try testSchemaV6MigratesQWeatherCredentialsToProvider()
        },
        TestCase("secure file store writes atomically with 0600 permissions") {
            try testSecureFileStoreAtomicPermissions()
        },
        TestCase("issue 33: config export supports 214-character and long valid filenames") {
            try testConfigExportSupportsLongValidFilenames()
        },
        TestCase("issue 33: config backups preserve colliding same-second files") {
            try testConfigBackupsPreserveCollidingSameSecondFiles()
        }
    ]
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

private func testSecureFileStoreAtomicPermissions() throws {
    let directory = try makeTestDirectory("secure-store-atomic")
    let targetURL = directory.appendingPathComponent("exported-config.json")
    try SecureFileStore.write(Data("{\"ok\":true}".utf8), to: targetURL, secureParent: false)

    let attrs = try FileManager.default.attributesOfItem(atPath: targetURL.path)
    let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
    try expectEqual(permissions, 0o600)
    try expectEqual(try String(contentsOf: targetURL, encoding: .utf8), "{\"ok\":true}")

    let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    try expectEqual(remaining, ["exported-config.json"])
}

private func testConfigExportSupportsLongValidFilenames() throws {
    let dir = try makeTestDirectory("long-export-name")
    let store = ConfigStore(configDirectoryURL: dir.appendingPathComponent("config-dir", isDirectory: true))
    let exportDir = dir.appendingPathComponent("exports", isDirectory: true)
    try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

    let name214 = String(repeating: "a", count: 209) + ".json"
    try expectEqual(name214.utf8.count, 214)
    let target214 = exportDir.appendingPathComponent(name214)

    try store.export(.default, to: target214)
    try expect(FileManager.default.fileExists(atPath: target214.path), "214-char export should succeed")
    let imported = try store.importConfig(from: target214)
    try expectEqual(imported.schemaVersion, AppConfig.default.schemaVersion)

    let attrs = try FileManager.default.attributesOfItem(atPath: target214.path)
    let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
    try expectEqual(mode & 0o777, 0o600)

    let name240 = String(repeating: "b", count: 235) + ".json"
    let target240 = exportDir.appendingPathComponent(name240)
    try store.export(.default, to: target240)
    try expect(FileManager.default.fileExists(atPath: target240.path), "240-char export should succeed")
}

private func testConfigBackupsPreserveCollidingSameSecondFiles() throws {
    let dir = try makeTestDirectory("backup-collisions")
    let store = ConfigStore(configDirectoryURL: dir)

    // Two invalid configs loaded within the same second must create two distinct backups.
    try SecureFileStore.write(Data("{bad-first".utf8), to: store.configURL)
    _ = store.load()
    try SecureFileStore.write(Data("{bad-second".utf8), to: store.configURL)
    _ = store.load()

    let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    let invalidBackups = names.filter { $0.hasPrefix("config.invalid-") }.sorted()
    try expectEqual(invalidBackups.count, 2)
    let contents = Set(try invalidBackups.map {
        try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)
    })
    try expectEqual(contents, Set(["{bad-first", "{bad-second"]))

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
    try expect(threwEExist, "SecureFileStore.copy must fail with EEXIST instead of overwriting")
    try expectEqual(try String(contentsOf: dst, encoding: .utf8), "original")
}

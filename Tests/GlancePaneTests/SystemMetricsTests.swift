import Darwin
import Foundation
func systemMetricsTestCases() -> [TestCase] {
    [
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
        TestCase("disabled system metrics clear stale values") {
            try await testDisabledSystemMetricsClearStaleValues()
        },
        TestCase("slow system sampling does not block UI and stale samples cannot publish") {
            try await testSlowSystemSamplingDoesNotBlockUI()
        },
        TestCase("process cpu percent converts Apple Silicon Mach timebase") {
            try testProcessCPUPercentAppleSiliconTimebase()
        }
    ]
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

private func testProcessCPUPercentAppleSiliconTimebase() throws {
    // 24 MHz Apple Silicon timebase: 125 / 3 ns per tick -> 24_000_000 ticks = 1.0s CPU time.
    let singleCoreFull = ProcessCollector.cpuPercent(
        current: 24_000_000,
        previous: 0,
        elapsedSeconds: 1.0,
        timebaseNumer: 125,
        timebaseDenom: 3
    )
    try expect(abs(singleCoreFull - 100.0) < 0.001, "24M ticks in 1s at 125/3 timebase must equal 100%, got \(singleCoreFull)")

    let halfCore = ProcessCollector.cpuPercent(
        current: 36_000_000,
        previous: 12_000_000,
        elapsedSeconds: 2.0,
        timebaseNumer: 125,
        timebaseDenom: 3
    )
    try expect(abs(halfCore - 50.0) < 0.001, "24M ticks in 2s at 125/3 timebase must equal 50%, got \(halfCore)")

    let zeroDenom = ProcessCollector.cpuPercent(
        current: 100,
        previous: 0,
        elapsedSeconds: 1.0,
        timebaseNumer: 125,
        timebaseDenom: 0
    )
    try expectEqual(zeroDenom, 0)
}

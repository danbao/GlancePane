import Darwin
import Foundation
import SwiftUI
func networkTestCases() -> [TestCase] {
    [
        TestCase("network probe is injectable and optional") {
            try await testNetworkProbeIsInjectableAndOptional()
        },
        TestCase("network collector byte delta handles 32-bit counter rollover") {
            try testNetworkByteDeltaRollover()
        },
        TestCase("network probe respects immediate Task cancellation") {
            try await testNetworkProbeTaskCancellation()
        },
        TestCase("issue 33: network collector distinguishes counter reset from wrap") {
            try testNetworkCollectorDistinguishesCounterResetFromWrap()
        },
        TestCase("issue 33 follow-up: interface reset with nonzero traffic rebaselines without history spike") {
            try testInterfaceResetWithNonzeroTrafficRebaselinesWithoutHistorySpike()
        },
        TestCase("issue 39: same-index reset with growing packets and generation change stay out of history") {
            try testIssue39SameIndexResetAndGenerationInvalidationStayOutOfHistory()
        }
    ]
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
    try expectEqual(ordinary?.down, 500)
    try expectEqual(ordinary?.up, 150)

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
    try expectEqual(crossing?.down, 350)
    try expectEqual(crossing?.up, 200)

    let resetSample = NetworkCounterSample(
        index: 6,
        generation: 1,
        rxBytes: 250,
        txBytes: 1_200,
        rxPackets: 1_000_005,
        txPackets: 502,
        uptime: 22.0
    )
    try expect(NetworkCollector.rates(from: after32BitBoundary, to: resetSample) == nil, "backward 64-bit byte counter must return nil")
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
    try expectEqual(result, nil)
    try expect(elapsed < 2.0, "cancelled network probe must finish quickly instead of waiting for 10s timeout (took \(elapsed)s)")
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
    try expect(first == nil, "initial baseline sample should return nil rate")

    // Sample 2: counter resets to 0 one second later (must return nil, NOT ~4.24 GB/s).
    let afterReset = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 0, sent: 0, interfaceIndex: 6)],
            capturedAtUptime: 101.0
        )
    )
    try expect(afterReset == nil, "reset to zero must return nil and rebaseline")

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
    try expectEqual(afterBoundary?.down, 2_001)
    try expectEqual(afterBoundary?.up, 400)

    // Reset to zero from a high counter also returns nil.
    let resetFromHigh = NetworkCollector.rates(
        from: NetworkCounterSample(index: 6, generation: 0, rxBytes: 3_500_000_000, txBytes: 0, rxPackets: 100, txPackets: 0, uptime: 10.0),
        to: NetworkCounterSample(index: 6, generation: 0, rxBytes: 0, txBytes: 0, rxPackets: 0, txPackets: 0, uptime: 11.0)
    )
    try expect(resetFromHigh == nil, "reset from high counter to zero must return nil")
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
    try expect(first == nil, "first observation must establish baseline with nil rate")
    _ = recordSample(first, at: 0)

    let afterResetTwoSeconds = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 1_000, sent: 200, interfaceIndex: 6)],
            capturedAtUptime: 102.0
        )
    )
    try expect(afterResetTwoSeconds == nil, "counter drop with fresh nonzero traffic must return nil")
    _ = recordSample(afterResetTwoSeconds, at: 2)

    // Next sample after rebaseline measures normal traffic from 1,000 -> 5,000 over 2 seconds (2,000 B/s).
    let afterRebaseline = collector.sampleSpeed(
        from: NetworkByteSample(
            interface: "en0",
            countersByInterface: ["en0": InterfaceByteCounters(received: 5_000, sent: 1_200, interfaceIndex: 6)],
            capturedAtUptime: 104.0
        )
    )
    try expectEqual(afterRebaseline?.down, 2_000)
    try expectEqual(afterRebaseline?.up, 500)
    let history = recordSample(afterRebaseline, at: 4)
    try expectEqual(history.samples.map(\.networkDownBytesPerSecond), [nil, nil, 2_000])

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
    try expect(recreated == nil, "recreated interface index must return nil and rebaseline")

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
    try expectEqual(afterRecreateIncrement?.down, 2_000)
    try expectEqual(afterRecreateIncrement?.up, 1_000)

    // Live macOS NET_RT_IFLIST2 sampling remains healthy.
    try expect(collector.readInterfaceCountersViaSysctl(matching: nil) != nil, "NET_RT_IFLIST2 sysctl should succeed on macOS")
    _ = collector.sample()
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
    try expect(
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
    try expect(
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
    try expectEqual(boundaryRate?.down, 1_147_483_648.0)
    try expectEqual(boundaryRate?.up, 0.0)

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
    try expect(step0.rate == nil, "baseline observation must return nil")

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
    try expectEqual(step1.rate?.down, 2_000)
    try expectEqual(step1.rate?.up, 500)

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
    try expect(step2.rate == nil, "same-index reset with growing packets must return nil")

    // t = 6: observed lifecycle event bumps generation; all four counters increase, yet interval must return nil
    collector.recordInterfaceLifecycleEvent(for: "en0")
    let bumpedGen = collector.currentGeneration(for: "en0")
    try expect(bumpedGen != initialGen, "lifecycle event must advance collector generation")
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
    try expect(step3.rate == nil, "generation change with same index must return nil even when all counters grow")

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
    try expectEqual(step4.rate?.down, 4_000)
    try expectEqual(step4.rate?.up, 1_000)

    // Verify history omitted all invalid/reset intervals and HistorySparkline scales around 4,000 B/s (not 618 MB/s).
    try expectEqual(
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
    try expect(
        abs(sparkline.resolvedMaximum - (4_000.0 * 1.12)) < 0.001,
        "sparkline must scale to true peak (4480 B/s), got \(sparkline.resolvedMaximum)"
    )
}

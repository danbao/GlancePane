import Foundation

func networkCounterSourceTestCases() -> [TestCase] {
    [
        TestCase("network throughput rebaselines when the counter source changes") {
            try testCounterSourceSwitchRebaselinesThroughput()
        },
        TestCase("network throughput skips a counter-source change with increasing counters") {
            try testCounterSourceSwitchDoesNotDependOnCounterDecrease()
        },
        TestCase("network history preserves a gap from a throttled counter-source change") {
            try testNetworkHistoryPreservesGapFromThrottledCounterSourceChange()
        },
        TestCase("network history avoids duplicate gaps when outages or sleep already break the series") {
            try testNetworkHistoryAvoidsDuplicateGaps()
        }
    ]
}

private func testCounterSourceSwitchRebaselinesThroughput() throws {
    let collector = NetworkCollector()

    _ = collector.sampleSpeed(from: counterSourceSample(
        at: 1, received: 10_000_000_000, sent: 5_000_000_000, source: .routingTable
    ))

    let fallback = collector.sampleSpeed(from: counterSourceSample(
        at: 3, received: 1_410_067_408, sent: 705_033_704, source: .getIfAddrs
    ))
    guard fallback == nil else {
        throw TestFailure(
            message: "a 64-bit to 32-bit counter transition should have no rate",
            file: #fileID, line: #line
        )
    }

    let stableFallback = collector.sampleSpeed(from: counterSourceSample(
        at: 5, received: 1_410_069_408, sent: 705_034_704, source: .getIfAddrs
    ))
    guard stableFallback?.down == 1_000, stableFallback?.up == 500 else {
        throw TestFailure(
            message: "consecutive fallback samples should still produce a rate",
            file: #fileID, line: #line
        )
    }

    let restored = collector.sampleSpeed(from: counterSourceSample(
        at: 7, received: 10_000_006_000, sent: 5_000_003_000, source: .routingTable
    ))
    guard restored == nil else {
        throw TestFailure(
            message: "a 32-bit to 64-bit counter transition should have no rate",
            file: #fileID, line: #line
        )
    }

    let stableRestored = collector.sampleSpeed(from: counterSourceSample(
        at: 9, received: 10_000_008_000, sent: 5_000_004_000, source: .routingTable
    ))
    guard stableRestored?.down == 1_000, stableRestored?.up == 500 else {
        throw TestFailure(
            message: "consecutive restored 64-bit samples should recover the true rate",
            file: #fileID, line: #line
        )
    }
}

private func testCounterSourceSwitchDoesNotDependOnCounterDecrease() throws {
    let collector = NetworkCollector()
    _ = collector.sampleSpeed(from: counterSourceSample(
        at: 1, received: 10_000, sent: 5_000, source: .routingTable
    ))
    let fallback = collector.sampleSpeed(from: counterSourceSample(
        at: 3, received: 12_000, sent: 6_000, source: .getIfAddrs
    ))
    guard fallback == nil else {
        throw TestFailure(
            message: "source changes should rebaseline even when raw counters increase",
            file: #fileID, line: #line
        )
    }
}

private func testNetworkHistoryPreservesGapFromThrottledCounterSourceChange() throws {
    let collector = NetworkCollector()
    let store = MetricHistoryStore()
    let config = HistoryConfig(enabled: true, durationSeconds: 600, sampleIntervalSeconds: 2)
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func feed(
        at offset: TimeInterval,
        received: UInt64,
        sent: UInt64,
        source: NetworkByteSample.CounterSource,
        cpuUser: Double
    ) -> ((down: Double, up: Double)?, SystemHistory) {
        let timestamp = baseDate.addingTimeInterval(offset)
        let speed = collector.sampleSpeed(from: counterSourceSample(
            at: offset + 100,
            received: received,
            sent: sent,
            source: source
        ))
        var snapshot = SystemSnapshot.empty
        snapshot.capturedAt = timestamp
        snapshot.metricStates[.vitals] = .active(at: timestamp)
        snapshot.metricStates[.network] = .active(at: timestamp)
        snapshot.cpu.userUsage = cpuUser
        snapshot.network.downBytesPerSecond = speed?.down ?? 0
        snapshot.network.upBytesPerSecond = speed?.up ?? 0
        snapshot.network.hasRateSample = speed != nil
        let history = store.record(snapshot: snapshot, config: config, at: timestamp)
        return (speed, history)
    }

    // 1-second network ticks with 2-second history sampling:
    // t=0 baseline (recorded), t=1 valid (throttled), t=2 valid (recorded).
    let (speed0, _) = feed(at: 0, received: 10_000_000_000, sent: 5_000_000_000, source: .routingTable, cpuUser: 0.25)
    guard speed0 == nil else {
        throw TestFailure(message: "initial baseline should have nil rate", file: #fileID, line: #line)
    }
    _ = feed(at: 1, received: 10_000_001_000, sent: 5_000_000_500, source: .routingTable, cpuUser: 0.28)
    let (speed2, _) = feed(at: 2, received: 10_000_002_000, sent: 5_000_001_000, source: .routingTable, cpuUser: 0.30)
    guard speed2?.down == 1_000, speed2?.up == 500 else {
        throw TestFailure(message: "steady routingTable sample at t=2 should report 1000/500 B/s", file: #fileID, line: #line)
    }

    // t=3 switches counter source (throttled by 2s history interval, produces one-sample nil).
    let (speed3, _) = feed(at: 3, received: 1_410_067_408, sent: 705_033_704, source: .getIfAddrs, cpuUser: 0.35)
    guard speed3 == nil else {
        throw TestFailure(message: "source change at t=3 should return nil rate", file: #fileID, line: #line)
    }

    // t=4 recovers valid rate on the fallback source; history must keep a nil break between t=2 and t=4.
    let (speed4, history) = feed(at: 4, received: 1_410_068_908, sent: 705_034_304, source: .getIfAddrs, cpuUser: 0.40)
    guard speed4?.down == 1_500, speed4?.up == 600 else {
        throw TestFailure(message: "recovered sample at t=4 should report 1500/600 B/s", file: #fileID, line: #line)
    }

    let downSeries = history.samples.map(\.networkDownBytesPerSecond)
    let upSeries = history.samples.map(\.networkUpBytesPerSecond)
    let cpuSeries = history.samples.map(\.cpuUser)
    let timestamps = history.samples.map(\.timestamp)

    guard downSeries == [nil, 1_000, nil, 1_500] else {
        throw TestFailure(message: "expected network down history [nil, 1000, nil, 1500], got \(downSeries)", file: #fileID, line: #line)
    }
    guard upSeries == [nil, 500, nil, 600] else {
        throw TestFailure(message: "expected network up history [nil, 500, nil, 600], got \(upSeries)", file: #fileID, line: #line)
    }
    guard cpuSeries == [0.25, 0.30, 0.35, 0.40] else {
        throw TestFailure(message: "network gap must not interrupt CPU history, got \(cpuSeries)", file: #fileID, line: #line)
    }
    guard timestamps == [
        baseDate.addingTimeInterval(0),
        baseDate.addingTimeInterval(2),
        baseDate.addingTimeInterval(3),
        baseDate.addingTimeInterval(4)
    ] else {
        throw TestFailure(message: "expected strictly increasing timestamps [0, 2, 3, 4], got \(timestamps)", file: #fileID, line: #line)
    }
}

private func testNetworkHistoryAvoidsDuplicateGaps() throws {
    let config = HistoryConfig(enabled: true, durationSeconds: 600, sampleIntervalSeconds: 2)
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func makeSnapshot(at offset: TimeInterval, down: Double?) -> (Date, SystemSnapshot) {
        let timestamp = baseDate.addingTimeInterval(offset)
        var snapshot = SystemSnapshot.empty
        snapshot.capturedAt = timestamp
        snapshot.metricStates[.network] = .active(at: timestamp)
        snapshot.network.downBytesPerSecond = down ?? 0
        snapshot.network.upBytesPerSecond = down ?? 0
        snapshot.network.hasRateSample = down != nil
        return (timestamp, snapshot)
    }

    // Subcase A: outage spans both a throttled tick (t=1) and the next history tick (t=2).
    do {
        let store = MetricHistoryStore()
        let (t0, s0) = makeSnapshot(at: 0, down: 1_000)
        _ = store.record(snapshot: s0, config: config, at: t0)
        let (t1, s1) = makeSnapshot(at: 1, down: nil)
        _ = store.record(snapshot: s1, config: config, at: t1)
        let (t2, s2) = makeSnapshot(at: 2, down: nil)
        let atOutage = store.record(snapshot: s2, config: config, at: t2)
        guard atOutage.samples.map(\.networkDownBytesPerSecond) == [1_000, nil] else {
            throw TestFailure(
                message: "continuing outage at t=2 should not insert a duplicate gap, got \(atOutage.samples.map(\.networkDownBytesPerSecond))",
                file: #fileID, line: #line
            )
        }
        let (t4, s4) = makeSnapshot(at: 4, down: 1_500)
        let recovered = store.record(snapshot: s4, config: config, at: t4)
        guard recovered.samples.map(\.networkDownBytesPerSecond) == [1_000, nil, 1_500] else {
            throw TestFailure(
                message: "expected [1000, nil, 1500] after multi-second outage, got \(recovered.samples.map(\.networkDownBytesPerSecond))",
                file: #fileID, line: #line
            )
        }
    }

    // Subcase B: sleep gap (> 2.5 * interval) already inserts a full gap and clears pending network gap.
    do {
        let store = MetricHistoryStore()
        let (t0, s0) = makeSnapshot(at: 0, down: 1_000)
        _ = store.record(snapshot: s0, config: config, at: t0)
        let (t1, s1) = makeSnapshot(at: 1, down: nil)
        _ = store.record(snapshot: s1, config: config, at: t1)
        let (t10, s10) = makeSnapshot(at: 10, down: 1_500)
        let afterSleep = store.record(snapshot: s10, config: config, at: t10)
        guard afterSleep.samples.map(\.networkDownBytesPerSecond) == [1_000, nil, 1_500] else {
            throw TestFailure(
                message: "sleep gap must not duplicate a pending network gap, got \(afterSleep.samples.map(\.networkDownBytesPerSecond))",
                file: #fileID, line: #line
            )
        }
    }

    // Subcase C: same-timestamp gap (elapsed == 0) adjusts timestamp strictly between neighbors.
    do {
        let store = MetricHistoryStore()
        let (t0, s0) = makeSnapshot(at: 0, down: 1_000)
        _ = store.record(snapshot: s0, config: config, at: t0)
        let (t0Gap, s0Gap) = makeSnapshot(at: 0, down: nil)
        _ = store.record(snapshot: s0Gap, config: config, at: t0Gap)
        let (t2, s2) = makeSnapshot(at: 2, down: 1_500)
        let history = store.record(snapshot: s2, config: config, at: t2)
        guard history.samples.map(\.networkDownBytesPerSecond) == [1_000, nil, 1_500] else {
            throw TestFailure(
                message: "same-timestamp gap should still separate valid rates, got \(history.samples.map(\.networkDownBytesPerSecond))",
                file: #fileID, line: #line
            )
        }
        guard history.samples[0].timestamp < history.samples[1].timestamp,
              history.samples[1].timestamp < history.samples[2].timestamp else {
            throw TestFailure(
                message: "adjusted gap timestamp must stay strictly monotonic: \(history.samples.map(\.timestamp))",
                file: #fileID, line: #line
            )
        }
    }
}

private func counterSourceSample(
    at uptime: TimeInterval,
    received: UInt64,
    sent: UInt64,
    source: NetworkByteSample.CounterSource
) -> NetworkByteSample {
    NetworkByteSample(
        interface: "fixture0",
        countersByInterface: [
            "fixture0": InterfaceByteCounters(received: received, sent: sent, interfaceIndex: 7)
        ],
        capturedAtUptime: uptime,
        counterSource: source
    )
}

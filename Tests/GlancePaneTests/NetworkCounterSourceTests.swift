import Foundation

func networkCounterSourceTestCases() -> [TestCase] {
    [
        TestCase("network throughput rebaselines when the counter source changes") {
            try testCounterSourceSwitchRebaselinesThroughput()
        },
        TestCase("network throughput skips a counter-source change with increasing counters") {
            try testCounterSourceSwitchDoesNotDependOnCounterDecrease()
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

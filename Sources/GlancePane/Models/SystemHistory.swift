import Foundation

struct SystemHistory: Equatable {
    var samples: [SystemHistorySample]
    var windowSeconds: TimeInterval

    static let empty = SystemHistory(samples: [], windowSeconds: HistoryConfig.default.durationSeconds)
}

struct SystemHistorySample: Equatable, Identifiable {
    var timestamp: Date
    var cpuUser: Double?
    var cpuSystem: Double?
    var memoryUsage: Double?
    var gpuUsage: Double?
    var networkDownBytesPerSecond: Double?
    var networkUpBytesPerSecond: Double?
    var storageReadBytesPerSecond: Double?
    var storageWriteBytesPerSecond: Double?
    var temperatureCelsius: Double? = nil
    var powerWatts: Double? = nil

    var id: Date { timestamp }

    var hasNetworkRate: Bool {
        networkDownBytesPerSecond != nil || networkUpBytesPerSecond != nil
    }

    static func gap(at timestamp: Date) -> SystemHistorySample {
        SystemHistorySample(
            timestamp: timestamp,
            cpuUser: nil,
            cpuSystem: nil,
            memoryUsage: nil,
            gpuUsage: nil,
            networkDownBytesPerSecond: nil,
            networkUpBytesPerSecond: nil,
            storageReadBytesPerSecond: nil,
            storageWriteBytesPerSecond: nil,
            temperatureCelsius: nil,
            powerWatts: nil
        )
    }
}

final class MetricHistoryStore {
    private var samples: [SystemHistorySample] = []
    private var lastSampleDate: Date?
    private var earliestTimestamp: Date?
    private var pendingNetworkGapSample: SystemHistorySample?

    func record(snapshot: SystemSnapshot, config: HistoryConfig, at now: Date = Date()) -> SystemHistory {
        let config = config.normalized()
        guard config.enabled else {
            reset()
            return SystemHistory(samples: [], windowSeconds: config.durationSeconds)
        }

        let nextSample = makeSample(from: snapshot, at: now)

        if let lastSampleDate {
            let elapsed = now.timeIntervalSince(lastSampleDate)
            if elapsed >= 0, elapsed < config.sampleIntervalSeconds {
                if !nextSample.hasNetworkRate,
                   samples.last?.hasNetworkRate == true,
                   pendingNetworkGapSample == nil {
                    pendingNetworkGapSample = nextSample
                }
                return current(windowSeconds: config.durationSeconds, now: now)
            }
            if elapsed > config.sampleIntervalSeconds * 2.5 {
                let gapTimestamp = lastSampleDate.addingTimeInterval(config.sampleIntervalSeconds)
                appendSample(.gap(at: gapTimestamp))
                pendingNetworkGapSample = nil
            } else if elapsed >= config.sampleIntervalSeconds {
                if let pendingGap = pendingNetworkGapSample {
                    pendingNetworkGapSample = nil
                    if samples.last?.hasNetworkRate == true, nextSample.hasNetworkRate {
                        var adjustedGap = pendingGap
                        if adjustedGap.timestamp <= lastSampleDate || adjustedGap.timestamp >= now {
                            adjustedGap.timestamp = lastSampleDate.addingTimeInterval(elapsed / 2)
                        }
                        appendSample(adjustedGap)
                    }
                }
            } else {
                pendingNetworkGapSample = nil
            }
        } else {
            pendingNetworkGapSample = nil
        }

        appendSample(nextSample)
        lastSampleDate = now
        trim(windowSeconds: config.durationSeconds, now: now)
        return SystemHistory(samples: samples, windowSeconds: config.durationSeconds)
    }

    func reset() {
        samples.removeAll(keepingCapacity: true)
        lastSampleDate = nil
        earliestTimestamp = nil
        pendingNetworkGapSample = nil
    }

    private func makeSample(from snapshot: SystemSnapshot, at timestamp: Date) -> SystemHistorySample {
        SystemHistorySample(
            timestamp: timestamp,
            cpuUser: snapshot.state(for: .vitals).isActive ? snapshot.cpu.userUsage : nil,
            cpuSystem: snapshot.state(for: .vitals).isActive ? snapshot.cpu.systemUsage : nil,
            memoryUsage: snapshot.state(for: .vitals).isActive ? snapshot.memory.usage : nil,
            gpuUsage: snapshot.state(for: .gpu).isActive ? snapshot.gpu.usage : nil,
            networkDownBytesPerSecond: (snapshot.state(for: .network).isActive && snapshot.network.hasRateSample) ? snapshot.network.downBytesPerSecond : nil,
            networkUpBytesPerSecond: (snapshot.state(for: .network).isActive && snapshot.network.hasRateSample) ? snapshot.network.upBytesPerSecond : nil,
            storageReadBytesPerSecond: snapshot.state(for: .storage).isActive ? snapshot.storage.readBytesPerSecond : nil,
            storageWriteBytesPerSecond: snapshot.state(for: .storage).isActive ? snapshot.storage.writeBytesPerSecond : nil,
            temperatureCelsius: snapshot.state(for: .thermals).isActive ? snapshot.thermal.primaryTemperatureCelsius : nil,
            powerWatts: snapshot.state(for: .thermals).isActive ? snapshot.thermal.powerWatts : nil
        )
    }

    private func appendSample(_ sample: SystemHistorySample) {
        samples.append(sample)
        if let earliest = earliestTimestamp {
            if sample.timestamp < earliest {
                earliestTimestamp = sample.timestamp
            }
        } else {
            earliestTimestamp = sample.timestamp
        }
    }

    private func current(windowSeconds: TimeInterval, now: Date) -> SystemHistory {
        trim(windowSeconds: windowSeconds, now: now)
        return SystemHistory(samples: samples, windowSeconds: windowSeconds)
    }

    private func trim(windowSeconds: TimeInterval, now: Date) {
        guard let earliest = earliestTimestamp else { return }
        let cutoff = now.addingTimeInterval(-windowSeconds)
        guard earliest < cutoff else { return }
        samples.removeAll { $0.timestamp < cutoff }
        earliestTimestamp = samples.map(\.timestamp).min()
    }
}

import Foundation
import Network

protocol NetworkProbing {
    func measureLatency(host: String, port: UInt16, timeoutSeconds: TimeInterval) async -> Double?
}

final class NetworkProbeService: NetworkProbing {
    private let queue = DispatchQueue(label: "dev.danbao.glancepane.network-probe", qos: .utility)

    func measureLatency(host: String, port: UInt16, timeoutSeconds: TimeInterval) async -> Double? {
        guard !Task.isCancelled, let endpointPort = NWEndpoint.Port(rawValue: port) else { return nil }

        let attempt = NetworkProbeAttempt(
            host: NWEndpoint.Host(host),
            port: endpointPort,
            timeoutSeconds: timeoutSeconds,
            queue: queue
        )

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                attempt.start(continuation: continuation)
            }
        } onCancel: {
            attempt.cancel()
        }
    }
}

private final class NetworkProbeAttempt: @unchecked Sendable {
    private let queue: DispatchQueue
    private let connection: NWConnection
    private let timeoutSeconds: TimeInterval
    private let startedAt = DispatchTime.now()
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Double?, Never>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var completed = false

    init(
        host: NWEndpoint.Host,
        port: NWEndpoint.Port,
        timeoutSeconds: TimeInterval,
        queue: DispatchQueue
    ) {
        self.queue = queue
        connection = NWConnection(host: host, port: port, using: .tcp)
        self.timeoutSeconds = max(0.5, timeoutSeconds)
    }

    func start(continuation: CheckedContinuation<Double?, Never>) {
        lock.lock()
        if completed || Task.isCancelled {
            completed = true
            lock.unlock()
            connection.cancel()
            continuation.resume(returning: nil)
            return
        }
        self.continuation = continuation
        let workItem = DispatchWorkItem { [weak self] in
            self?.finish(nil)
        }
        timeoutWorkItem = workItem
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let elapsed = DispatchTime.now().uptimeNanoseconds - self.startedAt.uptimeNanoseconds
                self.finish(Double(elapsed) / 1_000_000)
            case .failed, .cancelled:
                self.finish(nil)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: workItem)
    }

    func cancel() {
        finish(nil)
    }

    private func finish(_ latencyMilliseconds: Double?) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        let workItem = timeoutWorkItem
        timeoutWorkItem = nil
        lock.unlock()

        workItem?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        continuation?.resume(returning: latencyMilliseconds)
    }
}

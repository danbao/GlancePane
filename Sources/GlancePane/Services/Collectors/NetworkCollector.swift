import CoreWLAN
import Darwin
import Foundation
import Network
import SystemConfiguration

final class NetworkCollector {
    private var previousSample: NetworkByteSample?
    private let pathMonitor: NWPathMonitor
    private let pathQueue = DispatchQueue(label: "dev.danbao.glancepane.network-path")
    private let dynamicStore: SCDynamicStore? = SCDynamicStoreCreate(
        nil,
        "dev.danbao.glancepane.network" as CFString,
        nil,
        nil
    )
    private let pathLock = NSLock()
    private var pathIsSatisfied: Bool?
    private var pathInterfaceName: String?
    private var pathInterfaceKind: String?

    init(pathMonitor: NWPathMonitor = NWPathMonitor()) {
        self.pathMonitor = pathMonitor
        pathMonitor.pathUpdateHandler = { [weak self] path in
            self?.updatePath(path)
        }
        pathMonitor.start(queue: pathQueue)
    }

    deinit {
        pathMonitor.cancel()
    }

    func sample() -> NetworkStats {
        let path = pathSnapshot()
        let primary = dynamicPrimaryInterface() ?? path.interfaceName
        let interfaceSample = sampleInterface(primary)
        let ip = interfaceSample.ipAddress
        let bytes = sampleSpeed(from: interfaceSample.bytes)
        let wifi = wifiDetails(for: primary)

        return NetworkStats(
            primaryInterface: primary,
            privateIPAddress: ip,
            ssid: wifi.ssid,
            isConnected: path.isSatisfied ?? (primary != nil && ip != nil),
            downBytesPerSecond: bytes.down,
            upBytesPerSecond: bytes.up,
            interfaceKind: path.interfaceKind ?? (wifi.isWiFi ? "WI-FI" : primary == nil ? nil : "ETHERNET"),
            wifiRSSI: wifi.rssi,
            transmitRateMbps: wifi.transmitRate
        )
    }

    static func byteDelta(
        current: UInt32,
        previous: UInt32,
        elapsed: TimeInterval = 1,
        currentPackets: UInt32? = nil,
        previousPackets: UInt32? = nil
    ) -> UInt64 {
        if current >= previous {
            return UInt64(current - previous)
        }

        guard elapsed.isFinite, elapsed > 0 else { return 0 }
        let wrapped = UInt64(current &- previous)
        let headroom = UInt64(UInt32.max - previous) + 1

        if let currentPackets, let previousPackets {
            let packetDelta: UInt64
            if currentPackets >= previousPackets {
                packetDelta = UInt64(currentPackets - previousPackets)
            } else {
                // Packet counter also dropped. Only treat as a simultaneous 32-bit packet wrap
                // when previousPackets was plausibly close to UInt32.max for this interval.
                let wrappedPackets = UInt64(currentPackets &- previousPackets)
                let maxPlausiblePackets = UInt64(
                    min(Double(Int32.max), max(1_000.0, 2_000_000.0 * elapsed))
                )
                guard wrappedPackets <= maxPlausiblePackets else {
                    return 0
                }
                packetDelta = wrappedPackets
            }

            // A genuine byte rollover requires observed packets and a physically plausible
            // upper bound per packet (64 KiB max LRO/jumbo segment + 1 KiB kernel alignment slack).
            guard packetDelta > 0 else { return 0 }
            let allowedBytesFromPackets: UInt64
            let (scaled, mulOverflow) = packetDelta.multipliedReportingOverflow(by: 65_536)
            if mulOverflow {
                allowedBytesFromPackets = UInt64.max
            } else {
                let (withSlack, addOverflow) = scaled.addingReportingOverflow(1_024)
                allowedBytesFromPackets = addOverflow ? UInt64.max : withSlack
            }
            guard wrapped <= allowedBytesFromPackets else {
                return 0
            }

            let maxCorroboratedBytesPerSecond = 1_250_000_000.0 // 10 Gbps ceiling
            let elapsedBudget = min(Double(Int32.max), maxCorroboratedBytesPerSecond * elapsed)
            guard wrapped <= UInt64(max(0, elapsedBudget)) else {
                return 0
            }
            return wrapped
        }

        // Without packet-counter corroboration, apply conservative wrap bounds so an interface
        // reset with fresh nonzero traffic (e.g. 3.2 GB -> 1 KB) cannot masquerade as a wrap.
        let maxUncorroboratedBytesPerSecond = 125_000_000.0 // 1 Gbps ceiling
        let maxUncorroboratedWindow = 256_000_000.0 // 256 MB ceiling across long gaps
        let elapsedBudget = min(maxUncorroboratedWindow, maxUncorroboratedBytesPerSecond * elapsed)
        guard wrapped <= UInt64(max(0, elapsedBudget)) else {
            return 0
        }
        if headroom > 1_048_576 && UInt64(current) < headroom / 100 {
            return 0
        }
        return wrapped
    }

    private func updatePath(_ path: NWPath) {
        let activeInterfaces = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
        let preferred = activeInterfaces.sorted { interfacePriority($0.type) < interfacePriority($1.type) }.first

        pathLock.lock()
        pathIsSatisfied = path.status == .satisfied
        pathInterfaceName = preferred?.name
        pathInterfaceKind = preferred.map { interfaceKind($0.type) }
        pathLock.unlock()
    }

    private func pathSnapshot() -> (isSatisfied: Bool?, interfaceName: String?, interfaceKind: String?) {
        pathLock.lock()
        defer { pathLock.unlock() }
        return (pathIsSatisfied, pathInterfaceName, pathInterfaceKind)
    }

    private func interfacePriority(_ type: NWInterface.InterfaceType) -> Int {
        switch type {
        case .wiredEthernet: return 0
        case .wifi: return 1
        case .cellular: return 2
        case .other: return 3
        case .loopback: return 4
        @unknown default: return 5
        }
    }

    private func interfaceKind(_ type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wiredEthernet: return "ETHERNET"
        case .wifi: return "WI-FI"
        case .cellular: return "CELLULAR"
        case .loopback: return "LOOPBACK"
        case .other: return "OTHER"
        @unknown default: return "OTHER"
        }
    }

    private func dynamicPrimaryInterface() -> String? {
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let global = SCDynamicStoreCopyValue(dynamicStore, key as CFString) as? [String: Any],
               let primary = global["PrimaryInterface"] as? String,
               !primary.isEmpty {
                return primary
            }
        }
        return nil
    }

    private func wifiDetails(for interface: String?) -> (ssid: String?, rssi: Int?, transmitRate: Double?, isWiFi: Bool) {
        let client = CWWiFiClient.shared()
        let wifiInterface = interface.flatMap { client.interface(withName: $0) } ?? client.interface()
        guard let wifiInterface, wifiInterface.powerOn() else {
            return (nil, nil, nil, false)
        }
        let matchesPrimary = interface == nil || wifiInterface.interfaceName == interface
        guard matchesPrimary else {
            return (nil, nil, nil, false)
        }
        let rssi = wifiInterface.rssiValue()
        let transmitRate = wifiInterface.transmitRate()
        return (
            wifiInterface.ssid(),
            rssi == 0 ? nil : rssi,
            transmitRate > 0 ? transmitRate : nil,
            true
        )
    }

    func sampleSpeed(from current: NetworkByteSample) -> (down: Double, up: Double) {
        defer { previousSample = current }

        guard let previousSample,
              previousSample.interface == current.interface
        else {
            return (0, 0)
        }

        let elapsed = current.capturedAtUptime - previousSample.capturedAtUptime
        guard elapsed > 0 else {
            return (0, 0)
        }

        var downDelta: UInt64 = 0
        var upDelta: UInt64 = 0
        for (name, counts) in current.countersByInterface {
            guard let previousCounts = previousSample.countersByInterface[name] else { continue }
            if let currentIndex = counts.interfaceIndex,
               let previousIndex = previousCounts.interfaceIndex,
               currentIndex != previousIndex {
                continue
            }

            var interfaceDownDelta = Self.byteDelta(
                current: counts.received,
                previous: previousCounts.received,
                elapsed: elapsed,
                currentPackets: counts.receivedPackets,
                previousPackets: previousCounts.receivedPackets
            )
            var interfaceUpDelta = Self.byteDelta(
                current: counts.sent,
                previous: previousCounts.sent,
                elapsed: elapsed,
                currentPackets: counts.sentPackets,
                previousPackets: previousCounts.sentPackets
            )

            let downReset = counts.received < previousCounts.received && interfaceDownDelta == 0
            let upReset = counts.sent < previousCounts.sent && interfaceUpDelta == 0
            if downReset && counts.sent < previousCounts.sent {
                interfaceUpDelta = 0
            }
            if upReset && counts.received < previousCounts.received {
                interfaceDownDelta = 0
            }

            downDelta &+= interfaceDownDelta
            upDelta &+= interfaceUpDelta
        }

        return (Double(downDelta) / elapsed, Double(upDelta) / elapsed)
    }

    private func sampleInterface(_ interface: String?) -> (ipAddress: String?, bytes: NetworkByteSample) {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        var counters: [String: InterfaceByteCounters] = [:]
        let capturedAtUptime = ProcessInfo.processInfo.systemUptime

        guard getifaddrs(&addresses) == 0, let addresses else {
            return (
                nil,
                NetworkByteSample(
                    interface: interface,
                    countersByInterface: [:],
                    capturedAtUptime: capturedAtUptime
                )
            )
        }
        defer { freeifaddrs(addresses) }

        var firstIPv4: String?
        var firstIPv6: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = addresses

        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let item = current.pointee
            guard let name = item.ifa_name, let address = item.ifa_addr else {
                continue
            }

            let interfaceName = String(cString: name)
            if let interface, interfaceName != interface {
                continue
            }

            let family = address.pointee.sa_family
            if family == UInt8(AF_LINK), let data = item.ifa_data {
                let flags = Int32(item.ifa_flags)
                guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else {
                    continue
                }
                let networkData = data.assumingMemoryBound(to: if_data.self).pointee
                let interfaceIndex = Self.linkInterfaceIndex(from: address)
                if var existing = counters[interfaceName] {
                    existing.received &+= networkData.ifi_ibytes
                    existing.sent &+= networkData.ifi_obytes
                    existing.receivedPackets = (existing.receivedPackets ?? 0) &+ networkData.ifi_ipackets
                    existing.sentPackets = (existing.sentPackets ?? 0) &+ networkData.ifi_opackets
                    if existing.interfaceIndex == nil {
                        existing.interfaceIndex = interfaceIndex
                    }
                    counters[interfaceName] = existing
                } else {
                    counters[interfaceName] = InterfaceByteCounters(
                        received: networkData.ifi_ibytes,
                        sent: networkData.ifi_obytes,
                        interfaceIndex: interfaceIndex,
                        receivedPackets: networkData.ifi_ipackets,
                        sentPackets: networkData.ifi_opackets
                    )
                }
            } else if interface != nil && (family == UInt8(AF_INET) || family == UInt8(AF_INET6)) {
                if family == UInt8(AF_INET), firstIPv4 != nil {
                    continue
                }
                if family == UInt8(AF_INET6), (firstIPv4 != nil || firstIPv6 != nil) {
                    continue
                }

                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    address,
                    socklen_t(address.pointee.sa_len),
                    &host,
                    socklen_t(host.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                guard result == 0 else { continue }
                let value = String(cString: host)
                if family == UInt8(AF_INET) {
                    if !value.hasPrefix("169.254.") {
                        firstIPv4 = value
                    }
                } else if !value.hasPrefix("fe80:") && value != "::1" {
                    firstIPv6 = value
                }
            }
        }

        return (
            firstIPv4 ?? firstIPv6,
            NetworkByteSample(
                interface: interface,
                countersByInterface: counters,
                capturedAtUptime: capturedAtUptime
            )
        )
    }

    private static func linkInterfaceIndex(from address: UnsafePointer<sockaddr>) -> UInt16? {
        guard let indexOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_index),
              Int(address.pointee.sa_len) >= indexOffset + MemoryLayout<UInt16>.size else {
            return nil
        }
        let index = UnsafeRawPointer(address).loadUnaligned(
            fromByteOffset: indexOffset,
            as: UInt16.self
        )
        return index == 0 ? nil : index
    }
}

struct InterfaceByteCounters {
    var received: UInt32
    var sent: UInt32
    var interfaceIndex: UInt16?
    var receivedPackets: UInt32?
    var sentPackets: UInt32?

    init(
        received: UInt32,
        sent: UInt32,
        interfaceIndex: UInt16? = nil,
        receivedPackets: UInt32? = nil,
        sentPackets: UInt32? = nil
    ) {
        self.received = received
        self.sent = sent
        self.interfaceIndex = interfaceIndex
        self.receivedPackets = receivedPackets
        self.sentPackets = sentPackets
    }
}

struct NetworkByteSample {
    let interface: String?
    let countersByInterface: [String: InterfaceByteCounters]
    let capturedAtUptime: TimeInterval
}

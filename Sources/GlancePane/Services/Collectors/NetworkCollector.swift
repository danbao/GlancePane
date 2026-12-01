import CoreWLAN
import Darwin
import Foundation
import Network
import SystemConfiguration

final class NetworkCollector {
    private struct ObservedInterfaceState: Equatable {
        let index: UInt16
        let isRunning: Bool
    }

    private struct RawInterfaceCounters {
        let index: UInt16
        let isRunning: Bool
        let received: UInt64
        let sent: UInt64
        let receivedPackets: UInt64
        let sentPackets: UInt64
    }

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

    private let lifecycleLock = NSLock()
    private var globalGeneration: UInt64 = 0
    private var interfaceGenerations: [String: UInt64] = [:]
    private var lastObservedPathInterfaces: [String: Int] = [:]
    private var lastObservedPathSatisfied: Bool?
    private var lastObservedActiveInterfaces: [String: ObservedInterfaceState] = [:]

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
        let rates = sampleSpeed(from: interfaceSample.bytes)
        let wifi = wifiDetails(for: primary)

        return NetworkStats(
            primaryInterface: primary,
            privateIPAddress: ip,
            ssid: wifi.ssid,
            isConnected: path.isSatisfied ?? (primary != nil && ip != nil),
            downBytesPerSecond: rates?.down ?? 0,
            upBytesPerSecond: rates?.up ?? 0,
            hasRateSample: rates != nil,
            interfaceKind: path.interfaceKind ?? (wifi.isWiFi ? "WI-FI" : primary == nil ? nil : "ETHERNET"),
            wifiRSSI: wifi.rssi,
            transmitRateMbps: wifi.transmitRate
        )
    }

    static func rates(
        from previous: NetworkCounterSample?,
        to current: NetworkCounterSample
    ) -> (down: Double, up: Double)? {
        guard let previous,
              current.index == previous.index,
              current.generation == previous.generation,
              current.rxBytes >= previous.rxBytes,
              current.txBytes >= previous.txBytes,
              current.rxPackets >= previous.rxPackets,
              current.txPackets >= previous.txPackets else {
            return nil
        }

        let seconds = current.uptime - previous.uptime
        guard seconds.isFinite, seconds > 0 else { return nil }

        return (
            Double(current.rxBytes - previous.rxBytes) / seconds,
            Double(current.txBytes - previous.txBytes) / seconds
        )
    }

    func recordInterfaceLifecycleEvent(for interfaceName: String? = nil) {
        lifecycleLock.lock()
        if let interfaceName {
            interfaceGenerations[interfaceName, default: 0] &+= 1
        } else {
            globalGeneration &+= 1
        }
        lifecycleLock.unlock()
    }

    func currentGeneration(for interfaceName: String) -> UInt64 {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        return globalGeneration &+ interfaceGenerations[interfaceName, default: 0]
    }

    private func updatePath(_ path: NWPath) {
        let activeInterfaces = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
        let preferred = activeInterfaces.sorted { interfacePriority($0.type) < interfacePriority($1.type) }.first
        let satisfied = path.status == .satisfied

        var currentPathInterfaces: [String: Int] = [:]
        for interface in path.availableInterfaces where currentPathInterfaces[interface.name] == nil {
            currentPathInterfaces[interface.name] = interface.index
        }

        lifecycleLock.lock()
        if let previousSatisfied = lastObservedPathSatisfied, previousSatisfied != satisfied {
            globalGeneration &+= 1
        }
        if !lastObservedPathInterfaces.isEmpty {
            for (name, previousIndex) in lastObservedPathInterfaces where currentPathInterfaces[name] != previousIndex {
                interfaceGenerations[name, default: 0] &+= 1
            }
            for name in currentPathInterfaces.keys where lastObservedPathInterfaces[name] == nil {
                interfaceGenerations[name, default: 0] &+= 1
            }
        }
        lastObservedPathInterfaces = currentPathInterfaces
        lastObservedPathSatisfied = satisfied
        lifecycleLock.unlock()

        pathLock.lock()
        pathIsSatisfied = satisfied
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

    func sampleSpeed(from current: NetworkByteSample) -> (down: Double, up: Double)? {
        defer { previousSample = current }

        guard let previousSample,
              previousSample.interface == current.interface,
              previousSample.counterSource == current.counterSource,
              !current.countersByInterface.isEmpty
        else {
            return nil
        }

        var downTotal = 0.0
        var upTotal = 0.0
        var matchedCount = 0

        for (name, counts) in current.countersByInterface {
            guard let previousCounts = previousSample.countersByInterface[name] else {
                continue
            }
            let previousCounter = NetworkCounterSample(
                index: previousCounts.interfaceIndex,
                generation: previousCounts.generation,
                rxBytes: previousCounts.received,
                txBytes: previousCounts.sent,
                rxPackets: previousCounts.receivedPackets,
                txPackets: previousCounts.sentPackets,
                uptime: previousSample.capturedAtUptime
            )
            let currentCounter = NetworkCounterSample(
                index: counts.interfaceIndex,
                generation: counts.generation,
                rxBytes: counts.received,
                txBytes: counts.sent,
                rxPackets: counts.receivedPackets,
                txPackets: counts.sentPackets,
                uptime: current.capturedAtUptime
            )
            guard let rate = Self.rates(from: previousCounter, to: currentCounter) else {
                return nil
            }
            downTotal += rate.down
            upTotal += rate.up
            matchedCount += 1
        }

        guard matchedCount > 0 else {
            return nil
        }
        return (downTotal, upTotal)
    }

    private func sampleInterface(_ interface: String?) -> (ipAddress: String?, bytes: NetworkByteSample) {
        let capturedAtUptime = ProcessInfo.processInfo.systemUptime
        if let counters = readInterfaceCountersViaSysctl(matching: interface) {
            let ip = interface.flatMap { ipAddress(for: $0) }
            return (
                ip,
                NetworkByteSample(
                    interface: interface,
                    countersByInterface: counters,
                    capturedAtUptime: capturedAtUptime
                )
            )
        }
        return sampleInterfaceViaGetIfAddrs(interface, capturedAtUptime: capturedAtUptime)
    }

    func readInterfaceCountersViaSysctl(matching targetInterface: String?) -> [String: InterfaceByteCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var buffer: [UInt8] = []
        var populatedLength = 0

        for _ in 0..<3 {
            var requiredLength = 0
            guard sysctl(&mib, u_int(mib.count), nil, &requiredLength, nil, 0) == 0 else {
                return nil
            }
            guard requiredLength > 0 else {
                return targetInterface == nil ? [:] : nil
            }
            let allocatedLength = requiredLength + 1_024
            buffer = [UInt8](repeating: 0, count: allocatedLength)
            var actualLength = allocatedLength
            if sysctl(&mib, u_int(mib.count), &buffer, &actualLength, nil, 0) == 0 {
                populatedLength = min(actualLength, allocatedLength)
                break
            }
            if errno != ENOMEM {
                return nil
            }
        }

        guard populatedLength > 0 else { return nil }

        return buffer.withUnsafeBytes { raw in
            decodeInterfaceCounters(
                from: UnsafeRawBufferPointer(rebasing: raw[..<populatedLength]),
                matching: targetInterface
            )
        }
    }

    func decodeInterfaceCounters(
        from raw: UnsafeRawBufferPointer,
        matching targetInterface: String?
    ) -> [String: InterfaceByteCounters]? {
        var observedAll: [String: RawInterfaceCounters] = [:]
        let info2HeaderSize = MemoryLayout<if_msghdr2>.size
        // Routing message types all start with a UInt16 length, version, and type.
        let commonHeaderSize = 4
        var offset = 0
        while offset < raw.count {
            let remaining = raw.count - offset
            guard remaining >= commonHeaderSize else { return nil }

            let msgLen = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            let version = raw[offset + 2]
            let type = raw[offset + 3]
            guard msgLen >= commonHeaderSize,
                  msgLen <= remaining,
                  version == UInt8(RTM_VERSION) else { return nil }
            defer { offset += msgLen }

            guard type == UInt8(RTM_IFINFO2) else { continue }
            guard msgLen >= info2HeaderSize else { return nil }

            let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
            let flags = message.ifm_flags
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }

            guard let interfaceName = Self.interfaceName(
                fromMessageBuffer: raw,
                messageOffset: offset,
                messageLength: msgLen,
                message: message
            ) else {
                continue
            }

            observedAll[interfaceName] = RawInterfaceCounters(
                index: message.ifm_index,
                isRunning: (flags & IFF_RUNNING) != 0,
                received: message.ifm_data.ifi_ibytes,
                sent: message.ifm_data.ifi_obytes,
                receivedPackets: message.ifm_data.ifi_ipackets,
                sentPackets: message.ifm_data.ifi_opackets
            )
        }

        if let targetInterface, observedAll[targetInterface] == nil { return nil }
        return attachGenerations(from: observedAll, matching: targetInterface)
    }

    private func attachGenerations(
        from observedAll: [String: RawInterfaceCounters],
        matching targetInterface: String?
    ) -> [String: InterfaceByteCounters] {
        var generationsByName: [String: UInt64] = [:]
        let currentStates = observedAll.mapValues {
            ObservedInterfaceState(index: $0.index, isRunning: $0.isRunning)
        }

        lifecycleLock.lock()
        if !lastObservedActiveInterfaces.isEmpty {
            for (name, previousState) in lastObservedActiveInterfaces where currentStates[name] != previousState {
                interfaceGenerations[name, default: 0] &+= 1
            }
            for name in currentStates.keys where lastObservedActiveInterfaces[name] == nil {
                interfaceGenerations[name, default: 0] &+= 1
            }
        }
        lastObservedActiveInterfaces = currentStates
        for name in observedAll.keys {
            generationsByName[name] = globalGeneration &+ interfaceGenerations[name, default: 0]
        }
        lifecycleLock.unlock()

        var counters: [String: InterfaceByteCounters] = [:]
        for (name, raw) in observedAll {
            if let targetInterface, name != targetInterface {
                continue
            }
            counters[name] = InterfaceByteCounters(
                received: raw.received,
                sent: raw.sent,
                interfaceIndex: raw.index,
                generation: generationsByName[name] ?? 0,
                receivedPackets: raw.receivedPackets,
                sentPackets: raw.sentPackets
            )
        }
        return counters
    }

    private func ipAddress(for interface: String) -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let addresses else {
            return nil
        }
        defer { freeifaddrs(addresses) }

        var firstIPv4: String?
        var firstIPv6: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = addresses

        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }

            let item = current.pointee
            guard let name = item.ifa_name,
                  String(cString: name) == interface,
                  let address = item.ifa_addr else {
                continue
            }

            let family = address.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else {
                continue
            }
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

        return firstIPv4 ?? firstIPv6
    }

    private func sampleInterfaceViaGetIfAddrs(
        _ interface: String?,
        capturedAtUptime: TimeInterval
    ) -> (ipAddress: String?, bytes: NetworkByteSample) {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        var observedAll: [String: RawInterfaceCounters] = [:]

        guard getifaddrs(&addresses) == 0, let addresses else {
            return (
                nil,
                NetworkByteSample(
                    interface: interface,
                    countersByInterface: [:],
                    capturedAtUptime: capturedAtUptime,
                    counterSource: .getIfAddrs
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
            let family = address.pointee.sa_family
            if family == UInt8(AF_LINK), let data = item.ifa_data {
                let flags = Int32(item.ifa_flags)
                guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else {
                    continue
                }
                let networkData = data.assumingMemoryBound(to: if_data.self).pointee
                let interfaceIndex = Self.linkInterfaceIndex(from: address) ?? 0
                let isRunning = (flags & IFF_RUNNING) != 0
                if let existing = observedAll[interfaceName] {
                    observedAll[interfaceName] = RawInterfaceCounters(
                        index: existing.index == 0 ? interfaceIndex : existing.index,
                        isRunning: existing.isRunning || isRunning,
                        received: existing.received &+ UInt64(networkData.ifi_ibytes),
                        sent: existing.sent &+ UInt64(networkData.ifi_obytes),
                        receivedPackets: existing.receivedPackets &+ UInt64(networkData.ifi_ipackets),
                        sentPackets: existing.sentPackets &+ UInt64(networkData.ifi_opackets)
                    )
                } else {
                    observedAll[interfaceName] = RawInterfaceCounters(
                        index: interfaceIndex,
                        isRunning: isRunning,
                        received: UInt64(networkData.ifi_ibytes),
                        sent: UInt64(networkData.ifi_obytes),
                        receivedPackets: UInt64(networkData.ifi_ipackets),
                        sentPackets: UInt64(networkData.ifi_opackets)
                    )
                }
            } else if let interface,
                      interfaceName == interface,
                      (family == UInt8(AF_INET) || family == UInt8(AF_INET6)) {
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

        let counters = attachGenerations(from: observedAll, matching: interface)
        return (
            firstIPv4 ?? firstIPv6,
            NetworkByteSample(
                interface: interface,
                countersByInterface: counters,
                capturedAtUptime: capturedAtUptime,
                counterSource: .getIfAddrs
            )
        )
    }

    private static func interfaceName(
        fromMessageBuffer raw: UnsafeRawBufferPointer,
        messageOffset: Int,
        messageLength: Int,
        message: if_msghdr2
    ) -> String? {
        let info2HeaderSize = MemoryLayout<if_msghdr2>.size
        if (message.ifm_addrs & RTA_IFP) != 0,
           let familyOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_family),
           let nlenOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_nlen),
           let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) {
            let sdlOffset = messageOffset + info2HeaderSize
            let messageEnd = messageOffset + messageLength
            if sdlOffset + dataOffset <= messageEnd {
                let sdlLen = Int(raw.loadUnaligned(fromByteOffset: sdlOffset, as: UInt8.self))
                let sdlFamily = raw.loadUnaligned(fromByteOffset: sdlOffset + familyOffset, as: UInt8.self)
                let sdlNameLen = Int(raw.loadUnaligned(fromByteOffset: sdlOffset + nlenOffset, as: UInt8.self))
                let nameStart = sdlOffset + dataOffset
                let nameEnd = nameStart + sdlNameLen
                if sdlFamily == UInt8(AF_LINK),
                   sdlNameLen > 0,
                   dataOffset + sdlNameLen <= sdlLen,
                   nameEnd <= messageEnd {
                    let name = String(decoding: raw[nameStart..<nameEnd], as: UTF8.self)
                    if !name.isEmpty {
                        return name
                    }
                }
            }
        }

        var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ) + 1)
        guard if_indextoname(UInt32(message.ifm_index), &nameBuffer) != nil else {
            return nil
        }
        let name = String(cString: nameBuffer)
        return name.isEmpty ? nil : name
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

struct NetworkCounterSample: Equatable {
    let index: UInt16
    let generation: UInt64
    let rxBytes: UInt64
    let txBytes: UInt64
    let rxPackets: UInt64
    let txPackets: UInt64
    let uptime: TimeInterval
}

struct InterfaceByteCounters: Equatable {
    var received: UInt64
    var sent: UInt64
    var interfaceIndex: UInt16
    var generation: UInt64
    var receivedPackets: UInt64
    var sentPackets: UInt64

    init(
        received: UInt64,
        sent: UInt64,
        interfaceIndex: UInt16 = 0,
        generation: UInt64 = 0,
        receivedPackets: UInt64 = 0,
        sentPackets: UInt64 = 0
    ) {
        self.received = received
        self.sent = sent
        self.interfaceIndex = interfaceIndex
        self.generation = generation
        self.receivedPackets = receivedPackets
        self.sentPackets = sentPackets
    }
}

struct NetworkByteSample: Equatable {
    enum CounterSource: Equatable {
        case routingTable
        case getIfAddrs
    }

    let interface: String?
    let countersByInterface: [String: InterfaceByteCounters]
    let capturedAtUptime: TimeInterval
    let counterSource: CounterSource

    init(
        interface: String?,
        countersByInterface: [String: InterfaceByteCounters],
        capturedAtUptime: TimeInterval,
        counterSource: CounterSource = .routingTable
    ) {
        self.interface = interface
        self.countersByInterface = countersByInterface
        self.capturedAtUptime = capturedAtUptime
        self.counterSource = counterSource
    }
}

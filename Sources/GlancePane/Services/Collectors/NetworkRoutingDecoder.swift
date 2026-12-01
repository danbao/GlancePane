import Darwin
import Foundation

struct RawInterfaceCounters {
    let index: UInt16
    let isRunning: Bool
    let received: UInt64
    let sent: UInt64
    let receivedPackets: UInt64
    let sentPackets: UInt64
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

struct PreferredInterfaceAddress: Equatable {
    private(set) var ipv4: String?
    private(set) var ipv6: String?

    var resolved: String? { ipv4 ?? ipv6 }

    mutating func consider(address: UnsafePointer<sockaddr>) {
        let family = address.pointee.sa_family
        guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else {
            return
        }
        if family == UInt8(AF_INET), ipv4 != nil {
            return
        }
        if family == UInt8(AF_INET6), (ipv4 != nil || ipv6 != nil) {
            return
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
        guard result == 0 else { return }
        considerNumericAddress(String(cString: host), family: family)
    }

    mutating func considerNumericAddress(_ value: String, family: UInt8) {
        if family == UInt8(AF_INET) {
            guard ipv4 == nil, !value.hasPrefix("169.254.") else { return }
            ipv4 = value
        } else if family == UInt8(AF_INET6) {
            guard ipv4 == nil, ipv6 == nil, !value.hasPrefix("fe80:"), value != "::1" else { return }
            ipv6 = value
        }
    }
}

enum NetworkRoutingDecoder {
    static func decodeInterfaceCounters(
        from raw: UnsafeRawBufferPointer,
        matching targetInterface: String?
    ) -> [String: RawInterfaceCounters]? {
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

            guard let interfaceName = interfaceName(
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
        return observedAll
    }

    static func linkInterfaceIndex(from address: UnsafePointer<sockaddr>) -> UInt16? {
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
}

import Darwin
import Foundation

func networkRoutingMessageTestCases() -> [TestCase] {
    [
        TestCase("network observes interfaces after short route address messages") {
            let collector = NetworkCollector()
            let messages = routingInterface("lo0", index: 1, flags: IFF_UP | IFF_LOOPBACK)
                + routingAddress()
                + routingInterface("fixture0", index: 7, flags: IFF_UP | IFF_RUNNING)
            let counters = messages.withUnsafeBytes {
                collector.decodeInterfaceCounters(from: $0, matching: "fixture0")
            }
            guard let target = counters?["fixture0"],
                  target.received == 5_494_967_296,
                  target.receivedPackets == 3_630_000 else {
                throw TestFailure(message: "The target interface after the address record must retain its 64-bit counters", file: #fileID, line: #line)
            }
        },
        TestCase("network requests fallback for a truncated route message stream") {
            let collector = NetworkCollector()
            let messages = routingInterface("fixture0", index: 7, flags: IFF_UP | IFF_RUNNING)
                + routingAddress().dropLast()
            let counters = messages.withUnsafeBytes {
                collector.decodeInterfaceCounters(from: $0, matching: "fixture0")
            }
            guard counters == nil else {
                throw TestFailure(message: "A truncated stream must not be published as a complete sample", file: #fileID, line: #line)
            }
        },
        TestCase("network requests fallback when the selected interface is missing") {
            let collector = NetworkCollector()
            let messages = routingInterface("fixture0", index: 7, flags: IFF_UP | IFF_RUNNING)
            let counters = messages.withUnsafeBytes {
                collector.decodeInterfaceCounters(from: $0, matching: "fixture1")
            }
            guard counters == nil else {
                throw TestFailure(message: "Missing selected interface must allow the alternate reader", file: #fileID, line: #line)
            }
        },
        TestCase("network address selector prefers non-link-local IPv4 over IPv6") {
            try testPreferredInterfaceAddressSelection()
        }
    ]
}

private func testPreferredInterfaceAddressSelection() throws {
    var preferred = PreferredInterfaceAddress()
    preferred.considerNumericAddress("169.254.1.2", family: UInt8(AF_INET))
    preferred.considerNumericAddress("fe80::1", family: UInt8(AF_INET6))
    preferred.considerNumericAddress("::1", family: UInt8(AF_INET6))
    guard preferred.resolved == nil else {
        throw TestFailure(message: "Link-local and loopback addresses must be ignored", file: #fileID, line: #line)
    }

    preferred.considerNumericAddress("2001:db8::42", family: UInt8(AF_INET6))
    guard preferred.resolved == "2001:db8::42" else {
        throw TestFailure(message: "Expected global IPv6 fallback when no IPv4 exists", file: #fileID, line: #line)
    }

    preferred.considerNumericAddress("198.51.100.42", family: UInt8(AF_INET))
    preferred.considerNumericAddress("203.0.113.10", family: UInt8(AF_INET))
    guard preferred.resolved == "198.51.100.42" else {
        throw TestFailure(message: "Expected first non-link-local IPv4 to take precedence", file: #fileID, line: #line)
    }
}

private func routingInterface(_ name: String, index: UInt16, flags: Int32) -> Data {
    let addressSize = MemoryLayout<sockaddr_dl>.size
    var header = if_msghdr2()
    header.ifm_msglen = UInt16(MemoryLayout<if_msghdr2>.size + addressSize)
    header.ifm_version = UInt8(RTM_VERSION)
    header.ifm_type = UInt8(RTM_IFINFO2)
    header.ifm_addrs = RTA_IFP
    header.ifm_flags = flags
    header.ifm_index = index
    header.ifm_data.ifi_ibytes = 5_494_967_296
    header.ifm_data.ifi_ipackets = 3_630_000

    var address = sockaddr_dl()
    address.sdl_len = UInt8(addressSize)
    address.sdl_family = UInt8(AF_LINK)
    address.sdl_index = index
    address.sdl_nlen = UInt8(name.utf8.count)
    withUnsafeMutableBytes(of: &address.sdl_data) { bytes in
        for (index, byte) in name.utf8.enumerated() {
            bytes[index] = byte
        }
    }

    return withUnsafeBytes(of: header) { Data($0) }
        + withUnsafeBytes(of: address) { Data($0) }
}

private func routingAddress() -> Data {
    // The routing table interleaves interface messages and shorter IPv4 address messages.
    var header = ifa_msghdr()
    header.ifam_msglen = 60
    header.ifam_version = UInt8(RTM_VERSION)
    header.ifam_type = UInt8(RTM_NEWADDR)
    return withUnsafeBytes(of: header) { Data($0) }
        + Data(repeating: 0, count: Int(header.ifam_msglen) - MemoryLayout<ifa_msghdr>.size)
}

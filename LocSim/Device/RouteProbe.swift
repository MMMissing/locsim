import Darwin
import LocSimCore

/// Where the system would send traffic for an address. Nothing is sent.
enum RouteProbe {
    /// The IPv4 address the system picks to reach `address`, or nil without a route. Connecting a
    /// UDP socket only chooses the route and the local address.
    static func localAddress(toward address: String) -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var remote = sockaddr_in()
        remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = UInt16(9).bigEndian
        guard inet_pton(AF_INET, address, &remote.sin_addr) == 1 else { return nil }
        let connected = withUnsafePointer(to: &remote) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }

        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard named == 0, local.sin_family == sa_family_t(AF_INET) else { return nil }
        return LoopbackRoute.text(networkOrder: local.sin_addr.s_addr)
    }

    /// The IPv4 addresses of all interfaces.
    static func interfaceAddresses() -> [InterfaceAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: [InterfaceAddress] = []
        var next = list
        while let entry = next {
            next = entry.pointee.ifa_next
            guard let name = entry.pointee.ifa_name, let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let ipv4 = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            result.append(InterfaceAddress(
                name: String(cString: name),
                address: LoopbackRoute.text(networkOrder: ipv4),
                isUp: entry.pointee.ifa_flags & UInt32(IFF_UP) != 0))
        }
        return result
    }
}

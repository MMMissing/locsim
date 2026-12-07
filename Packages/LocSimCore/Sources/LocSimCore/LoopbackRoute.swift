import Foundation

/// An IPv4 address of a network interface.
public struct InterfaceAddress: Equatable, Sendable {
    public let name: String
    public let address: String
    public let isUp: Bool

    public init(name: String, address: String, isUp: Bool) {
        self.name = name
        self.address = address
        self.isUp = isUp
    }
}

/// What carries traffic to `TunnelAddress.peer`. StosVPN and LocalDevVPN route the same peer
/// address back to this device, so their VPN can stand in for LocSim's own tunnel.
public enum LoopbackRoute: Equatable, Sendable {
    case noTunnel
    case ownTunnel
    case otherVPN

    /// `localAddress` is the address the system sends from to reach the peer. Only an active `utun`
    /// interface with an address in 10.7.0.0/16 counts: StosVPN uses 10.7.0.0, current LocalDevVPN 10.7.1.1.
    /// A VPN that only covers the peer with a wider route sends from an address of its own network.
    public static func resolve(localAddress: String?, interfaces: [InterfaceAddress], ownRunning: Bool) -> LoopbackRoute {
        guard let localAddress, let bytes = octets(localAddress), bytes[0] == 10, bytes[1] == 7 else {
            return .noTunnel
        }
        let tunnel = interfaces.contains { $0.isUp && $0.name.hasPrefix("utun") && $0.address == localAddress }
        guard tunnel else { return .noTunnel }
        return ownRunning ? .ownTunnel : .otherVPN
    }

    /// Dotted text of an IPv4 address in network byte order, as in `in_addr.s_addr`.
    public static func text(networkOrder address: UInt32) -> String {
        let value = UInt32(bigEndian: address)
        return "\(value >> 24).\((value >> 16) & 0xFF).\((value >> 8) & 0xFF).\(value & 0xFF)"
    }

    private static func octets(_ address: String) -> [UInt8]? {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }
    }
}

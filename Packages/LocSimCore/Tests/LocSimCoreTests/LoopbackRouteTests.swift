import XCTest
@testable import LocSimCore

final class LoopbackRouteTests: XCTestCase {
    private let wifi = InterfaceAddress(name: "en0", address: "192.168.1.20", isUp: true)
    private let loopback = InterfaceAddress(name: "lo0", address: "127.0.0.1", isUp: true)

    private func route(_ local: String?, _ interfaces: [InterfaceAddress], own: Bool = false) -> LoopbackRoute {
        LoopbackRoute.resolve(localAddress: local, interfaces: [loopback, wifi] + interfaces, ownRunning: own)
    }

    func testStosVPN() {
        XCTAssertEqual(route("10.7.0.0", [InterfaceAddress(name: "utun4", address: "10.7.0.0", isUp: true)]), .otherVPN)
    }

    func testLocalDevVPN() {
        XCTAssertEqual(route("10.7.1.1", [InterfaceAddress(name: "utun5", address: "10.7.1.1", isUp: true)]), .otherVPN)
    }

    func testOwnTunnel() {
        let utun = InterfaceAddress(name: "utun4", address: "10.7.0.0", isUp: true)
        XCTAssertEqual(route("10.7.0.0", [utun], own: true), .ownTunnel)
    }

    func testNoTunnel() {
        // No VPN: the peer is reached through Wi-Fi, or there is no route at all.
        XCTAssertEqual(route("192.168.1.20", []), .noTunnel)
        XCTAssertEqual(route(nil, []), .noTunnel)
        XCTAssertEqual(route(nil, [], own: true), .noTunnel)
        // Own tunnel starting: no interface yet.
        XCTAssertEqual(route("192.168.1.20", [], own: true), .noTunnel)
    }

    func testOtherVPNsDoNotCount() {
        // A full or wide VPN carries the peer from its own network.
        let vpn = InterfaceAddress(name: "utun3", address: "10.5.0.2", isUp: true)
        XCTAssertEqual(route("10.5.0.2", [vpn]), .noTunnel)
        // A Wi-Fi network in 10.7.0.0/16 is no tunnel.
        let lan = InterfaceAddress(name: "en1", address: "10.7.0.23", isUp: true)
        XCTAssertEqual(route("10.7.0.23", [lan]), .noTunnel)
    }

    func testInterfaceMustMatchAndBeUp() {
        XCTAssertEqual(route("10.7.0.0", [InterfaceAddress(name: "utun4", address: "10.7.0.0", isUp: false)]), .noTunnel)
        XCTAssertEqual(route("10.7.0.0", [InterfaceAddress(name: "utun4", address: "10.7.1.1", isUp: true)]), .noTunnel)
        XCTAssertEqual(route("10.7.0.0", []), .noTunnel)
    }

    func testMalformedAddress() {
        let utun = InterfaceAddress(name: "utun4", address: "10.7.0", isUp: true)
        XCTAssertEqual(route("10.7.0", [utun]), .noTunnel)
        XCTAssertEqual(route("", [InterfaceAddress(name: "utun4", address: "", isUp: true)]), .noTunnel)
        XCTAssertEqual(route("10.7.0.256", [InterfaceAddress(name: "utun4", address: "10.7.0.256", isUp: true)]), .noTunnel)
    }

    func testText() {
        XCTAssertEqual(LoopbackRoute.text(networkOrder: UInt32(0x0A07_0001).bigEndian), "10.7.0.1")
        XCTAssertEqual(LoopbackRoute.text(networkOrder: UInt32(0x0A07_0101).bigEndian), "10.7.1.1")
        XCTAssertEqual(LoopbackRoute.text(networkOrder: 0), "0.0.0.0")
        XCTAssertEqual(LoopbackRoute.text(networkOrder: .max), "255.255.255.255")
        // The bytes as they lie in memory, as in in_addr.
        let bytes: [UInt8] = [192, 168, 1, 20]
        let raw = bytes.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        XCTAssertEqual(LoopbackRoute.text(networkOrder: raw), "192.168.1.20")
    }
}

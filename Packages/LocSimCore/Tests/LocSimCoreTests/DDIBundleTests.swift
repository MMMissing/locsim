import Foundation
import XCTest
@testable import LocSimCore

final class DDIBundleTests: XCTestCase {
    private func entry(_ path: String) -> [String: Any] {
        ["Info": ["Path": path], "Digest": Data([1, 2, 3])]
    }

    private func personalized(_ image: String, _ trustcache: String, board: Int = 1) -> [String: Any] {
        [
            "ApBoardID": "0x\(board)",
            "Info": ["Variant": "Customer iOS Developer PDI"],
            "Manifest": ["PersonalizedDMG": entry(image), "LoadableTrustCache": entry(trustcache)],
        ]
    }

    private func cryptex(_ prefix: String) -> [String: Any] {
        [
            "Info": ["Variant": "iOS Customer Developer Disk Image Cryptex"],
            "Manifest": [
                "Cryptex1,GenericDmg": entry("\(prefix).dmg"),
                "Cryptex1,GenericTrustCache": entry("Firmware/\(prefix).dmg.trustcache"),
                "Cryptex1,CryptexInfoPlist": entry("Firmware/\(prefix).dmg.cryptex_info"),
                "Cryptex1,GenericVolume": entry("Firmware/\(prefix).dmg.root_hash"),
            ],
        ]
    }

    private func manifest(_ identities: [[String: Any]], format: PropertyListSerialization.PropertyListFormat = .xml) throws -> Data {
        let plist: [String: Any] = ["BuildIdentities": identities, "ManifestVersion": 0, "ProductBuildVersion": "27A1"]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
    }

    /// Xcode's Restore folder: one manifest for both ways, files named after their build.
    private func xcode() throws -> Data {
        try manifest([
            personalized("022-1.dmg", "Firmware/022-1.dmg.trustcache", board: 1),
            personalized("022-1.dmg", "Firmware/022-1.dmg.trustcache", board: 2),
            cryptex("022-2"),
        ])
    }

    func testPersonalizedFromXcode() throws {
        let payloads = try DDIBundle.payloads(manifest: xcode(), method: .personalized).get()
        XCTAssertEqual(payloads.map(\.path), ["022-1.dmg", "Firmware/022-1.dmg.trustcache"])
        // Stored under the names the personalized mount reads.
        XCTAssertEqual(payloads.map(\.stored), ["Image.dmg", "Image.dmg.trustcache"])
        XCTAssertEqual(payloads.map(\.name), ["022-1.dmg", "022-1.dmg.trustcache"])
    }

    func testCryptexFromXcode() throws {
        let payloads = try DDIBundle.payloads(manifest: xcode(), method: .cryptex).get()
        XCTAssertEqual(payloads.map(\.path), [
            "022-2.dmg", "Firmware/022-2.dmg.trustcache", "Firmware/022-2.dmg.cryptex_info", "Firmware/022-2.dmg.root_hash",
        ])
        // idevice reads the paths in the manifest.
        XCTAssertEqual(payloads.map(\.stored), payloads.map(\.path))
    }

    func testDownloadLayoutAndBinaryPlist() throws {
        let data = try manifest([personalized("Image.dmg", "Image.dmg.trustcache")], format: .binary)
        let payloads = try DDIBundle.payloads(manifest: data, method: .personalized).get()
        XCTAssertEqual(payloads.map(\.path), ["Image.dmg", "Image.dmg.trustcache"])
    }

    func testNotManifest() throws {
        XCTAssertEqual(DDIBundle.payloads(manifest: Data("hello".utf8), method: .personalized), .failure(.notManifest))
        XCTAssertEqual(DDIBundle.payloads(manifest: Data(), method: .personalized), .failure(.notManifest))
        XCTAssertEqual(DDIBundle.payloads(manifest: try manifest([]), method: .personalized), .failure(.notManifest))
        let other = try PropertyListSerialization.data(
            fromPropertyList: ["private_key": Data([1])], format: .xml, options: 0)
        XCTAssertEqual(DDIBundle.payloads(manifest: other, method: .cryptex), .failure(.notManifest))
        let array = try PropertyListSerialization.data(fromPropertyList: [["a": 1]], format: .xml, options: 0)
        XCTAssertEqual(DDIBundle.payloads(manifest: array, method: .personalized), .failure(.notManifest))
        XCTAssertEqual(DDIBundle.payloads(manifest: Data(count: DDIBundle.maxManifestSize + 1), method: .personalized),
                       .failure(.notManifest))
    }

    func testOtherMethod() throws {
        let personalizedOnly = try manifest([personalized("Image.dmg", "Image.dmg.trustcache")])
        XCTAssertEqual(DDIBundle.payloads(manifest: personalizedOnly, method: .cryptex), .failure(.otherMethod))
        let cryptexOnly = try manifest([cryptex("Image")])
        XCTAssertEqual(DDIBundle.payloads(manifest: cryptexOnly, method: .personalized), .failure(.otherMethod))
        var incomplete = cryptex("Image")
        incomplete["Manifest"] = ["Cryptex1,GenericDmg": entry("Image.dmg")]
        XCTAssertEqual(DDIBundle.payloads(manifest: try manifest([incomplete]), method: .cryptex), .failure(.otherMethod))
    }

    func testPathsStayInside() throws {
        for bad in ["../Image.dmg", "/etc/Image.dmg", "Firmware//x", "a/./b", "", "Firmware/.."] {
            let data = try manifest([personalized(bad, "Image.dmg.trustcache")])
            XCTAssertEqual(DDIBundle.payloads(manifest: data, method: .personalized), .failure(.notManifest), bad)
        }
        XCTAssertTrue(DDIBundle.isInside("Firmware/022-1.dmg.trustcache"))
        XCTAssertTrue(DDIBundle.isInside("..dmg"))
    }

    func testSizes() throws {
        let payloads = try DDIBundle.payloads(manifest: xcode(), method: .cryptex).get()
        let image = payloads[0]
        let small = payloads[3]
        XCTAssertNil(image.check(size: 15_895_040))
        XCTAssertEqual(image.check(size: nil), .missing("022-2.dmg"))
        XCTAssertEqual(image.check(size: 0), .badSize("022-2.dmg"))
        XCTAssertEqual(image.check(size: 4096), .badSize("022-2.dmg"))
        XCTAssertNil(small.check(size: 229))
        XCTAssertEqual(small.check(size: 0), .badSize("022-2.dmg.root_hash"))
        XCTAssertEqual(small.check(size: 100_000_000), .badSize("022-2.dmg.root_hash"))
    }

    func testRestoreFolder() {
        XCTAssertEqual(DDIBundle.restoreFolder { $0 == "BuildManifest.plist" }, "")
        XCTAssertEqual(DDIBundle.restoreFolder { $0 == "Restore/BuildManifest.plist" }, "Restore")
        XCTAssertEqual(DDIBundle.restoreFolder { $0 == "iOS_DDI/Restore/BuildManifest.plist" }, "iOS_DDI/Restore")
        XCTAssertNil(DDIBundle.restoreFolder { _ in false })
    }
}

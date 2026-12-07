import Foundation

/// A Developer Disk Image the user provides instead of the download, e.g. the Restore folder of
/// Xcode's iOS_DDI. Its BuildManifest.plist names the other files, as idevice reads them; Xcode
/// names them differently from the download.
public enum DDIBundle {
    public static let manifestName = "BuildManifest.plist"
    public static let maxManifestSize = 16 * 1024 * 1024

    public enum Failure: Error, Equatable, Sendable {
        /// Not a property list, no build identities, or a path that leaves the folder.
        case notManifest
        /// Nothing for the way this iOS version installs the image.
        case otherMethod
        case missing(String)
        case badSize(String)
    }

    public struct Payload: Equatable, Sendable {
        /// As the manifest names it, relative to the manifest's folder.
        public let path: String
        /// Where LocSim keeps it: the personalized mount reads fixed names, the cryptex install
        /// the paths in the manifest.
        public let stored: String
        let sizes: ClosedRange<Int>

        public var name: String { (path as NSString).lastPathComponent }

        /// `size` is nil for a file that is not there.
        public func check(size: Int?) -> Failure? {
            guard let size else { return .missing(name) }
            return sizes.contains(size) ? nil : .badSize(name)
        }
    }

    // The image is about 16 MB, the other files a few KB.
    static let imageSizes = 1_000_000...1_000_000_000
    static let smallSizes = 1...16 * 1024 * 1024

    /// The folder in a picked one that holds the manifest: the folder itself, its Restore folder
    /// (iOS_DDI), or the Restore folder of its iOS_DDI (DeveloperDiskImages).
    public static func restoreFolder(exists: (String) -> Bool) -> String? {
        ["", "Restore", "iOS_DDI/Restore"].first { exists($0.isEmpty ? manifestName : "\($0)/\(manifestName)") }
    }

    /// The files besides the manifest that installing with `method` reads.
    public static func payloads(manifest: Data, method: DDIMethod) -> Result<[Payload], Failure> {
        guard (1...maxManifestSize).contains(manifest.count),
              let plist = try? PropertyListSerialization.propertyList(from: manifest, format: nil) as? [String: Any],
              let identities = plist["BuildIdentities"] as? [[String: Any]], !identities.isEmpty
        else { return .failure(.notManifest) }

        let keys: [(key: String, stored: String?, sizes: ClosedRange<Int>)]
        let candidates: [[String: Any]]
        switch method {
        case .personalized:
            keys = [
                ("PersonalizedDMG", "Image.dmg", imageSizes),
                ("LoadableTrustCache", "Image.dmg.trustcache", smallSizes),
            ]
            candidates = identities
        case .cryptex:
            keys = [
                ("Cryptex1,GenericDmg", nil, imageSizes),
                ("Cryptex1,GenericTrustCache", nil, smallSizes),
                ("Cryptex1,CryptexInfoPlist", nil, smallSizes),
                ("Cryptex1,GenericVolume", nil, smallSizes),
            ]
            // idevice takes the first identity of this variant.
            let cryptex = identities.first {
                (($0["Info"] as? [String: Any])?["Variant"] as? String)?.hasSuffix("Developer Disk Image Cryptex") == true
            }
            candidates = cryptex.map { [$0] } ?? []
        }

        for identity in candidates {
            let paths = keys.compactMap { path(in: identity, $0.key) }
            guard paths.count == keys.count else { continue }
            guard paths.allSatisfy(isInside) else { return .failure(.notManifest) }
            return .success(zip(keys, paths).map { key, path in
                Payload(path: path, stored: key.stored ?? path, sizes: key.sizes)
            })
        }
        return .failure(.otherMethod)
    }

    private static func path(in identity: [String: Any], _ key: String) -> String? {
        let entry = (identity["Manifest"] as? [String: Any])?[key] as? [String: Any]
        return (entry?["Info"] as? [String: Any])?["Path"] as? String
    }

    /// Relative and without "..", so copying cannot write outside LocSim's folder.
    static func isInside(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

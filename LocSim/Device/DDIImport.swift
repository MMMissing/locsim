import Foundation
import LocSimCore

/// A Developer Disk Image the user copies in, e.g. the Restore folder of Xcode's iOS_DDI, for those
/// who cannot or do not want to download it. Their files are not checked against the download's
/// hashes; iOS checks the image's signature when it is installed.
extension DDIStore {
    enum ImportFailure: Error, Equatable {
        case bundle(DDIBundle.Failure)
        case unreadable
        case storage
    }

    static func importedDirectory(_ method: DDIMethod) -> URL {
        root.appendingPathComponent("imported-\(method.rawValue)", isDirectory: true)
    }

    /// The imported image for this method, if there is one.
    static func imported(_ method: DDIMethod) -> URL? {
        let dir = importedDirectory(method)
        return size(of: dir.appendingPathComponent(DDIBundle.manifestName)) > 0 ? dir : nil
    }

    static func importedDate(_ method: DDIMethod) -> Date? {
        guard let dir = imported(method) else { return nil }
        let values = try? dir.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate ?? Date()
    }

    static func removeImported() {
        for method in [DDIMethod.cryptex, .personalized] {
            try? FileManager.default.removeItem(at: importedDirectory(method))
        }
    }

    /// Takes a picked folder, or the files picked together. Everything is checked and copied into a
    /// temporary folder first; an earlier import is replaced only once that worked.
    static func importImage(from urls: [URL], for method: DDIMethod) throws {
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }

        let source = try ImportSource(urls)
        let manifest = try readManifest(source.url(for: DDIBundle.manifestName))
        let payloads = try DDIBundle.payloads(manifest: manifest, method: method)
            .mapError { ImportFailure.bundle($0) }.get()

        let fm = FileManager.default
        let temp: URL
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            // On the same volume, so the folder can be moved into place in one step.
            temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
        } catch {
            throw copyFailure(error)
        }
        defer { try? fm.removeItem(at: temp) }

        let target = importedDirectory(method)
        let staged = temp.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        do {
            try fm.createDirectory(at: staged, withIntermediateDirectories: true)
            try manifest.write(to: staged.appendingPathComponent(DDIBundle.manifestName))
        } catch {
            throw copyFailure(error)
        }
        for payload in payloads {
            try copy(payload, from: source.url(for: payload.path), into: staged)
        }

        do {
            if fm.fileExists(atPath: target.path) {
                let previous = temp.appendingPathComponent("previous", isDirectory: true)
                try fm.moveItem(at: target, to: previous)
                do {
                    try fm.moveItem(at: staged, to: target)
                } catch {
                    try? fm.moveItem(at: previous, to: target)
                    throw error
                }
            } else {
                try fm.moveItem(at: staged, to: target)
            }
        } catch {
            throw copyFailure(error)
        }
        // Like the download: it can be imported again, so it stays out of backups.
        var dir = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
    }

    private static func readManifest(_ url: URL?) throws -> Data {
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            throw ImportFailure.bundle(.missing(DDIBundle.manifestName))
        }
        return try coordinated(url) { readURL -> Data in
            do {
                let handle = try FileHandle(forReadingFrom: readURL)
                defer { try? handle.close() }
                // One byte more than allowed tells a file that is too large.
                return try handle.read(upToCount: DDIBundle.maxManifestSize + 1) ?? Data()
            } catch {
                throw ImportFailure.unreadable
            }
        }
    }

    private static func copy(_ payload: DDIBundle.Payload, from source: URL?, into folder: URL) throws {
        guard let source, FileManager.default.fileExists(atPath: source.path) else {
            throw ImportFailure.bundle(.missing(payload.name))
        }
        let target = folder.appendingPathComponent(payload.stored)
        try coordinated(source) { readURL -> Void in
            let expected = try? readURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
            if let problem = payload.check(size: expected) { throw ImportFailure.bundle(problem) }
            do {
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: readURL, to: target)
            } catch {
                throw copyFailure(error)
            }
            // E.g. a drive that was removed while copying.
            guard size(of: target) == expected else { throw ImportFailure.unreadable }
        }
    }

    /// Waits for a file in iCloud Drive that is not on the device yet.
    private static func coordinated<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T {
        var result: Result<T, Error>?
        var coordinationError: NSError?
        withoutActuallyEscaping(body) { body in
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readURL in
                result = Result { try body(readURL) }
            }
        }
        guard let result else { throw ImportFailure.unreadable }
        return try result.get()
    }

    private static func copyFailure(_ error: Error) -> ImportFailure {
        DeviceError.isOutOfSpace(error) ? .storage : .unreadable
    }
}

/// Where the picked files are: a folder with the manifest in it or below, or files picked together.
private enum ImportSource {
    case folder(URL)
    case files([String: URL])

    init(_ urls: [URL]) throws {
        if urls.count == 1, let picked = urls.first,
           (try? picked.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let found = DDIBundle.restoreFolder { FileManager.default.fileExists(atPath: picked.appendingPathComponent($0).path) }
            guard let found else { throw DDIStore.ImportFailure.bundle(.missing(DDIBundle.manifestName)) }
            self = .folder(found.isEmpty ? picked : picked.appendingPathComponent(found, isDirectory: true))
        } else {
            self = .files(Dictionary(urls.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first }))
        }
    }

    /// Picked files are found by name: Xcode keeps some of them in a subfolder.
    func url(for path: String) -> URL? {
        switch self {
        case .folder(let folder): return folder.appendingPathComponent(path)
        case .files(let byName): return byName[(path as NSString).lastPathComponent]
        }
    }
}

extension DDIStore.ImportFailure {
    var message: String {
        switch self {
        case .bundle(.notManifest):
            return String(localized: "BuildManifest.plist is not the manifest of a Developer Disk Image.")
        case .bundle(.otherMethod):
            return String(localized: "This disk image does not work with this iOS version. Use the one from a current Xcode.")
        case .bundle(.missing(let name)):
            return String(localized: "\(name) is missing. Select the Restore folder, or all files of the disk image together.",
                          comment: "%@ is a file name, e.g. Image.dmg")
        case .bundle(.badSize(let name)):
            return String(localized: "\(name) is empty or has an unexpected size.",
                          comment: "%@ is a file name, e.g. Image.dmg")
        case .unreadable:
            return String(localized: "The files could not be read or copied.")
        case .storage:
            return String(localized: "Free up storage on this iPhone, then try again.")
        }
    }
}

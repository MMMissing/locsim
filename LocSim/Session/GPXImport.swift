import Foundation
import LocSimCore
import UniformTypeIdentifiers

extension UTType {
    /// Declared by the app, in case no other app on the device does.
    static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
}

/// A GPX file opened in LocSim: from the Files app, AirDrop, the share sheet or Import in
/// Favorites. The map screen shows what it holds; nothing is kept until the person adds places
/// or plays a track.
@MainActor
final class GPXImport: ObservableObject {
    static let shared = GPXImport()

    /// Everything the import sheet shows, worked out once when the file is opened: a file can
    /// hold tens of thousands of points.
    struct Opened: Sendable {
        struct Place: Sendable {
            let name: String
            let latitude: Double
            let longitude: Double
            /// Bytes it adds to the stored favorites list.
            let size: Int
        }

        struct Track: Sendable {
            let name: String
            let plan: TrackPlan
            let segments: Int
        }

        let title: String
        let failure: GPXReader.Failure?
        let places: [Place]
        let tracks: [Track]
    }

    @Published private(set) var opened: Opened?

    func open(_ url: URL) {
        guard url.isFileURL, !Demo.isOn else { return }
        let fileName = url.deletingPathExtension().lastPathComponent
        Task {
            opened = await Task.detached(priority: .userInitiated) {
                Self.prepare(Self.read(url), fileName: fileName)
            }.value
            ExternalRequests.shared.post(.gpx)
        }
    }

    nonisolated static let nameLimit = 200

    nonisolated private static func prepare(
        _ content: Result<GPXReader.Document, GPXReader.Failure>, fileName: String
    ) -> Opened {
        let document: GPXReader.Document
        switch content {
        case .failure(let failure):
            return Opened(title: fileName, failure: failure, places: [], tracks: [])
        case .success(let read):
            document = MapOffset.isActive ? mapPositions(read) : read
        }
        // Without a name of its own, a file with one track or route is called after it.
        let single = document.tracks.count == 1 ? document.tracks[0].name : nil
        let title = String((document.name ?? single ?? fileName).prefix(nameLimit))
        let encoder = JSONEncoder()
        // Unnamed places get the name of the file when they are its only place, else their coordinates.
        let places = document.waypoints.map { point in
            let name = point.name.map { String($0.prefix(nameLimit)) }
                ?? (document.waypoints.count == 1 ? title : String(format: "%.5f, %.5f", point.latitude, point.longitude))
            let size = (try? encoder.encode(Favorite(name: name, latitude: point.latitude, longitude: point.longitude)).count) ?? 200
            return Opened.Place(name: name, latitude: point.latitude, longitude: point.longitude, size: size)
        }
        let tracks = document.tracks.enumerated().compactMap { index, track -> Opened.Track? in
            guard let plan = TrackPlan(track) else { return nil }
            let name = track.name.map { String($0.prefix(nameLimit)) }
                ?? (document.tracks.count == 1 ? title : String(localized: "Track \(index + 1)",
                                                                  comment: "Name of an unnamed track in a GPX file, e.g. Track 2"))
            return Opened.Track(name: name, plan: plan, segments: track.segments.count)
        }
        return Opened(title: title, failure: nil, places: places, tracks: tracks)
    }

    /// GPX files hold GPS positions; where the map is offset, LocSim works with map positions.
    nonisolated private static func mapPositions(_ document: GPXReader.Document) -> GPXReader.Document {
        func map(_ lat: Double, _ lon: Double) -> GeoPoint {
            ChinaOffset.map(fromGPS: GeoPoint(latitude: lat, longitude: lon))
        }
        var document = document
        document.waypoints = document.waypoints.map { point -> GPXReader.Waypoint in
            let p = map(point.latitude, point.longitude)
            return GPXReader.Waypoint(name: point.name, latitude: p.latitude, longitude: p.longitude)
        }
        document.tracks = document.tracks.map { track -> GPXReader.Track in
            let segments = track.segments.map { segment -> [GPXReader.Point] in
                segment.map { point -> GPXReader.Point in
                    let p = map(point.latitude, point.longitude)
                    return GPXReader.Point(latitude: p.latitude, longitude: p.longitude, time: point.time)
                }
            }
            return GPXReader.Track(name: track.name, segments: segments)
        }
        return document
    }

    nonisolated private static func read(_ url: URL) -> Result<GPXReader.Document, GPXReader.Failure> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            // Copies from AirDrop and Mail land here; the file stays where the person keeps it.
            if isInInbox(url) { try? FileManager.default.removeItem(at: url) }
        }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > GPXReader.maxBytes {
            return .failure(.tooLarge)
        }
        // Waits for a file in iCloud Drive that is not on the device yet.
        var data: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readURL in
            data = try? Data(contentsOf: readURL, options: .mappedIfSafe)
        }
        guard let data else { return .failure(.unreadable) }
        return Result { try GPXReader.read(data) }.mapError { $0 as? GPXReader.Failure ?? .unreadable }
    }

    nonisolated private static func isInInbox(_ url: URL) -> Bool {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        return url.resolvingSymlinksInPath().path.hasPrefix(inbox + "/")
    }
}

extension GPXReader.Failure {
    var message: String {
        switch self {
        case .tooLarge: return String(localized: "The file is larger than 10 MB.")
        case .tooManyPoints: return String(localized: "The file has more than 50,000 points.")
        case .notGPX: return String(localized: "This is not a GPX file.")
        case .unreadable: return String(localized: "The file could not be read.")
        }
    }
}

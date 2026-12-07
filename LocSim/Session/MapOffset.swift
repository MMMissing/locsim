import CoreLocation
import Foundation
import LocSimCore

/// Apple Maps offsets positions in mainland China (GCJ-02) while the iPhone is in China; the location
/// service takes GPS positions (WGS-84). LocSim keeps map positions as the map shows them and converts
/// only what goes to the device. Whether the map is offset is learned by `MapOffsetProbe`; until it
/// knows, nothing is converted, as before.
enum MapOffset {
    private static let lock = NSLock()
    private static var cached: MapOffsetState?

    /// What the probe found, kept across launches.
    static var state: MapOffsetState {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let data = UserDefaults.standard.data(forKey: SettingsKey.mapOffsetState)
        let state = data.flatMap { try? JSONDecoder().decode(MapOffsetState.self, from: $0) } ?? MapOffsetState()
        cached = state
        return state
    }

    static func save(_ state: MapOffsetState) {
        lock.lock()
        defer { lock.unlock() }
        cached = state
        UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: SettingsKey.mapOffsetState)
    }

    /// Set on the debug screen of test builds, to rule the probe out.
    enum Override: String, CaseIterable {
        case automatic, offset, notOffset
    }

    /// Only in test builds: a choice made there must not stay in force in the App Store build,
    /// which has no debug screen to undo it.
    static var override: Override {
        guard ProcessStats.isTestBuild else { return .automatic }
        return Override(rawValue: UserDefaults.standard.string(forKey: SettingsKey.mapOffsetOverride) ?? "") ?? .automatic
    }

    /// Whether map positions in mainland China are offset on this iPhone.
    static var isActive: Bool {
        switch override {
        case .offset: return true
        case .notOffset: return false
        case .automatic: return state.mode == .offset
        }
    }

    /// The position the device gets for a map position.
    static func device(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        isActive ? ChinaOffset.gps(fromMap: c.geo).coordinate : c
    }

    /// The map position of a GPS position, e.g. from a GPX file.
    static func map(fromGPS c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        isActive ? ChinaOffset.map(fromGPS: c.geo).coordinate : c
    }

    /// Typed or pasted coordinates, in the system chosen in Settings, as a map position.
    static func map(fromEntered c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        switch EnteredCoordinates.current {
        case .gps: return map(fromGPS: c)
        case .chineseMaps: return isActive ? c : ChinaOffset.gps(fromMap: c.geo).coordinate
        }
    }

    /// A map position as LocSim shows and copies it: in the system chosen in Settings.
    static func entered(fromMap c: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        switch EnteredCoordinates.current {
        case .gps: return device(c)
        case .chineseMaps: return isActive ? c : ChinaOffset.map(fromGPS: c.geo).coordinate
        }
    }

    /// For Debug Info: no coordinates, only what was found.
    @MainActor
    static var debugLine: String {
        let state = state
        var line = "map offset: \(state.mode.rawValue)"
        if let confirmed = state.confirmed {
            line += ", confirmed \(Int(Date().timeIntervalSince(confirmed) / 60)) min ago"
        }
        if override != .automatic { line += ", override \(override.rawValue)" }
        if let last = MapOffsetProbe.shared.lastComparison {
            line += String(format: "; last %@: %.0f m to fix, %.0f m to offset, %d s ago", last.result.rawValue,
                           last.toFix, last.toOffset, Int(Date().timeIntervalSince(last.at)))
        }
        line += "; entered \(EnteredCoordinates.current.rawValue)"
        return line
    }
}

/// Which system typed and pasted coordinates are in. Chinese map apps show GCJ-02; GPS devices and
/// most other apps WGS-84. Only positions in mainland China differ.
enum EnteredCoordinates: String, CaseIterable, Identifiable {
    case gps, chineseMaps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gps: return String(localized: "GPS (WGS-84)")
        case .chineseMaps: return String(localized: "Chinese Maps (GCJ-02)")
        }
    }

    static var current: EnteredCoordinates {
        EnteredCoordinates(rawValue: UserDefaults.standard.string(forKey: SettingsKey.enteredCoordinates) ?? "") ?? .gps
    }
}

extension CLLocationCoordinate2D {
    var geo: GeoPoint { GeoPoint(self) }
}

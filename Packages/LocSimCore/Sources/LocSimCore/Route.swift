import Foundation

public struct GeoPoint: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum RouteMath {
    /// Mean earth radius in meters, as used by Core Location's distance.
    public static let earthRadius = 6_371_008.8

    /// Great-circle distance in meters.
    public static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let lat1 = radians(a.latitude), lat2 = radians(b.latitude)
        let dLat = lat2 - lat1
        let dLon = radians(b.longitude - a.longitude)
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// The point at `fraction` (0...1) of the great circle from `a` to `b`; crosses the 180th meridian correctly.
    public static func interpolate(_ a: GeoPoint, _ b: GeoPoint, fraction: Double) -> GeoPoint {
        let f = min(max(fraction, 0), 1)
        let delta = distance(a, b) / earthRadius
        guard sin(delta) > 1e-12 else { return f < 0.5 ? a : b }
        let lat1 = radians(a.latitude), lon1 = radians(a.longitude)
        let lat2 = radians(b.latitude), lon2 = radians(b.longitude)
        let wa = sin((1 - f) * delta) / sin(delta)
        let wb = sin(f * delta) / sin(delta)
        let x = wa * cos(lat1) * cos(lon1) + wb * cos(lat2) * cos(lon2)
        let y = wa * cos(lat1) * sin(lon1) + wb * cos(lat2) * sin(lon2)
        let z = wa * sin(lat1) + wb * sin(lat2)
        return GeoPoint(latitude: degrees(atan2(z, sqrt(x * x + y * y))), longitude: degrees(atan2(y, x)))
    }

    /// Direction from `a` toward `b` where it starts, in degrees clockwise from north (0..<360).
    public static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let lat1 = radians(a.latitude), lat2 = radians(b.latitude)
        let dLon = radians(b.longitude - a.longitude)
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let value = degrees(atan2(y, x)).truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    private static func radians(_ value: Double) -> Double { value * .pi / 180 }
    private static func degrees(_ value: Double) -> Double { value * 180 / .pi }
}

/// A line through points, measured along its great-circle segments.
public struct RoutePath: Equatable, Sendable {
    public let points: [GeoPoint]
    /// Distance from the first point to each point, in meters.
    public let offsets: [Double]

    public var length: Double { offsets.last ?? 0 }
    public var start: GeoPoint? { points.first }
    public var end: GeoPoint? { points.last }

    /// Repeated points are dropped, so no segment has zero length.
    public init(_ points: [GeoPoint]) {
        var kept: [GeoPoint] = []
        var offsets: [Double] = []
        for point in points where point.latitude.isFinite && point.longitude.isFinite {
            if let last = kept.last {
                let step = RouteMath.distance(last, point)
                guard step > 0.01 else { continue }
                offsets.append(offsets[offsets.count - 1] + step)
            } else {
                offsets.append(0)
            }
            kept.append(point)
        }
        self.points = kept
        self.offsets = offsets
    }

    /// The point `distance` meters from the start, clamped to the path.
    public func point(at distance: Double) -> GeoPoint? {
        guard let first = points.first, let last = points.last else { return nil }
        guard distance > 0 else { return first }
        guard distance < length else { return last }
        let (low, high) = segment(at: distance)
        let span = offsets[high] - offsets[low]
        return RouteMath.interpolate(points[low], points[high], fraction: (distance - offsets[low]) / span)
    }

    /// The direction of travel `distance` meters from the start; at the end, that of the last segment.
    public func bearing(at distance: Double) -> Double? {
        guard points.count > 1, let here = point(at: distance) else { return nil }
        let (low, high) = segment(at: min(max(distance, 0), length))
        // On a great circle the direction changes along the way, so it is taken from here.
        if RouteMath.distance(here, points[high]) < 0.01 {
            return RouteMath.bearing(points[low], points[high])
        }
        return RouteMath.bearing(here, points[high])
    }

    /// Indices of the segment that holds `distance`; the last one for the end of the path.
    private func segment(at distance: Double) -> (low: Int, high: Int) {
        var low = 0, high = offsets.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if offsets[middle] <= distance { low = middle } else { high = middle }
        }
        return (low, high)
    }
}

/// Speed along a path: each piece from its start on, until the next piece starts.
public struct SpeedProfile: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        /// Meters from the start of the path.
        public var start: Double
        /// Meters per second.
        public var speed: Double

        public init(start: Double, speed: Double) {
            self.start = start
            self.speed = speed
        }
    }

    /// Sorted; the first starts at 0. Every speed is at least 0.1 m/s, so time stays finite.
    public let pieces: [Piece]

    public init(_ pieces: [Piece]) {
        var result: [Piece] = []
        for piece in pieces.sorted(by: { $0.start < $1.start }) {
            let speed = max(piece.speed.isFinite ? piece.speed : 0, 0.1)
            let start = result.isEmpty ? 0 : max(0, piece.start)
            if let last = result.last {
                if last.start == start {
                    result[result.count - 1].speed = speed
                    continue
                }
                if last.speed == speed { continue }
            }
            result.append(Piece(start: start, speed: speed))
        }
        self.pieces = result.isEmpty ? [Piece(start: 0, speed: 0.1)] : result
    }

    public static func constant(_ speed: Double) -> SpeedProfile {
        SpeedProfile([Piece(start: 0, speed: speed)])
    }

    public func speed(at distance: Double) -> Double { pieces[index(at: distance)].speed }

    /// Seconds from `a` to `b` meters along the path.
    public func time(from a: Double, to b: Double) -> Double {
        guard b > a else { return 0 }
        var seconds = 0.0, position = a, i = index(at: a)
        while position < b {
            let end = i + 1 < pieces.count ? min(pieces[i + 1].start, b) : b
            seconds += (end - position) / pieces[i].speed
            position = end
            i += 1
        }
        return seconds
    }

    /// How far it gets in `seconds` from `a`, at most to `limit`.
    public func distance(from a: Double, after seconds: Double, limit: Double) -> Double {
        var position = a, left = max(0, seconds), i = index(at: a)
        while left > 0, position < limit {
            let end = i + 1 < pieces.count ? min(pieces[i + 1].start, limit) : limit
            let needed = (end - position) / pieces[i].speed
            if left <= needed { return position + left * pieces[i].speed }
            left -= needed
            position = end
            i += 1
        }
        return min(position, limit)
    }

    /// The last piece that starts at or before `distance`.
    private func index(at distance: Double) -> Int {
        var low = 0, high = pieces.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if pieces[middle].start <= distance { low = middle } else { high = middle - 1 }
        }
        return low
    }
}

/// How far along a route the simulated location is, from a monotonic clock in seconds.
/// Pausing, a failed send and a new speed all keep the position.
public struct RouteProgress: Equatable, Sendable {
    public let length: Double
    public private(set) var profile: SpeedProfile
    private var traveled: Double = 0
    private var runningSince: Double?

    public init(length: Double, speed: Double) {
        self.init(length: length, profile: .constant(speed))
    }

    public init(length: Double, profile: SpeedProfile) {
        self.length = max(0, length)
        self.profile = profile
    }

    public var isRunning: Bool { runningSince != nil }

    public func distance(at now: Double) -> Double {
        guard let since = runningSince else { return min(traveled, length) }
        return profile.distance(from: traveled, after: now - since, limit: length)
    }

    public func isFinished(at now: Double) -> Bool { distance(at: now) >= length }

    /// Meters per second where the route is now.
    public func speed(at now: Double) -> Double { profile.speed(at: distance(at: now)) }

    /// Seconds left at the current speeds.
    public func remaining(at now: Double) -> Double { profile.time(from: distance(at: now), to: length) }

    /// Seconds the way so far takes at the current speeds.
    public func elapsed(at now: Double) -> Double { profile.time(from: 0, to: distance(at: now)) }

    public mutating func resume(at now: Double) {
        guard runningSince == nil else { return }
        runningSince = now
    }

    public mutating func pause(at now: Double) {
        traveled = distance(at: now)
        runningSince = nil
    }

    /// Stops at `distance`, e.g. the last point the device confirmed.
    public mutating func hold(at distance: Double) {
        traveled = min(max(0, distance), length)
        runningSince = nil
    }

    public mutating func setSpeed(_ newSpeed: Double, at now: Double) {
        setProfile(.constant(newSpeed), at: now)
    }

    public mutating func setProfile(_ newProfile: SpeedProfile, at now: Double) {
        let running = isRunning
        pause(at: now)
        profile = newProfile
        if running { resume(at: now) }
    }
}

/// What kind of road a part of a route is on. Apple gives no road class or speed limit, so it
/// comes from the road number in the turn instruction ("Take the A 9 toward Munich").
public enum RoadClass: Sendable {
    case motorway, major, other

    public static func classify(_ instruction: String, countryCode: String?) -> RoadClass {
        // The first road number names the road turned onto; later ones are usually directions.
        if let match = instruction.range(of: #"(?<![\p{L}\p{N}])[A-Z]{1,3}[ -]?\d{1,4}(?![\p{N}])"#,
                                         options: .regularExpression) {
            let prefix = String(instruction[match].prefix { $0.isLetter })
            // In Britain A roads are main roads, motorways are M roads.
            let british = ["GB", "IM", "JE", "GG"].contains(countryCode?.uppercased() ?? "")
            let motorways: Set<String> = british ? ["M", "E"] : ["A", "AP", "BAB", "E", "I", "M"]
            return motorways.contains(prefix) ? .motorway : .major
        }
        if instruction.range(
            of: #"\b(autobahn|interstate|motorway|freeway|autoroute|autostrada|autopista|autoestrada|snelweg)\b"#,
            options: [.regularExpression, .caseInsensitive]) != nil {
            return .motorway
        }
        if instruction.range(of: #"\b(Route|Highway|Hwy)\s\d{1,4}\b"#, options: .regularExpression) != nil {
            return .major
        }
        return .other
    }
}

/// A part of a route on one road, as Apple Maps lists it.
public struct RouteLeg: Sendable {
    public var points: [GeoPoint]
    public var road: RoadClass

    public init(points: [GeoPoint], road: RoadClass) {
        self.points = points
        self.road = road
    }
}

public enum RoutePlan {
    /// The path from `start` through the legs to `end`, and the speed for each leg's road.
    /// The way from `start` onto the road counts to the first leg, the way off it to the last.
    public static func make(
        start: GeoPoint, legs: [RouteLeg], end: GeoPoint, speed: (RoadClass) -> Double
    ) -> (path: RoutePath, profile: SpeedProfile) {
        var points = [start]
        var pieces: [SpeedProfile.Piece] = []
        var offset = 0.0
        var last = start
        for leg in legs {
            let valid = leg.points.filter { $0.latitude.isFinite && $0.longitude.isFinite }
            guard !valid.isEmpty else { continue }
            pieces.append(SpeedProfile.Piece(start: offset, speed: speed(leg.road)))
            for point in valid {
                offset += RouteMath.distance(last, point)
                last = point
                points.append(point)
            }
        }
        points.append(end)
        if pieces.isEmpty { pieces = [SpeedProfile.Piece(start: 0, speed: speed(.other))] }
        return (RoutePath(points), SpeedProfile(pieces))
    }
}

public enum RouteSpeed {
    public enum Unit: Sendable { case kilometersPerHour, milesPerHour }

    /// Walk, run, bike, car, highway.
    public static func presets(_ unit: Unit) -> [Double] {
        switch unit {
        case .kilometersPerHour: [5, 10, 20, 50, 100]
        case .milesPerHour: [3, 6, 12, 30, 60]
        }
    }

    /// What a custom speed may be, in the unit shown.
    public static func range(_ unit: Unit) -> ClosedRange<Double> {
        switch unit {
        case .kilometersPerHour: 1...300
        case .milesPerHour: 1...186
        }
    }

    /// Speeds of the automatic mode, in `unit`: motorway, main road, other road.
    public static func automatic(_ unit: Unit) -> [Double] {
        switch unit {
        case .kilometersPerHour: [120, 80, 50]
        case .milesPerHour: [70, 50, 30]
        }
    }

    /// Meters per second for a road in the automatic mode.
    public static func automatic(_ road: RoadClass, _ unit: Unit) -> Double {
        let speeds = automatic(unit)
        let value: Double
        switch road {
        case .motorway: value = speeds[0]
        case .major: value = speeds[1]
        case .other: value = speeds[2]
        }
        return metersPerSecond(value, unit)
    }

    public static func metersPerSecond(_ value: Double, _ unit: Unit) -> Double {
        switch unit {
        case .kilometersPerHour: value / 3.6
        case .milesPerHour: value * 1609.344 / 3600
        }
    }
}

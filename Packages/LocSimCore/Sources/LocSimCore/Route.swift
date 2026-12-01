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

    /// The points needed to draw the path within `tolerance` meters (Douglas–Peucker): a road from
    /// Apple Maps has a point every few meters, most of them on straight stretches.
    public func simplified(tolerance: Double = 3) -> [GeoPoint] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let range = stack.popLast() {
            let (first, last) = range
            guard last > first + 1 else { continue }
            var farthest = first, maxDistance = 0.0
            for i in (first + 1)..<last {
                let distance = Self.offLine(points[i], points[first], points[last])
                if distance > maxDistance {
                    maxDistance = distance
                    farthest = i
                }
            }
            if maxDistance > tolerance {
                keep[farthest] = true
                stack.append((first, farthest))
                stack.append((farthest, last))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    /// Meters from `p` to the segment from `a` to `b`, on a flat projection around `a`.
    static func offLine(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Double {
        let meters = RouteMath.earthRadius * .pi / 180
        let scale = cos(a.latitude * .pi / 180)
        func xy(_ q: GeoPoint) -> (Double, Double) {
            var dLon = q.longitude - a.longitude
            if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
            return (dLon * scale * meters, (q.latitude - a.latitude) * meters)
        }
        let (bx, by) = xy(b), (px, py) = xy(p)
        let squared = bx * bx + by * by
        guard squared > 0 else { return (px * px + py * py).squareRoot() }
        let t = max(0, min(1, (px * bx + py * by) / squared))
        let dx = px - t * bx, dy = py - t * by
        return (dx * dx + dy * dy).squareRoot()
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

    /// The first road number in an instruction, e.g. "A 9", "I-95" or the Cyrillic "М‑11". Letter and
    /// number may be apart by a space, a no-break space or a dash of any kind.
    public static func roadNumber(in instruction: String) -> String? {
        guard let match = instruction.range(
            of: #"(?<![\p{L}\p{N}])\p{Lu}{1,3}[\s\-\u2010-\u2015]?\d{1,4}(?![\p{N}])"#, options: .regularExpression)
        else { return nil }
        let number = String(instruction[match])
        // US streets start with a direction: "E 42nd St", "S 700 E". That is no road number, and the step
        // goes by its length; a later number ("toward I-95") names another road.
        let rest = instruction[match.upperBound...]
        if directions.contains(String(number.prefix { $0.isLetter })),
           rest.range(of: #"^(st|nd|rd|th)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            || rest.range(of: #"^\s[NSEW]\b"#, options: .regularExpression) != nil {
            return nil
        }
        return number
    }

    private static let directions: Set<String> = ["N", "S", "E", "W", "NE", "NW", "SE", "SW"]

    /// A step without a road number by its length as well: only motorways run 10 km and more
    /// without a turn, main roads several kilometers. Apple's exit and interchange steps on a
    /// motorway ("Take the exit toward Kassel") often carry no number.
    public static func classify(_ instruction: String, countryCode: String?, length: Double) -> RoadClass {
        let road = classify(instruction, countryCode: countryCode)
        guard road == .other else { return road }
        if length >= 10_000 { return .motorway }
        if length >= 4_000 { return .major }
        return .other
    }

    public static func classify(_ instruction: String, countryCode: String?) -> RoadClass {
        // The first road number names the road turned onto; later ones are usually directions.
        if let number = roadNumber(in: instruction) {
            let prefix = String(number.prefix { $0.isLetter })
            // In Britain A roads are main roads, motorways are M roads. "М" is the Cyrillic M of the
            // highways in Russia and its neighbours; their Cyrillic А and Р roads count as main roads.
            let british = ["GB", "IM", "JE", "GG"].contains(countryCode?.uppercased() ?? "")
            let motorways: Set<String> = british ? ["M", "E"] : ["A", "AP", "BAB", "E", "I", "M", "\u{041C}"]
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

    /// What a custom speed may be, in the unit shown: up to 200 km/h.
    public static func range(_ unit: Unit) -> ClosedRange<Double> {
        switch unit {
        case .kilometersPerHour: 1...200
        case .milesPerHour: 1...124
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

/// Limits that keep routes a testing tool: how long a route may be, and how long the location
/// may move before it has to rest.
public struct MovementLimit: Codable, Equatable, Sendable {
    public static let maxLength: Double = 100_000
    public static let maxMoving: TimeInterval = 60 * 60
    /// A rest: the simulated location stands still this long, or the real one is back this long.
    public static let standingRest: TimeInterval = 15 * 60
    public static let realRest: TimeInterval = 5 * 60

    private var used: TimeInterval = 0
    private var movingSince: Date?
    private var standingSince: Date?
    private var realSince: Date?
    /// When it was last stored; a process that ended while moving stopped moving then.
    public var savedAt: Date?

    public init() {}

    /// Seconds of movement since the last rest.
    public func usedTime(at now: Date) -> TimeInterval {
        if let movingSince { return used + max(0, now.timeIntervalSince(movingSince)) }
        return rested(at: now) ? 0 : used
    }

    /// Seconds the location may still move before it has to rest.
    public func movingLeft(at now: Date) -> TimeInterval { max(0, Self.maxMoving - usedTime(at: now)) }

    /// Seconds until the location may move again; 0 when it may.
    public func restLeft(at now: Date) -> TimeInterval {
        guard movingSince == nil, usedTime(at: now) >= Self.maxMoving else { return 0 }
        var left = Self.standingRest - now.timeIntervalSince(standingSince ?? now)
        if let realSince { left = min(left, Self.realRest - now.timeIntervalSince(realSince)) }
        return max(0, left)
    }

    private func rested(at now: Date) -> Bool {
        if let realSince, now.timeIntervalSince(realSince) >= Self.realRest { return true }
        if let standingSince, now.timeIntervalSince(standingSince) >= Self.standingRest { return true }
        return false
    }

    public mutating func startMoving(at now: Date) {
        guard movingSince == nil else { return }
        if rested(at: now) { used = 0 }
        movingSince = now
        standingSince = nil
        realSince = nil
    }

    public mutating func stopMoving(at now: Date) {
        guard let since = movingSince else { return }
        used += max(0, now.timeIntervalSince(since))
        movingSince = nil
        standingSince = now
    }

    /// The real location is back: Clear, or LocSim ended.
    public mutating func realLocation(at now: Date) {
        stopMoving(at: now)
        if realSince == nil { realSince = now }
    }

    /// A location is simulated again. A rest already reached still counts.
    public mutating func simulated(at now: Date) {
        guard realSince != nil else { return }
        if rested(at: now) { used = 0 }
        realSince = nil
        standingSince = now
    }

    /// For a stored state: if the process ended while moving, movement and simulation ended
    /// when it was last stored.
    public mutating func resumeAfterLaunch() {
        guard let savedAt else { return }
        if movingSince != nil { stopMoving(at: savedAt) }
        realLocation(at: savedAt)
    }
}

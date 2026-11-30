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

/// How far along a route the simulated location is, from a monotonic clock in seconds.
/// Pausing, a failed send and a new speed all keep the position.
public struct RouteProgress: Equatable, Sendable {
    public let length: Double
    /// Meters per second.
    public private(set) var speed: Double
    private var traveled: Double = 0
    private var runningSince: Double?

    public init(length: Double, speed: Double) {
        self.length = max(0, length)
        self.speed = max(0, speed)
    }

    public var isRunning: Bool { runningSince != nil }

    public func distance(at now: Double) -> Double {
        guard let since = runningSince else { return min(traveled, length) }
        return min(length, traveled + speed * max(0, now - since))
    }

    public func isFinished(at now: Double) -> Bool { distance(at: now) >= length }

    /// Seconds left at the current speed.
    public func remaining(at now: Double) -> Double {
        speed > 0 ? (length - distance(at: now)) / speed : .infinity
    }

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
        let running = isRunning
        pause(at: now)
        speed = max(0, newSpeed)
        if running { resume(at: now) }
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

    public static func metersPerSecond(_ value: Double, _ unit: Unit) -> Double {
        switch unit {
        case .kilometersPerHour: value / 3.6
        case .milesPerHour: value * 1609.344 / 3600
        }
    }
}

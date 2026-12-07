import Foundation

/// Maps in mainland China use GCJ-02, a coordinate system that differs from GPS (WGS-84) by a few
/// hundred meters. Apple Maps uses it too while the iPhone is in China: map taps, search results and
/// routes come in GCJ-02 there, while the location service takes WGS-84. Hong Kong, Macau and Taiwan
/// are not offset.
public enum ChinaOffset {
    /// Whether the offset applies at this position. The outline's coasts are coarse, so the sea up to
    /// `coastMargin` from it counts too; the land of Hong Kong, Macau, Taiwan and the neighbors does not.
    public static func isInMainland(_ p: GeoPoint) -> Bool {
        guard bounds.contains(p), !others.contains(p) else { return false }
        return mainland.contains(p) || mainland.isWithin(coastMargin, of: p)
    }

    public static let coastMargin = 5_000.0

    /// The map position of a GPS position; unchanged outside mainland China.
    public static func map(fromGPS p: GeoPoint) -> GeoPoint {
        guard isInMainland(p) else { return p }
        return shift(p)
    }

    /// The GPS position of a map position; unchanged outside mainland China. The offset has no closed
    /// inverse; a few steps get within a millimeter.
    public static func gps(fromMap p: GeoPoint) -> GeoPoint {
        guard isInMainland(p) else { return p }
        var gps = p
        for _ in 0..<10 {
            let back = shift(gps)
            let dLat = back.latitude - p.latitude, dLon = back.longitude - p.longitude
            gps = GeoPoint(latitude: gps.latitude - dLat, longitude: gps.longitude - dLon)
            if abs(dLat) < 1e-9, abs(dLon) < 1e-9 { break }
        }
        return gps
    }

    /// Meters between a GPS position and its map position; 0 outside mainland China.
    public static func offset(atGPS p: GeoPoint) -> Double {
        RouteMath.distance(p, map(fromGPS: p))
    }

    // MARK: - The offset

    // The published reconstruction of GCJ-02, on the Krasovsky 1940 ellipsoid.
    private static let a = 6_378_245.0
    private static let ee = 0.006_693_421_622_965_943_23

    private static func shift(_ p: GeoPoint) -> GeoPoint {
        let x = p.longitude - 105, y = p.latitude - 35
        var dLat = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * abs(x).squareRoot()
        dLat += (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        dLat += (20 * sin(y * .pi) + 40 * sin(y / 3 * .pi)) * 2 / 3
        dLat += (160 * sin(y / 12 * .pi) + 320 * sin(y * .pi / 30)) * 2 / 3
        var dLon = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * abs(x).squareRoot()
        dLon += (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        dLon += (20 * sin(x * .pi) + 40 * sin(x / 3 * .pi)) * 2 / 3
        dLon += (150 * sin(x / 12 * .pi) + 300 * sin(x / 30 * .pi)) * 2 / 3
        let rad = p.latitude / 180 * .pi
        var magic = sin(rad)
        magic = 1 - ee * magic * magic
        let root = magic.squareRoot()
        dLat = dLat * 180 / ((a * (1 - ee)) / (magic * root) * .pi)
        dLon = dLon * 180 / (a / root * cos(rad) * .pi)
        return GeoPoint(latitude: p.latitude + dLat, longitude: p.longitude + dLon)
    }

    // MARK: - Where it applies

    private static let bounds = Box(minLat: 17.5, maxLat: 54, minLon: 73, maxLon: 135.5)
    private static let mainland = Outline(mainlandOutline)
    private static let others = Outline(othersOutline)

    struct Box: Sendable {
        var minLat, maxLat, minLon, maxLon: Double

        func contains(_ p: GeoPoint) -> Bool {
            p.latitude >= minLat && p.latitude <= maxLat && p.longitude >= minLon && p.longitude <= maxLon
        }
    }

    /// Rings from ChinaOutline.swift; a point is inside when an odd number of rings contain it, so
    /// holes work too.
    struct Outline: Sendable {
        struct Ring: Sendable {
            let lats: [Double]
            let lons: [Double]
            let box: Box
        }

        let rings: [Ring]

        /// Reads the numbers byte by byte: the outlines have some 15,000 points.
        init(_ text: String) {
            var rings: [Ring] = []
            var lats: [Double] = [], lons: [Double] = []
            var number = 0, negative = false, digits = false, isLat = true
            func endNumber() {
                guard digits else { return }
                let value = Double(negative ? -number : number) / 10_000
                if isLat { lats.append(value) } else { lons.append(value) }
                isLat.toggle()
                number = 0
                negative = false
                digits = false
            }
            func endRing() {
                endNumber()
                if lats.count >= 3, lats.count == lons.count, let minLat = lats.min(), let maxLat = lats.max(),
                   let minLon = lons.min(), let maxLon = lons.max() {
                    rings.append(Ring(lats: lats, lons: lons,
                                      box: Box(minLat: minLat, maxLat: maxLat, minLon: minLon, maxLon: maxLon)))
                }
                lats = []
                lons = []
                isLat = true
            }
            for byte in text.utf8 {
                switch byte {
                case UInt8(ascii: "0")...UInt8(ascii: "9"):
                    number = number * 10 + Int(byte - UInt8(ascii: "0"))
                    digits = true
                case UInt8(ascii: "-"): negative = true
                case UInt8(ascii: "\n"): endRing()
                default: endNumber()
                }
            }
            endRing()
            self.rings = rings
        }

        func contains(_ p: GeoPoint) -> Bool {
            var inside = false
            for ring in rings where ring.box.contains(p) && Self.contains(ring, p) {
                inside.toggle()
            }
            return inside
        }

        /// Whether an edge of a ring is closer than `meters`, measured flat: fine for a few kilometers.
        func isWithin(_ meters: Double, of p: GeoPoint) -> Bool {
            let metersPerDegree = RouteMath.earthRadius * .pi / 180
            let lonScale = cos(p.latitude * .pi / 180)
            let margin = meters / metersPerDegree
            let lonMargin = margin / max(lonScale, 0.1)
            let limit = margin * margin
            for ring in rings {
                let box = ring.box
                guard p.latitude >= box.minLat - margin, p.latitude <= box.maxLat + margin,
                      p.longitude >= box.minLon - lonMargin, p.longitude <= box.maxLon + lonMargin else { continue }
                var j = ring.lats.count - 1
                for i in 0..<ring.lats.count {
                    // In degrees of latitude, longitudes scaled to the same length.
                    let ax = (ring.lons[j] - p.longitude) * lonScale, ay = ring.lats[j] - p.latitude
                    let bx = (ring.lons[i] - p.longitude) * lonScale, by = ring.lats[i] - p.latitude
                    let dx = bx - ax, dy = by - ay
                    let length = dx * dx + dy * dy
                    let t = length > 0 ? min(max(-(ax * dx + ay * dy) / length, 0), 1) : 0
                    let x = ax + t * dx, y = ay + t * dy
                    if x * x + y * y <= limit { return true }
                    j = i
                }
            }
            return false
        }

        private static func contains(_ ring: Ring, _ p: GeoPoint) -> Bool {
            var inside = false
            var j = ring.lats.count - 1
            for i in 0..<ring.lats.count {
                let yi = ring.lats[i], yj = ring.lats[j]
                if (yi > p.latitude) != (yj > p.latitude) {
                    let x = ring.lons[i] + (p.latitude - yi) / (yj - yi) * (ring.lons[j] - ring.lons[i])
                    if p.longitude < x { inside.toggle() }
                }
                j = i
            }
            return inside
        }
    }
}

/// Tells from the map's position of the device and the GPS fix whether the map is offset, that is,
/// whether Apple Maps uses the GCJ-02 data it uses in China.
public enum MapOffsetCheck {
    public enum Result: String, Sendable {
        case offset
        case notOffset
        /// Neither position matches: e.g. a fix from another moment while moving.
        case unclear
    }

    /// Offsets in mainland China are 100 to 700 meters; below this one cannot be told from noise.
    public static let minimumOffset = 50.0

    /// nil when the fix gives no answer: outside mainland China, or where the offset is too small.
    public static func compare(fix: GeoPoint, map: GeoPoint) -> (result: Result, toFix: Double, toOffset: Double)? {
        guard ChinaOffset.isInMainland(fix) else { return nil }
        let expected = ChinaOffset.map(fromGPS: fix)
        let size = RouteMath.distance(fix, expected)
        guard size >= minimumOffset else { return nil }
        let toFix = RouteMath.distance(map, fix)
        let toOffset = RouteMath.distance(map, expected)
        // Close to one and far from the other; Apple's offset and the reconstruction agree to about a meter.
        let tolerance = min(25, size * 0.1)
        if toOffset <= tolerance, toFix >= size - tolerance { return (.offset, toFix, toOffset) }
        if toFix <= tolerance, toOffset >= size - tolerance { return (.notOffset, toFix, toOffset) }
        return (.unclear, toFix, toOffset)
    }
}

/// What the app knows about the map's offset, from comparisons. It changes only after `needed`
/// agreeing comparisons in a row, so a single odd one cannot turn the conversion on or off.
public struct MapOffsetState: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable {
        /// Never compared in mainland China: no conversion, as before.
        case unknown
        case offset
        case notOffset
    }

    public static let needed = 2
    /// Comparisons closer in time count as one: a standing fix repeats itself.
    public static let spacing: TimeInterval = 1

    public private(set) var mode: Mode = .unknown
    /// When the mode was last confirmed.
    public private(set) var confirmed: Date?
    private var pending: Mode?
    private var streak = 0
    private var lastCounted: Date?

    public init() {}

    /// Returns true when the mode changed.
    @discardableResult
    public mutating func record(_ result: MapOffsetCheck.Result, at date: Date) -> Bool {
        let seen: Mode
        switch result {
        case .offset: seen = .offset
        case .notOffset: seen = .notOffset
        case .unclear: return false
        }
        if let lastCounted, date.timeIntervalSince(lastCounted) < Self.spacing, pending == seen { return false }
        lastCounted = date
        if pending == seen {
            streak += 1
        } else {
            pending = seen
            streak = 1
        }
        guard streak >= Self.needed else { return false }
        confirmed = date
        guard mode != seen else { return false }
        mode = seen
        return true
    }
}

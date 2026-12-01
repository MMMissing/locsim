import Foundation

/// One step of an Apple Maps route, without MapKit.
public struct RouteStepInfo: Equatable, Sendable {
    public var instruction: String
    /// Meters along the step's path.
    public var distance: Double
    public var points: [GeoPoint]
    /// False when Apple gives the step another transport type, e.g. on foot.
    public var byCar: Bool

    public init(instruction: String, distance: Double, points: [GeoPoint], byCar: Bool = true) {
        self.instruction = instruction
        self.distance = distance
        self.points = points
        self.byCar = byCar
    }
}

/// What Apple says about the whole route.
public struct RouteFacts: Equatable, Sendable {
    /// False: the route uses no highway, so no step counts as a motorway.
    public var hasHighways: Bool?
    /// Apple's seconds for the whole route under ideal conditions; there are none per step.
    public var expectedTravelTime: Double?

    public init(hasHighways: Bool? = nil, expectedTravelTime: Double? = nil) {
        self.hasHighways = hasHighways
        self.expectedTravelTime = expectedTravelTime
    }
}

public enum RoadClassifier {
    /// The road of each step. Apple's instruction describes the maneuver at the end of its step, so
    /// the road a step runs on is named by the instruction before it: the first step has 0 m, and its
    /// "Start on …" names the road of the second. Without a number the step's own length decides.
    public static func legs(_ steps: [RouteStepInfo], facts: RouteFacts, countryCode: String?) -> [RouteLeg] {
        steps.indices.map { i in
            var road = RoadClass.classify(instruction(for: i, in: steps), countryCode: countryCode,
                                          length: steps[i].distance)
            if !steps[i].byCar { road = .other }
            if facts.hasHighways == false, road == .motorway { road = .major }
            return RouteLeg(points: steps[i].points, road: road)
        }
    }

    /// For the log: meters per road class, the country and where it came from, Apple's highway flag,
    /// LocSim's time over Apple's, the numbers that decided, and long steps without one, e.g.
    /// "motorway 20.3 km, numbered 33.0 km, other 4.3 km, country DE (geocoded), highways true, q 0.92;
    /// numbers B 26, B 45, A 3; long without number: "Take the exit toward Hannover, Kassel" 6.8 km".
    public static func summary(
        _ steps: [RouteStepInfo], legs: [RouteLeg], country: RouteCountry.Decision, facts: RouteFacts,
        timeRatio: Double?
    ) -> String {
        func km(_ meters: Double) -> String { String(format: "%.1f km", meters / 1000) }
        var meters: [RoadClass: Double] = [:]
        var numbers: [String] = []
        var unnumbered: [String] = []
        for (i, leg) in zip(steps.indices, legs) {
            let text = instruction(for: i, in: steps)
            let length = steps[i].distance
            meters[leg.road, default: 0] += length
            if let number = RoadClass.roadNumber(in: text, countryCode: country.code) {
                if !numbers.contains(number) { numbers.append(number) }
            } else if length >= 2000, unnumbered.count < 3 {
                unnumbered.append("\"\(text.prefix(60))\" \(km(length))")
            }
        }
        var line = "motorway \(km(meters[.motorway] ?? 0)), numbered \(km(meters[.major] ?? 0)), "
            + "other \(km(meters[.other] ?? 0)), country \(country.code ?? "?") (\(country.source.rawValue)), "
            + "highways \(facts.hasHighways.map { String($0) } ?? "?")"
        if let timeRatio { line += String(format: ", q %.2f", timeRatio) }
        if !numbers.isEmpty { line += "; numbers " + numbers.prefix(8).joined(separator: ", ") }
        if !unnumbered.isEmpty { line += "; long without number: " + unnumbered.joined(separator: ", ") }
        return line
    }

    /// The instruction that names the road of step `i`.
    static func instruction(for i: Int, in steps: [RouteStepInfo]) -> String {
        i > 0 ? steps[i - 1].instruction.replacingOccurrences(of: "\n", with: " ") : ""
    }
}

/// The country whose road numbers apply to a route.
public enum RouteCountry {
    public enum Source: String, Sendable {
        case geocoded, response, britishIsles = "british isles", unknown
    }

    public struct Decision: Equatable, Sendable {
        public var code: String?
        public var source: Source

        public init(code: String?, source: Source) {
            self.code = code
            self.source = source
        }
    }

    /// The start's country from reverse geocoding, else the one in Apple's route response, else Britain
    /// for a start on the British Isles. A road number never decides it: M roads also run in Madrid,
    /// Lyon and Michigan.
    public static func decide(geocoded: String?, response: String?, start: GeoPoint) -> Decision {
        if let code = cleaned(geocoded) { return Decision(code: code, source: .geocoded) }
        if let code = cleaned(response) { return Decision(code: code, source: .response) }
        if britishIsles(start) { return Decision(code: "GB", source: .britishIsles) }
        return Decision(code: nil, source: .unknown)
    }

    /// Great Britain, the Isle of Man, Northern Ireland and the Channel Islands, without the French
    /// coast. Ireland lies inside too; its M, N and R roads read alike under British rules.
    public static func britishIsles(_ point: GeoPoint) -> Bool {
        let (lat, lon) = (point.latitude, point.longitude)
        let main = (49.85...61.0).contains(lat) && (-8.7...1.8).contains(lon)
            && !(lon > 1.45 && lat < 51.1)   // Pas-de-Calais
            && !(lon > 0 && lat < 50.4)      // Normandy, Picardy
        let channelIslands = (49.15...49.75).contains(lat) && (-2.75 ... -2.0).contains(lon)
        return main || channelIslands
    }

    private static func cleaned(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespaces).uppercased(), !code.isEmpty else { return nil }
        return code
    }
}

public enum RouteCheck {
    /// LocSim's time for the whole route over Apple's; nil without Apple's time. Apple drives slower in
    /// towns, so about 0.6 to 1.1 is expected; below 0.5 too much counts as motorway, above 1.3 a
    /// motorway is likely missing.
    public static func timeRatio(_ profile: SpeedProfile, length: Double, apple: Double?) -> Double? {
        guard let apple, apple.isFinite, apple > 0, length > 0 else { return nil }
        return profile.time(from: 0, to: length) / apple
    }
}

/// Whether Apple's instruction describes the maneuver at the end of its step or at its start: the
/// turns at the step boundaries compared with the side named in the instruction before each boundary
/// ("end") and after it ("start").
public enum StepOrder {
    public struct Result: Equatable, Sendable {
        public var end = 0, start = 0, total = 0

        public init(end: Int = 0, start: Int = 0, total: Int = 0) {
            self.end = end
            self.start = start
            self.total = total
        }
    }

    /// Bends under 30° and instructions without a side word don't count.
    public static func check(instructions: [String], parts: [[GeoPoint]]) -> Result {
        let count = min(instructions.count, parts.count)
        guard count > 1 else { return Result() }
        let path = RoutePath(parts.flatMap { $0 })
        var result = Result()
        var boundary = 0.0
        var last: GeoPoint?
        for i in 0..<(count - 1) {
            for point in parts[i] where point.latitude.isFinite && point.longitude.isFinite {
                if let last { boundary += RouteMath.distance(last, point) }
                last = point
            }
            guard let turn = turn(in: path, at: boundary), abs(turn) >= 30 else { continue }
            let side: Side = turn > 0 ? .right : .left
            result.total += 1
            if Side(instructions[i]) == side { result.end += 1 }
            if Side(instructions[i + 1]) == side { result.start += 1 }
        }
        return result
    }

    /// Change of direction from 40…5 m before `offset` to 5…40 m after it, in degrees (-180…180, + is right).
    static func turn(in path: RoutePath, at offset: Double) -> Double? {
        guard offset >= 40, offset <= path.length - 40,
              let a = path.point(at: offset - 40), let b = path.point(at: offset - 5),
              let c = path.point(at: offset + 5), let d = path.point(at: offset + 40) else { return nil }
        let delta = RouteMath.bearing(c, d) - RouteMath.bearing(a, b)
        return (delta + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    enum Side {
        case left, right

        // English, German, French, Spanish, Italian and Portuguese.
        static let rightWord = try! NSRegularExpression(
            pattern: #"\b(?:right|rechts|droite|derecha|destra|direita)\b"#, options: .caseInsensitive)
        static let leftWord = try! NSRegularExpression(
            pattern: #"\b(?:left|links|gauche|izquierda|sinistra|esquerda)\b"#, options: .caseInsensitive)

        init?(_ instruction: String) {
            let right = Self.rightWord.found(in: instruction), left = Self.leftWord.found(in: instruction)
            guard right != left else { return nil }
            self = right ? .right : .left
        }
    }
}

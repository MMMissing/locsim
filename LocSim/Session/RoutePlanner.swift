import CoreLocation
import LocSimCore
import MapKit

enum RoutePlanner {
    struct Plan {
        let path: RoutePath
        /// Speeds by road for the automatic mode; only for routes by car.
        let automatic: SpeedProfile?
        /// What the road numbers gave, for the log.
        var roads: String?
    }

    /// The way from `start` to `destination`. On roads Apple Maps calculates it and receives both points.
    static func plan(
        from start: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D, mode: RoutePlayer.Mode,
        unit: RouteSpeed.Unit
    ) async throws -> Plan {
        guard mode != .straight else {
            return Plan(path: RoutePath([GeoPoint(start), GeoPoint(destination)]), automatic: nil)
        }
        let request = MKDirections.Request()
        // MKMapItem(location:address:) needs iOS 26.
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = mode == .walking ? .walking : .automobile
        request.requestsAlternateRoutes = false
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first, route.polyline.pointCount > 0 else {
            throw MKError(.directionsNotFound)
        }
        // Road numbers mean different roads by country: an A road is a motorway in Germany, not in
        // Britain. Apple often gives no country; then a route with M roads is read as British.
        let numbers = route.steps.compactMap { RoadClass.roadNumber(in: $0.instructions) }
        let country = response.source.placemark.countryCode ?? response.destination.placemark.countryCode
            ?? (numbers.contains { String($0.prefix { $0.isLetter }) == "M" } ? "GB" : nil)
        var legs = route.steps.map { step in
            RouteLeg(points: coordinates(of: step.polyline).map { GeoPoint($0) },
                     road: RoadClass.classify(step.instructions, countryCode: country, length: step.distance))
        }
        if legs.allSatisfy({ $0.points.isEmpty }) {
            legs = [RouteLeg(points: coordinates(of: route.polyline).map { GeoPoint($0) }, road: .other)]
        }
        // The road starts and ends near the two points, not on them; without these the location would jump.
        let made = RoutePlan.make(start: GeoPoint(start), legs: legs, end: GeoPoint(destination)) { road in
            RouteSpeed.automatic(road, unit)
        }
        return Plan(path: made.path, automatic: mode == .driving ? made.profile : nil,
                    roads: summary(route.steps, country: country))
    }

    /// Meters per road class, the road numbers found, and long steps without one, e.g.
    /// "motorway 12.3 km, numbered 4.1 km, other 2.0 km, country DE; numbers A 9, B 2".
    private static func summary(_ steps: [MKRoute.Step], country: String?) -> String {
        func km(_ meters: Double) -> String { String(format: "%.1f km", meters / 1000) }
        var meters: [RoadClass: Double] = [:]
        var numbers: [String] = []
        var unnumbered: [String] = []
        for step in steps {
            let text = step.instructions.replacingOccurrences(of: "\n", with: " ")
            meters[RoadClass.classify(text, countryCode: country, length: step.distance), default: 0] += step.distance
            if let number = RoadClass.roadNumber(in: text) {
                if !numbers.contains(number) { numbers.append(number) }
            } else if step.distance >= 2000, unnumbered.count < 3 {
                unnumbered.append("\"\(text.prefix(60))\" \(km(step.distance))")
            }
        }
        var summary = "motorway \(km(meters[.motorway] ?? 0)), numbered \(km(meters[.major] ?? 0)), "
            + "other \(km(meters[.other] ?? 0)), country \(country ?? "?")"
        if !numbers.isEmpty { summary += "; numbers " + numbers.prefix(8).joined(separator: ", ") }
        if !unnumbered.isEmpty { summary += "; long without number: " + unnumbered.joined(separator: ", ") }
        return summary
    }

    private static func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        return points
    }
}

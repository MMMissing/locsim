import CoreLocation
import LocSimCore
import MapKit

enum RoutePlanner {
    struct Plan {
        let path: RoutePath
        /// Speeds by road for the automatic mode; only for routes by car.
        let automatic: SpeedProfile?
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
        // Road numbers mean different roads by country: an A road is a motorway in Germany, not in Britain.
        let country = response.source.placemark.countryCode ?? response.destination.placemark.countryCode
        var legs = route.steps.map { step in
            RouteLeg(points: coordinates(of: step.polyline).map { GeoPoint($0) },
                     road: RoadClass.classify(step.instructions, countryCode: country))
        }
        if legs.allSatisfy({ $0.points.isEmpty }) {
            legs = [RouteLeg(points: coordinates(of: route.polyline).map { GeoPoint($0) }, road: .other)]
        }
        // The road starts and ends near the two points, not on them; without these the location would jump.
        let made = RoutePlan.make(start: GeoPoint(start), legs: legs, end: GeoPoint(destination)) { road in
            RouteSpeed.automatic(road, unit)
        }
        return Plan(path: made.path, automatic: mode == .driving ? made.profile : nil)
    }

    private static func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        return points
    }
}

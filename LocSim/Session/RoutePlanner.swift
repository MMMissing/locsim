import CoreLocation
import LocSimCore
import MapKit

enum RoutePlanner {
    /// The way from `start` to `destination`. On roads Apple Maps calculates it and receives both points.
    static func path(
        from start: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D, mode: RoutePlayer.Mode
    ) async throws -> RoutePath {
        guard mode != .straight else { return RoutePath([GeoPoint(start), GeoPoint(destination)]) }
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
        let polyline = route.polyline
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        // The road starts and ends near the two points, not on them; without these the location would jump.
        return RoutePath([GeoPoint(start)] + points.map { GeoPoint($0) } + [GeoPoint(destination)])
    }
}

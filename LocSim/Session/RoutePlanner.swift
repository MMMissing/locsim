import CoreLocation
import LocSimCore
import MapKit

enum RoutePlanner {
    struct Plan {
        let path: RoutePath
        /// Speeds by road for the automatic mode; only for routes by car.
        let automatic: SpeedProfile?
        /// What the roads gave, for the log.
        var roads: String?
        /// Apple's steps as received, for the debug log; only in test builds.
        var debug: [String] = []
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
        // Road numbers mean different roads by country: an A road is a motorway in Germany, not in
        // Britain. Apple receives the start for the route anyway, so it is asked for its country too.
        async let geocoded = Self.countryCode(at: start)
        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first, route.polyline.pointCount > 0 else {
            throw MKError(.directionsNotFound)
        }
        let steps = route.steps.map { step in
            RouteStepInfo(instruction: step.instructions, distance: step.distance,
                          points: coordinates(of: step.polyline).map { GeoPoint($0) },
                          byCar: step.transportType.contains(.automobile))
        }
        let facts = RouteFacts(hasHighways: route.hasHighways, expectedTravelTime: route.expectedTravelTime)
        let country = RouteCountry.decide(
            geocoded: await geocoded,
            response: response.source.placemark.countryCode ?? response.destination.placemark.countryCode,
            start: GeoPoint(start))
        let classified = RoadClassifier.legs(steps, facts: facts, countryCode: country.code)
        var legs = classified
        if legs.allSatisfy({ $0.points.isEmpty }) {
            legs = [RouteLeg(points: coordinates(of: route.polyline).map { GeoPoint($0) }, road: .other)]
        }
        // The road starts and ends near the two points, not on them; without these the location would jump.
        let made = RoutePlan.make(start: GeoPoint(start), legs: legs, end: GeoPoint(destination)) { road in
            RouteSpeed.automatic(road, unit)
        }
        let automatic = mode == .driving ? made.profile : nil
        let ratio = automatic.flatMap {
            RouteCheck.timeRatio($0, length: made.path.length, apple: facts.expectedTravelTime)
        }
        var plan = Plan(path: made.path, automatic: automatic,
                        roads: RoadClassifier.summary(steps, legs: classified, country: country, facts: facts,
                                                      timeRatio: ratio))
        if ProcessStats.isTestBuild {
            plan.debug = debugLines(route, response, steps: steps, legs: classified, country: country)
            // Far from both points would mean Apple read them in another coordinate system (China).
            let road = coordinates(of: route.polyline)
            if let first = road.first, let last = road.last {
                plan.debug.append("route road ends: \(Int(first.distance(to: start))) m from start, "
                                  + "\(Int(last.distance(to: destination))) m from destination")
            }
        }
        return plan
    }

    /// On an iPhone in China, Apple Maps plans routes only within mainland China (seen on the Apple
    /// developer forums for Tokyo to Osaka); the offset map tells such an iPhone apart.
    static func onlyInMainland(from start: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) -> Bool {
        MapOffset.isActive && !(ChinaOffset.isInMainland(start.geo) && ChinaOffset.isInMainland(destination.geo))
    }

    /// For the log, without coordinates.
    static func failureLine(_ error: Error, from start: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D,
                            mode: RoutePlayer.Mode) -> String {
        let error = error as NSError
        func yes(_ c: CLLocationCoordinate2D) -> String { ChinaOffset.isInMainland(c.geo) ? "yes" : "no" }
        var line = "route search failed (\(mode)): \(error.domain) \(error.code), \(error.localizedDescription)"
        if MapOffset.state.mode != .unknown || ChinaOffset.isInMainland(start.geo) || ChinaOffset.isInMainland(destination.geo) {
            line += "; in mainland China: start \(yes(start)), destination \(yes(destination)); "
                + "map offset \(MapOffset.isActive ? "on" : "off")"
        }
        return line
    }

    /// The country at `coordinate`; nil when offline, throttled, at sea or slower than 5 seconds.
    private static func countryCode(at coordinate: CLLocationCoordinate2D) async -> String? {
        await withTaskGroup(of: String?.self, returning: String?.self) { group in
            group.addTask { await Self.reverseGeocode(coordinate) }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return nil
            }
            let first: String? = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            return try? await withTaskCancellationHandler {
                try await request.mapItems.first?.addressRepresentations?.region?.identifier
            } onCancel: {
                request.cancel()
            }
        }
        #endif
        let geocoder = CLGeocoder()
        return try? await withTaskCancellationHandler {
            try await geocoder.reverseGeocodeLocation(location).first?.isoCountryCode
        } onCancel: {
            geocoder.cancelGeocode()
        }
    }

    /// Apple's route and steps as received, for checking on a device which road an instruction names:
    /// "z7 turns" counts the turns that the instruction before a step boundary explains (end) and the
    /// one after it (start).
    private static func debugLines(
        _ route: MKRoute, _ response: MKDirections.Response, steps: [RouteStepInfo], legs: [RouteLeg],
        country: RouteCountry.Decision
    ) -> [String] {
        func at(_ point: GeoPoint?) -> String {
            guard let point else { return "-" }
            return String(format: "%.5f,%.5f", point.latitude, point.longitude)
        }
        let kmh = route.expectedTravelTime > 0 ? route.distance / route.expectedTravelTime * 3.6 : 0
        var lines = ["route facts: name \"\(route.name)\", \(Int(route.distance)) m, "
            + "\(Int(route.expectedTravelTime)) s (\(Int(kmh)) km/h), highways \(route.hasHighways), "
            + "tolls \(route.hasTolls), country \(response.source.placemark.countryCode ?? "?")"
            + "/\(response.destination.placemark.countryCode ?? "?"), "
            + "used \(country.code ?? "?") (\(country.source.rawValue))"]
        lines += route.advisoryNotices.map { "route advisory: \($0)" }
        for (i, step) in route.steps.enumerated() where i < steps.count && i < legs.count {
            let points = steps[i].points
            var line = "step \(i): \(Int(step.distance.rounded())) m, \(legs[i].road), \(points.count) pts, "
                + "\(at(points.first)) > \(at(points.last))"
            if !steps[i].byCar { line += ", type \(step.transportType.rawValue)" }
            if let notice = step.notice { line += ", notice \"\(notice)\"" }
            lines.append(line + ", \"\(step.instructions.replacingOccurrences(of: "\n", with: " "))\"")
        }
        let check = StepOrder.check(instructions: steps.map(\.instruction), parts: steps.map(\.points))
        lines.append("z7 turns: end \(check.end)/\(check.total), start \(check.start)/\(check.total)")
        return lines
    }

    private static func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        return points
    }
}

import CoreLocation
import LocSimCore
import MapKit
import SwiftUI

/// Learns whether the map is offset in mainland China (see MapOffset). A map view, one point in size,
/// shows the device's own position, and the probe compares where the map puts it with the location fix.
/// Only fixes in mainland China say anything; elsewhere both agree on every iPhone. Runs for a few
/// seconds after LocSim comes to the front and after a Set in mainland China.
@MainActor
final class MapOffsetProbe: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = MapOffsetProbe()

    struct Comparison {
        let result: MapOffsetCheck.Result
        let toFix: Double
        let toOffset: Double
        let at: Date
    }

    /// While true, MapScreen holds the map view.
    @Published private(set) var isRunning = false
    private(set) var lastComparison: Comparison?
    /// Called when the mode changed.
    var changed: (() -> Void)?

    private let manager = CLLocationManager()
    private var fix: CLLocation?
    private weak var mapView: MKMapView?
    private var timer: Timer?
    private var startedAt = Date.distantPast

    /// Long enough for the fix of a new Set to arrive and be compared twice.
    static let duration: TimeInterval = 20
    /// A fix from before this point in a run may still be the place before a Set.
    static let settle: TimeInterval = 3

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// Starts a run, or extends the running one.
    func start() {
        guard !Demo.isOn, UIApplication.shared.applicationState != .background else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: break
        default: return
        }
        startedAt = Date()
        guard !isRunning else { return }
        isRunning = true
        fix = nil
        manager.startUpdatingLocation()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        manager.stopUpdatingLocation()
        fix = nil
    }

    func attach(_ view: MKMapView) {
        mapView = view
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.fix = last }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func sample() {
        let now = Date()
        guard isRunning, now.timeIntervalSince(startedAt) < Self.duration else { return stop() }
        guard let fix, now.timeIntervalSince(fix.timestamp) < 5,
              let shown = mapView?.userLocation.location else { return }
        // The same moment: a moving iPhone would otherwise look offset.
        guard abs(shown.timestamp.timeIntervalSince(fix.timestamp)) <= 1 else { return }
        guard let found = MapOffsetCheck.compare(fix: GeoPoint(fix.coordinate), map: GeoPoint(shown.coordinate)) else {
            // Outside mainland China nothing is to be learned, unless a Set is still on its way.
            if fix.timestamp.timeIntervalSince(startedAt) > Self.settle,
               !ChinaOffset.isInMainland(GeoPoint(fix.coordinate)) { stop() }
            return
        }
        lastComparison = Comparison(result: found.result, toFix: found.toFix, toOffset: found.toOffset, at: now)
        let before = MapOffset.state
        var state = before
        let modeChanged = state.record(found.result, at: now)
        if state != before { MapOffset.save(state) }
        if modeChanged { changed?() }
        // Confirmed in this run: done until the next one.
        if let confirmed = state.confirmed, confirmed >= startedAt { stop() }
    }
}

/// The map view of MapOffsetProbe: one point, see-through, not touchable and hidden from VoiceOver.
struct MapOffsetProbeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MKMapView {
        let view = MKMapView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.isZoomEnabled = false
        view.isScrollEnabled = false
        view.showsUserLocation = true
        MapOffsetProbe.shared.attach(view)
        return view
    }

    func updateUIView(_ view: MKMapView, context: Context) {}

    static func dismantleUIView(_ view: MKMapView, coordinator: ()) {
        view.showsUserLocation = false
    }
}

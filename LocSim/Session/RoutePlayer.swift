import CoreLocation
import Foundation
import LocSimCore
import SwiftUI
import UIKit

/// Moves the simulated location along a route in steps of about 3 m, like a GPX file in Xcode.
/// Separate from the session, so each step only redraws what shows the route.
@MainActor
final class RoutePlayer: ObservableObject {
    static let shared = RoutePlayer()

    enum Mode: String, CaseIterable, Identifiable {
        case straight, driving, walking
        /// A track from a GPX file; `automatic` holds its recorded speeds.
        case track
        var id: Self { self }
    }

    struct Route: Equatable {
        let id = UUID()
        let path: RoutePath
        /// The name of the place the route started at, if it had one.
        let origin: String?
        let destination: String?
        let mode: Mode
        /// Speeds by road, for the automatic mode; only on roads by car. For a track, the recorded speeds.
        let automatic: SpeedProfile?
        /// For a track: how many times faster than recorded `automatic` plays.
        let factor: Int
        /// The path with only the points needed to draw it.
        let line: [CLLocationCoordinate2D]

        // By identity: comparing paths of thousands of points on every step would cost for nothing.
        static func == (lhs: Route, rhs: Route) -> Bool { lhs.id == rhs.id }
    }

    enum Phase: Equatable {
        case moving
        case paused
        /// A point did not reach the device, or a reconnect has the connection; the route stands
        /// until the device answers again.
        case waiting
    }

    enum SendResult {
        case sent
        /// Not sent, e.g. while a Clear runs; the next step tries again.
        case skipped
        /// Other work uses the connection, e.g. a reconnect; the route stands until the device answers.
        case busy
        case failed
    }

    @Published private(set) var route: Route? {
        didSet { reportMoving() }
    }
    @Published private(set) var phase = Phase.moving {
        didSet { reportMoving() }
    }
    /// The last point the device confirmed.
    private(set) var position: CLLocationCoordinate2D?
    /// The point the map shows, about once a second: the device may get up to four points a
    /// second, and each change here redraws the map.
    @Published private(set) var shownPosition: CLLocationCoordinate2D?
    private var shownAt = -Double.infinity
    /// The point in the status line, every few seconds: digits changing each second only flicker.
    @Published private(set) var statusPosition: CLLocationCoordinate2D?
    private var statusAt = -Double.infinity
    private static let statusEvery = 3.0
    @Published private(set) var progress = RouteProgress(length: 0, speed: 0)
    /// The map keeps the moving point in the middle and turns with it.
    @Published var follow = false

    var send: (@MainActor (CLLocationCoordinate2D) async -> SendResult)?
    var arrived: (@MainActor (CLLocationCoordinate2D, String?) -> Void)?
    /// Paused, resumed, waiting for the device, or a new speed.
    var changed: (@MainActor () -> Void)?
    /// The route started or stopped moving, for the limit on how long it may move.
    var movingChanged: (@MainActor (Bool) -> Void)?
    private var wasMoving = false

    var isActive: Bool { route != nil }
    var isMoving: Bool { route != nil && phase == .moving }

    /// Seconds on a clock that keeps running while the device sleeps.
    var now: Double { Self.seconds(ContinuousClock.now - origin) }

    /// How far along the route, in meters.
    var traveled: Double { progress.distance(at: now) }

    /// Direction of travel now, in degrees clockwise from north.
    var heading: Double? { route?.path.bearing(at: traveled) }

    /// Meters per second where the route is now.
    var currentSpeed: Double { progress.speed(at: now) }

    /// The speeds by road were chosen, not a fixed speed that may happen to be the same.
    @Published private(set) var isAutomatic = false

    private let origin = ContinuousClock.now
    private var task: Task<Void, Never>?
    private var sentDistance: Double = 0
    private var durations: [Double] = []

    /// Meters between two points. Fast routes send more often, so apps do not see the location jump.
    private static let stepDistance = 3.0
    /// Seconds a point may take before the route goes on from it instead of from the clock.
    private static let slowSend = 3.0

    /// Points a second at most. Each one costs CPU; the debug screen of test builds can change it
    /// to compare smoothness and load. More than four looked no smoother in other apps; two is
    /// the default, as smooth in testing and lighter.
    static let rates = [1, 2, 4]
    static let defaultRate = 2

    private var maxRate: Double {
        // A value chosen in a test build stays saved; an App Store build has no way to change it back.
        guard ProcessStats.isTestBuild else { return Double(Self.defaultRate) }
        let stored = UserDefaults.standard.integer(forKey: SettingsKey.routeRate)
        return Double(Self.rates.contains(stored) ? stored : Self.defaultRate)
    }

    /// Seconds between two points: about 3 m apart, at most `maxRate` a second, at least one.
    var stepInterval: Double {
        min(1, max(1 / maxRate, Self.stepDistance / max(currentSpeed, 0.1)))
    }

    private init() {}

    func start(
        _ path: RoutePath, origin: String?, destination: String?, mode: Mode, profile: SpeedProfile, automatic: SpeedProfile?,
        isAutomatic: Bool, factor: Int = 1
    ) {
        stop()
        movingCPU = 0
        movingTime = 0
        lastCPU = nil
        route = Route(path: path, origin: origin, destination: destination, mode: mode, automatic: automatic,
                      factor: factor, line: path.simplified().map(\.coordinate))
        self.isAutomatic = isAutomatic && automatic != nil
        position = path.start.map(\.coordinate)
        shownPosition = position
        shownAt = now
        statusPosition = position
        statusAt = now
        progress = RouteProgress(length: path.length, profile: profile)
        sentDistance = 0
        durations = []
        phase = .moving
        progress.resume(at: now)
        run()
    }

    /// Ends the route and returns the point the device holds, if a route ran.
    @discardableResult
    func stop() -> CLLocationCoordinate2D? {
        task?.cancel()
        task = nil
        guard route != nil else { return nil }
        lastCPU = averageCPU
        let held = position
        route = nil
        position = nil
        shownPosition = nil
        statusPosition = nil
        phase = .moving
        follow = false
        return held
    }

    /// Also while it waits for the device: the device answering again would let it go on by itself.
    func pause() {
        guard route != nil, phase != .paused else { return }
        // Kept: a point still on its way finishes, and Resume waits for it.
        task?.cancel()
        progress.hold(at: sentDistance)
        shownPosition = position
        statusPosition = position
        phase = .paused
        changed?()
    }

    func resume() {
        guard route != nil, phase == .paused else { return }
        phase = .moving
        progress.resume(at: now)
        run()
        changed?()
    }

    #if DEBUG
    /// Screenshots: the demo route starts partway, so the line and the bar show progress.
    func demoSkip(to distance: Double) {
        guard let route else { return }
        let distance = min(max(0, distance), route.path.length)
        progress.hold(at: distance)
        sentDistance = distance
        position = route.path.point(at: distance)?.coordinate
        shownPosition = position
        statusPosition = position
        progress.resume(at: now)
    }
    #endif

    /// The device answers again after a failed point or a reconnect: the route goes on from the last point it got.
    func deviceBack() {
        guard route != nil, phase == .waiting else { return }
        phase = .moving
        progress.resume(at: now)
        run()
        changed?()
    }

    /// Meters per second; the position stays, the time left changes.
    func setSpeed(_ speed: Double) {
        guard route != nil, speed > 0 else { return }
        progress.setSpeed(speed, at: now)
        isAutomatic = false
        changed?()
    }

    /// Back to the speeds by road, after a fixed speed was chosen on the way.
    func setAutomatic() {
        guard let automatic = route?.automatic else { return }
        progress.setProfile(automatic, at: now)
        isAutomatic = true
        changed?()
    }

    /// Median and 95th percentile of the send times of the last route, for the log.
    var sendTimes: String? {
        guard !durations.isEmpty else { return nil }
        let sorted = durations.sorted()
        let median = sorted[sorted.count / 2]
        let high = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        var text = String(format: "%ld points, median %.3f s, 95%% %.3f s", sorted.count, median, high)
        if let cpu = route == nil ? lastCPU : averageCPU { text += ", cpu \(Int(cpu.rounded())) % average" }
        return text + ", memory \(ProcessStats.memoryText)"
    }

    /// The map moves to the latest point again after the app was in the background.
    func showCurrent() {
        guard route != nil, let position else { return }
        shownPosition = position
        shownAt = now
        statusPosition = position
        statusAt = now
    }

    /// For the debug screen of test builds; no coordinates.
    func debugLines() -> [String] {
        guard let route else { return ["route: none" + (sendTimes.map { "; last: \($0)" } ?? "")] }
        let speed = Int((currentSpeed * 3.6).rounded())
        return [
            "route \(route.mode.rawValue), \(Int(route.path.length)) m, \(Int(traveled)) m done, \(phase), "
                + "\(speed) km/h\(isAutomatic ? " automatic" : ""), every \(String(format: "%.2f", stepInterval)) s, "
                + "\(route.path.points.count) points, \(route.line.count) drawn, follow \(follow ? "on" : "off")",
            "route sends: \(sendTimes ?? "none yet")",
        ]
    }

    // CPU of the whole process while the route moved, also in the background; pauses and waits
    // for the device are left out.
    private var movingCPU = 0.0
    private var movingTime = 0.0
    private var movingFrom: (cpu: Double, clock: Double)?
    private var lastCPU: Double?

    private var averageCPU: Double? {
        var cpu = movingCPU, wall = movingTime
        if let from = movingFrom {
            cpu += ProcessStats.cpuTime() - from.cpu
            wall += now - from.clock
        }
        guard wall > 1 else { return nil }
        return cpu / wall * 100
    }

    private func measureCPU(moving: Bool) {
        if moving {
            movingFrom = (ProcessStats.cpuTime(), now)
        } else if let from = movingFrom {
            movingCPU += ProcessStats.cpuTime() - from.cpu
            movingTime += now - from.clock
            movingFrom = nil
        }
    }

    private func run() {
        let previous = task
        previous?.cancel()
        task = Task { [weak self] in
            // A point sent before a Pause may still be on its way; until it arrives the device is busy.
            _ = await previous?.value
            // Planned from a fixed start, so the time each send takes does not add up.
            var next = ContinuousClock.now
            while !Task.isCancelled {
                guard let self, await self.advance() else { return }
                next = next.advanced(by: .seconds(self.stepInterval))
                let now = ContinuousClock.now
                // Behind, e.g. after a slow send: the next point comes now, none is sent twice.
                if next < now { next = now }
                try? await Task.sleep(until: next, tolerance: .milliseconds(30), clock: .continuous)
            }
        }
    }

    /// Sends the point for the current time. Returns whether the route goes on.
    private func advance() async -> Bool {
        guard let route, phase == .moving, let send else { return false }
        let distance = progress.distance(at: now)
        guard let point = route.path.point(at: distance) else { return false }
        let began = ContinuousClock.now
        let result = await send(point.coordinate)
        // Ended or replaced while the point was on its way.
        guard self.route == route else { return false }
        let took = Self.seconds(ContinuousClock.now - began)
        if case .sent = result {
            if durations.count < 20_000 { durations.append(took) }
            sentDistance = distance
            position = point.coordinate
            // Also when paused while the last point was on its way.
            if distance >= route.path.length {
                finish()
                return false
            }
            let clock = now
            if phase == .paused {
                // Paused while it was on its way: the route stands where the device is.
                progress.hold(at: distance)
                shownPosition = position
                statusPosition = position
                shownAt = clock
                statusAt = clock
            } else if Task.isCancelled, phase == .moving {
                // Paused and resumed while it was on its way: the route goes on from this point.
                progress.hold(at: distance)
                progress.resume(at: clock)
            } else if UIApplication.shared.applicationState != .background {
                // Each change redraws the map screen. The moving point draws itself from the route's
                // clock, so the map only needs the position for the camera while following, and for the
                // status line every few seconds. Nothing in the background, where nobody sees it.
                if clock - statusAt >= Self.statusEvery {
                    statusPosition = position
                    shownPosition = position
                    statusAt = clock
                    shownAt = clock
                } else if follow, clock - shownAt >= 0.9 {
                    shownPosition = position
                    shownAt = clock
                }
            }
        }
        guard phase == .moving, !Task.isCancelled else { return false }
        switch result {
        case .sent:
            // E.g. a reconnect: the route goes on from this point instead of jumping ahead by the
            // time it took. Well above a step, so slow sends on weak Wi-Fi do not add up.
            if took > Self.slowSend {
                progress.hold(at: distance)
                progress.resume(at: now)
                changed?()
            }
            return true
        case .skipped:
            return true
        case .busy, .failed:
            progress.hold(at: sentDistance)
            shownPosition = position
            statusPosition = position
            phase = .waiting
            task = nil
            changed?()
            return false
        }
    }

    private func finish() {
        guard let route, let end = route.path.end else { return }
        task = nil
        lastCPU = averageCPU
        self.route = nil
        position = nil
        shownPosition = nil
        statusPosition = nil
        phase = .moving
        follow = false
        arrived?(end.coordinate, route.destination)
    }

    private func reportMoving() {
        guard isMoving != wasMoving else { return }
        wasMoving = isMoving
        measureCPU(moving: isMoving)
        movingChanged?(isMoving)
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

extension GeoPoint {
    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

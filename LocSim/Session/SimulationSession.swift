import CoreLocation
import Foundation
import LocSimCore
import UIKit

@MainActor
final class SimulationSession: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting
        case active
        /// The location channel dropped; the session keeps retrying with a growing delay.
        case reconnecting(AppError)
        case failed(AppError)

        var error: AppError? {
            switch self {
            case .reconnecting(let error), .failed(let error): return error
            default: return nil
            }
        }

        var isFailure: Bool { error != nil }

        var isReconnecting: Bool {
            if case .reconnecting = self { return true }
            return false
        }
    }

    enum PairingCheck: Equatable {
        case notChecked
        case checking
        case valid
        case rejected(AppError)
        case unreachable(AppError)
    }

    @Published var target: CLLocationCoordinate2D = LastCoordinate.load()
    @Published var targetName: String? = LastCoordinate.loadName()
    @Published private(set) var active: CLLocationCoordinate2D? {
        didSet {
            syncActivity()
            if active?.latitude != oldValue?.latitude || active?.longitude != oldValue?.longitude {
                // The preview changes nothing on the device, so it counts as no use.
                FavoriteUsage.activeChanged(to: isSimulated ? nil : active)
            }
            // The preview does not move the device, so its time zone stays.
            if (active == nil) != (oldValue == nil), !isSimulated {
                if active == nil { TimeZoneWatch.shared.stopped() } else { TimeZoneWatch.shared.started() }
                // The real location back counts as a rest for routes.
                if active == nil { limit.realLocation(at: Date()) } else { limit.simulated(at: Date()) }
                saveLimit()
            }
        }
    }
    @Published private(set) var state: State = .idle {
        didSet { syncActivity() }
    }
    /// Name of the place that is simulated, kept apart from the pin, which may have moved since.
    private var activeName: String?
    // When the active location was set, and by which Set; the Live Activity shows both.
    private var setAt = Date()
    private var activeSet = 0
    private var setNumber = 0
    // The Set the Live Activity shows while it connects.
    private var connectingTo: (coordinate: CLLocationCoordinate2D, name: String?, set: Int, since: Date)?
    private let liveActivity = LiveActivityController(freshFor: Timing.freshWhileKeptAlive)
    @Published private(set) var port: UInt16?
    @Published private(set) var lastSent: Date?
    // Published only in the foreground: each change redraws views nobody sees in the background.
    // Not on every point of a route either: the map would redraw each second for it.
    private var sentAt: Date? {
        didSet {
            if sentAt == nil || (UIApplication.shared.applicationState != .background && !route.isMoving) {
                lastSent = sentAt
            }
        }
    }
    /// Separate from the session, so a new line only redraws the log, not the map.
    let log = LogStore()
    /// The location is active, but without location access iOS suspends the app in the background.
    @Published private(set) var backgroundDenied = false
    @Published private(set) var pairingCheck = PairingCheck.notChecked
    /// Shows the app without a device connection; the location of the device does not change.
    @Published private(set) var isPreview = false
    /// Mirrors the device link, which is not observable, so Clear updates when it opens or closes.
    @Published private(set) var linkOpen = false
    /// Counts successful Sets, so the UI can confirm each one, not only the first.
    @Published private(set) var setCount = 0
    /// The debug screen of test builds, shown after seven taps on Commit until LocSim ends.
    @Published var debugUnlocked = false
    let recents = RecentList()
    /// Moves the location along a route from the simulated place to the pin.
    let route = RoutePlayer.shared
    // How long routes moved since the last rest; LocSim ending counts as the real location back.
    private var limit: MovementLimit = {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.routeLimit),
              var stored = try? JSONDecoder().decode(MovementLimit.self, from: data) else { return MovementLimit() }
        stored.resumeAfterLaunch()
        return stored
    }()

    /// A typed or pasted coordinate that is a favorite or a named recent place gets that name, in the
    /// app and in Shortcuts. Matched to about a meter, so a pin dropped next to it does not count.
    func knownName(for c: CLLocationCoordinate2D) -> String? {
        func same(_ other: CLLocationCoordinate2D) -> Bool {
            abs(other.latitude - c.latitude) < 1e-5 && abs(other.longitude - c.longitude) < 1e-5
        }
        if let favorite = FavoriteList.shared.items.first(where: { same($0.coordinate) }) { return favorite.name }
        return recents.items.first { $0.name != nil && same($0.coordinate) }?.name
    }

    private var link = DeviceLink()
    private let tunnel = LoopbackTunnel()
    private let keepAlive = KeepAlive()
    private var resendTask: Task<Void, Never>?
    private var busy = false
    // Set while Clear waits for the device, so no resend or Set can bring the location back.
    private var clearing = false {
        didSet {
            guard isClearing != clearing else { return }
            isClearing = clearing
            // The Live Activity and the widget waited for the outcome of the Clear.
            if !clearing { syncActivity() }
        }
    }
    /// Clear is waiting for the device; the location is no longer shown as active.
    @Published private(set) var isClearing = false
    // The name travels with the queued Set, so a pin moved in the meantime cannot rename it.
    private var pending: Pending? {
        didSet { updateSetInProgress() }
    }
    // A Set from apply() runs, as opposed to a resend or a pairing check.
    private var applying = false {
        didSet { updateSetInProgress() }
    }
    /// A Set waits for the current work, e.g. a reconnect, or runs; the button shows it, also
    /// while a location is active and the state stays as it is.
    @Published private(set) var setInProgress = false

    private func updateSetInProgress() {
        let running = pending != nil || applying
        if setInProgress != running { setInProgress = running }
    }
    /// The long step of connecting, if one runs: a download or install can take minutes.
    @Published private(set) var connectStep: String?
    /// A DDI download runs, from a connection or from Settings, in any Settings window.
    @Published private(set) var ddiDownloading = false
    private var ddiDownloads = 0
    private struct Pending {
        let coordinate: CLLocationCoordinate2D
        let name: String?
        let takeover: Bool
        let request: Int?
        let set: Int
    }
    // The question (other VPN, DDI download, first VPN configuration) the last failed Set or
    // reconnect asked; only the user answers it. The answer applies to the place that asked,
    // not to the pin, which may have moved since.
    private var askedCode: String?
    private var askedFor: (coordinate: CLLocationCoordinate2D, name: String?)?
    // Shortcuts wait for the outcome of their own Set; one that stopped waiting gets none.
    private var requests = 0
    private var waiting: Set<Int> = []
    private var outcomes: [Int: SetOutcome] = [:]
    private var resendAfterWork = false
    private var pendingCheck = false
    // The generation the running pairing check started in, so a second tap can be told apart
    // from a check for a new file.
    private var runningCheck: Int?
    // Hostname or port changed while a pairing check ran: its result is for the old values.
    private var checkToken = 0
    // Incremented by clear/disconnect so that work started earlier is discarded.
    private var generation = 0
    // The port the tunnel last came up on, kept across launches: it saves a Bonjour search when
    // the device's port is not the default one. A wrong one costs one quick failed attempt.
    private var lastPort: UInt16? {
        get { (UserDefaults.standard.object(forKey: Self.lastPortKey) as? Int).flatMap { UInt16(exactly: $0) } }
        set {
            if let newValue {
                UserDefaults.standard.set(Int(newValue), forKey: Self.lastPortKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastPortKey)
            }
        }
    }
    private static let lastPortKey = "lastTunnelPort"
    private var failedResends = 0
    private var backgroundFailures = 0
    // True at launch too: the widget may show what an earlier run left.
    private var returnedFromBackground = true

    private enum Timing {
        static let backgroundRetries = 3
        static let clearTimeout: UInt64 = 3
        static let minResend = ResendPolicy.minimum
        static let logLines = 300
        static let freshWhileKeptAlive: TimeInterval = 600
        // Connecting can take minutes: port timeouts, a DDI download and mount.
        static let setWait: TimeInterval = 600
    }

    enum SetOutcome {
        case set
        case failed(AppError)
        /// Replaced by a newer Set or dropped by Clear.
        case notSet
    }

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static let shared: SimulationSession = {
        Defaults.register()
        return SimulationSession()
    }()

    private init() {
        route.send = { [weak self] point in
            await self?.sendRoutePoint(point) ?? .failed
        }
        route.arrived = { [weak self] point, name in self?.routeArrived(at: point, name: name) }
        route.changed = { [weak self] in self?.routeChanged() }
        route.movingChanged = { [weak self] moving in self?.routeMovingChanged(moving) }
        keepAlive.onStatus = { [weak self] message in
            Task { @MainActor in self?.write(message) }
        }
        keepAlive.onDeniedChange = { [weak self] denied in
            Task { @MainActor in self?.backgroundDenied = denied }
        }
        // A location only lasts as long as this process; a widget still showing one is outdated.
        WidgetSync.clearActive()
        MapOffsetProbe.shared.changed = { [weak self] in
            guard let self else { return }
            write("map offset now \(MapOffset.state.mode.rawValue)")
            mapOffsetChanged()
            // Coordinates shown in widgets and the Live Activity may read differently now.
            coordinateFormatChanged()
        }
        keepAlive.onFix = { [weak self] fix in
            let coordinate = fix.coordinate
            let accuracy = fix.horizontalAccuracy
            Task { @MainActor in self?.checkFix(coordinate, accuracy: accuracy) }
        }
        if Demo.isOn {
            target = Demo.place.coordinate
            targetName = Demo.place.name
            simulate(target)
            #if DEBUG
            if Demo.screen == .live || Demo.screen == .routelive {
                // Shortly after launch, once the stale activities of earlier runs are gone.
                let place = Demo.screen == .live ? Demo.place : Demo.routeEnd
                let route = Demo.screen == .live ? nil : Demo.activityRoute
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self else { return }
                    await self.liveActivity.showDemo(
                        name: place.name, coordinate: CoordinateParser.format(place.coordinate),
                        startedAt: Demo.activityStart, route: route)
                }
            }
            if Demo.screen == .route {
                try? FileManager.default.removeItem(at: Demo.routeReady)
                Task { [weak self] in await self?.startDemoRoute() }
            }
            #endif
            return
        }
        tunnel.onDrop = { [weak self] removed in
            Task { await self?.tunnelDropped(removed: removed) }
        }
        tunnel.log = { [weak self] line in self?.write(line) }
        // The real location is back when LocSim ends, not at the last save; the rest after routes counts from then.
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveLimitIfDue(force: true) }
        }
        // iOS can keep the tunnel running after the app was closed. A Shortcut that launched the
        // app may already be starting it; that start wins.
        let token = tunnel.startCount
        Task { [weak self] in await self?.tunnel.stopLeftover(since: token) }
    }

    private var isSimulated: Bool { Demo.isOn || isPreview }
    /// The place the device simulates now, for Shortcuts: not the preview, not while connecting
    /// or clearing. While reconnecting the device still keeps the last location it got.
    var simulatedPlace: (coordinate: CLLocationCoordinate2D, name: String?)? {
        guard !isSimulated, !clearing, let active, state == .active || state.isReconnecting else { return nil }
        // On a route the device holds a point between two places.
        if let position = route.position { return (position, nil) }
        return (active, activeName)
    }

    /// The point the device holds: the simulated place, or the last point of a route.
    private var held: CLLocationCoordinate2D? { route.position ?? active }
    /// The place to announce after a Set, also in the preview, which `simulatedPlace` leaves out.
    var announcedPlace: (coordinate: CLLocationCoordinate2D, name: String?)? {
        guard !clearing, let active, state == .active || state.isReconnecting else { return nil }
        return (active, activeName)
    }
    /// The place of a Clear that did not finish: the device may still simulate it.
    private(set) var unclearedPlace: (coordinate: CLLocationCoordinate2D, name: String?)? {
        didSet {
            guard (unclearedPlace == nil) != (oldValue == nil) else { return }
            if unclearedPlace == nil { unclearedStaleAt = nil }
            syncActivity()
            QuickActions.refresh()
        }
    }
    /// A location is simulated, or a Clear did not finish and the device may still keep it.
    var mayStillBeSimulated: Bool { simulatedPlace != nil || unclearedPlace != nil }
    /// A connection uses the pairing file, so replacing it stops that connection.
    var pairingInUse: Bool { !isSimulated && (active != nil || linkOpen || state == .connecting) }
    /// A file the setup script copied in counts: connecting takes it in.
    var hasPairing: Bool { isSimulated || PairingStore.exists || PairingStore.hasDroppedFile }

    /// Takes in a pairing file the setup script copied into Documents. Left for later while a
    /// connection is being made, which takes it in itself.
    /// Returns whether a file was taken in, so an old import error can go.
    @discardableResult
    func adoptDroppedPairing() -> Bool {
        guard !busy, !clearing, PairingStore.adoptNow() else { return false }
        write("pairing file taken from Documents")
        Task { await pairingFileReplaced() }
        return true
    }

    /// Imports a pairing file picked in Files. Returns the error to show, if any.
    func importPairing(_ result: Result<URL, Error>) -> String? {
        do {
            // The same file again changes nothing, so a running simulation stays.
            if try PairingStore.importFile(at: result.get()) {
                write("pairing file imported from Files")
                Task { await pairingFileReplaced() }
            } else {
                write("pairing file from Files is the one already imported")
            }
            return nil
        } catch {
            let deviceError = error as? DeviceError ?? DeviceError(.pairingInvalid, error.localizedDescription)
            let appError = AppError(deviceError)
            write("import from Files: \(appError.code) \(appError.detail)")
            return appError.summary
        }
    }

    /// The message of a failure with the hint that depends on the state, the same in the app, in
    /// Settings and for Shortcuts: after all reconnects failed nothing reconnects by itself, and a
    /// Clear that did not finish can be tried again.
    func message(for error: AppError) -> String {
        guard case .failed(let current) = state, current == error else { return error.message }
        switch error.code {
        case AppError.notConnectedCode:
            return error.message + "\n\n" + String(localized: "Tap Set Location to connect again.")
        case AppError.clearFailedCode where canClear:
            return error.message + "\n\n" + String(localized: "You can also tap Clear to try again.")
        default:
            return error.message
        }
    }

    /// `message(for:)` on one line with title and code, for Shortcuts.
    func summary(for error: AppError) -> String {
        let message = message(for: error).replacingOccurrences(of: "\n\n", with: " ")
        return String(localized: "\(error.title): \(message) (\(error.code))")
    }

    /// A new pairing file was imported: the old connection goes, the new file is checked.
    func pairingFileReplaced() async {
        if isPreview { endPreview() }
        await pairingChanged()
        await checkNewPairing()
    }
    func requestLocationPermission() { keepAlive.requestPermission() }
    /// Also after a Clear that did not finish, so it can be tried again.
    var canClear: Bool { active != nil || state == .connecting || linkOpen || unclearedPlace != nil }

    /// The pin on the simulated place got a name: the Live Activity, the widget and Shortcuts use it too.
    func renameActive(at c: CLLocationCoordinate2D, to name: String) {
        guard let active, !Demo.isOn, active.distance(to: c) < 1, activeName != name else { return }
        activeName = name
        syncActivity()
    }

    /// A favorite on the simulated place was renamed while the pin is elsewhere, or through iCloud:
    /// the Live Activity, the widget and Shortcuts follow, unless the place got its name elsewhere.
    func favoriteRenamed(at c: CLLocationCoordinate2D, from old: String, to new: String) {
        guard let active, !Demo.isOn, active.distance(to: c) < 1, activeName == old, old != new else { return }
        activeName = new
        syncActivity()
    }

    /// The place the open question is about, so the map can show where the answer sets it.
    var questionPlace: CLLocationCoordinate2D? { askedCode == nil ? nil : askedFor?.coordinate }

    /// `consent` is true only when the user answered the question of the last failed Set or
    /// reconnect (replace the other VPN, download the DDI, add the VPN configuration) with
    /// Continue or Download. The answer sets the place that asked.
    func apply(consent: Bool = false) async {
        // The question was ended meanwhile, e.g. by a Clear from Control Center while its alert was
        // open: there is nothing to agree to, and the pin must not be set in its place.
        if consent, askedFor == nil { return }
        // A route asked about the point it stands at: the answer lets it go on instead of ending it with a Set.
        if consent, route.isActive {
            await resendWithConsent(takeover: answerQuestion())
            return
        }
        let place = consent ? askedFor : nil
        let takeover = consent && answerQuestion()
        if let place {
            await apply(place.coordinate, name: place.name, takeover: takeover)
        } else {
            await apply(target, name: targetName, takeover: takeover)
        }
    }

    /// Set Location: the pin as it was when tapped.
    func apply(at coordinate: CLLocationCoordinate2D, name: String?) async {
        await apply(coordinate, name: name)
    }

    /// For Shortcuts: sets the location and waits for this Set to end, also when it was queued.
    /// The Set runs on its own: if iOS stops the Shortcut, it still finishes, like a tap in the app.
    func setAndWait(_ coordinate: CLLocationCoordinate2D, name: String?) async -> SetOutcome {
        requests += 1
        let request = requests
        waiting.insert(request)
        defer {
            waiting.remove(request)
            outcomes[request] = nil
        }
        target = coordinate
        targetName = name
        Task { await self.apply(coordinate, name: name, request: request) }
        let deadline = Date().addingTimeInterval(Timing.setWait)
        while outcomes[request] == nil, Date() < deadline {
            // A cancelled sleep returns at once; without this check the loop would spin.
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { break }
        }
        return outcomes[request] ?? .notSet
    }

    // Returns whether the answer allows replacing the other VPN; the other consents are stored.
    private func answerQuestion() -> Bool {
        defer {
            askedCode = nil
            askedFor = nil
        }
        switch askedCode {
        case AppError.otherVPNCode: return true
        case AppError.ddiConsentCode: allowDDIDownload()
        case AppError.vpnNoticeCode: tunnel.allowCreate = true
        default: break
        }
        return false
    }

    private func ask(_ code: String, about place: (coordinate: CLLocationCoordinate2D, name: String?)?) {
        guard AppError.questionCodes.contains(code) else { return }
        askedCode = code
        askedFor = place
    }

    private func resolve(_ request: Int?, _ outcome: SetOutcome) {
        guard let request, waiting.contains(request) else { return }
        outcomes[request] = outcome
    }

    private func apply(
        _ coordinate: CLLocationCoordinate2D, name: String?, takeover: Bool = false, request: Int? = nil,
        set: Int? = nil
    ) async {
        // A new Set ends a route; until it is done, the device holds the last point of the route.
        if let position = route.stop() {
            logRouteTimes()
            moveActive(to: position)
            write("route ended by a new Set")
        }
        if isSimulated {
            target = coordinate
            simulate(coordinate)
            return resolve(request, .set)
        }
        let set = set ?? nextSet()
        guard !busy, !clearing else {
            resolve(pending?.request, .notSet)
            pending = Pending(coordinate: coordinate, name: name, takeover: takeover, request: request, set: set)
            if active == nil {
                connectingTo = (coordinate, name, set, Date())
                state = .connecting
            }
            write("queued \(CoordinateParser.format(coordinate))")
            return
        }
        busy = true
        applying = true
        // A direct Set replaces anything still queued.
        resolve(pending?.request, .notSet)
        pending = nil
        var outcome = SetOutcome.notSet
        defer {
            applying = false
            // Consent that this Set did not use (the link was still open) must not carry over.
            tunnel.allowTakeover = false
            tunnel.allowCreate = false
            resolve(request, outcome)
            finishWork()
            releaseIfIdleInBackground()
        }

        target = coordinate
        // A queued Set brings its own name; the pin must not keep the previous one.
        targetName = name
        LastCoordinate.save(coordinate, name: name)
        // Shown as connecting while LocSim is still in the foreground: iOS refuses new activities later.
        connectingTo = (coordinate, name, set, Date())
        // An activity marked outdated after a Clear that did not finish is current again.
        liveActivity.keepFresh()
        // Each Set decides on its own; a queued Set never inherits the answer.
        tunnel.allowTakeover = takeover
        let started = generation
        // When-In-Use updates only start from the foreground, and the user may leave right after tapping.
        if UserDefaults.standard.bool(forKey: SettingsKey.keepAlive) { keepAlive.start() }
        do {
            try await send(coordinate, started: started)
            guard started == generation else { return await discard() }
            // Counted first: the Live Activity reads it when active and state change.
            setCount += 1
            setAt = Date()
            activeSet = set
            activeName = name
            askedCode = nil
            askedFor = nil
            active = coordinate
            state = .active
            // After the state: earlier, the widget would be published once more for the place before.
            unclearedPlace = nil
            outcome = .set
            keepActivityFresh()
            failedResends = 0
            backgroundFailures = 0
            write("set \(CoordinateParser.format(coordinate))")
            // Whether the map is offset shows best at a simulated place in mainland China.
            if ChinaOffset.isInMainland(coordinate.geo) { MapOffsetProbe.shared.start() }
            recents.add(coordinate, name: name)
            // The setting may have been turned off while connecting.
            if UserDefaults.standard.bool(forKey: SettingsKey.keepAlive) { keepAlive.start() } else { keepAlive.stop() }
            startResend()
        } catch {
            guard started == generation else { return await discard() }
            // A failed Set must not fall back to the previous location later.
            stopResending(keepQueued: true)
            active = nil
            // The device side may still be open (e.g. DDI not mounted); the next Set starts fresh.
            // A stuck link is replaced at once: closing it would wait for the call that hangs.
            if !renewLinkIfStuck() { await link.close() }
            syncLink()
            // A Clear made while the link closed has the last word.
            guard started == generation else { return }
            fail(error, about: (coordinate: coordinate, name: name))
            outcome = .failed(AppError(error))
            // The Set start made the activity current again; the place of the unfinished Clear is not.
            markUnclearedStale()
        }
    }

    private func nextSet() -> Int {
        setNumber += 1
        return setNumber
    }

    func clear() async {
        if isPreview {
            endSimulation()
            return
        }
        // A Clear already waits for the device and its generation drops older work. A new generation
        // would keep its late answer from lifting the error. Waiting lets a Shortcut report how it ended.
        if clearing {
            stopResending()
            while clearing {
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
            return
        }
        // Clear is often tapped right before switching to the app being tested.
        let backgroundTime = BackgroundTime("Clear location")
        defer { backgroundTime.end() }
        generation += 1
        stopResending()
        let routePosition = route.stop()
        if routePosition != nil { logRouteTimes() }
        // An open question is about a Set that Clear ends; answering it later would set that place again.
        askedCode = nil
        askedFor = nil
        // Nothing was set yet, so there is nothing to clear on the device. After a Clear that did
        // not finish there is: the normal path below stops the tunnel and settles that place.
        if active == nil, state == .connecting, unclearedPlace == nil {
            // The attempt still running sees the new generation and closes the link itself.
            state = .idle
            // The download is shared and not stopped; the next Set uses the files.
            write(ddiDownloading ? "connection cancelled, DDI download continues" : "connection cancelled")
            await releaseTunnelIfIdle()
            await liveActivity.waitForEnd()
            return
        }
        // Nothing may resend or set while the device clears; a Set made meanwhile runs afterwards.
        clearing = true
        // A second Clear after one that did not finish still concerns the same place.
        let clearedPlace = active.map {
            (coordinate: routePosition ?? $0, name: routePosition == nil ? activeName : nil)
        } ?? unclearedPlace
        active = nil
        let finished = await clearLink()
        // The state is written before anything else can run, so a Set made next is not overwritten.
        // A Set queued while the device cleared already shows that it is connecting and runs next.
        unclearedPlace = finished ? nil : clearedPlace
        if pending != nil {
            if !finished { write("clearing did not finish, the queued Set runs next") }
        } else if finished {
            state = .idle
        } else {
            fail(DeviceError(.clearLocation, "Clearing the location did not finish"))
        }
        clearing = false
        if finished {
            // Not awaited: the location is already back, and stopping the tunnel can take seconds,
            // which would keep a Control Center or Live Activity button busy. If iOS suspends LocSim
            // first, the extension stops the tunnel by itself once the heartbeat is gone.
            Task { await releaseTunnelIfIdle() }
            releaseIfIdleInBackground()
        } else {
            // The device did not confirm; stopping the tunnel is what is left, so it is awaited.
            await releaseTunnelIfIdle()
            markUnclearedStale()
        }
        runPending()
        // iOS may suspend LocSim right after a Clear from a Shortcut.
        await liveActivity.waitForEnd()
    }

    // Releasing the connection can block inside idevice, so Clear must not wait for it forever.
    private func clearLink() async -> Bool {
        // A resend or reconnect holds the device queue for up to 30 s, so a clear behind it would
        // time out. Dropping the link and stopping the tunnel ends the simulation on the device.
        if busy || state.isReconnecting || link.isStuck {
            replaceLink(link.isStuck ? "device did not respond, connection replaced" : "connection dropped to clear")
            // Another app's VPN stays on; the simulation ends once the dropped connection closes.
            let otherVPN = tunnel.usingOtherVPN
            await tunnel.stop()
            write(otherVPN ? "cleared, connection dropped, the other app's VPN stays on" : "cleared, tunnel stopped")
            return true
        }
        let started = generation
        // After the timeout a newer Set may replace the link; a late answer must not close that one.
        let link = self.link
        return await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            Task { @MainActor in
                var cleared = false
                do {
                    try await link.clear()
                    cleared = true
                    self.write("cleared")
                } catch {
                    self.write(error.localizedDescription)
                    await link.close()
                }
                once.finish(true)
                self.syncLink()
                // Only a clear the device confirmed lifts the error; a failed one may not have run.
                if cleared { self.recoverFromLateClear(started) }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: Timing.clearTimeout * 1_000_000_000)
                once.finish(false)
            }
        }
    }

    // The clear only came through after the timeout, so its error no longer applies.
    private func recoverFromLateClear(_ started: Int) {
        guard started == generation else { return }
        unclearedPlace = nil
        guard state.error?.code == AppError.clearFailedCode else { return }
        state = .idle
        releaseIfIdleInBackground()
    }

    func disconnect() async {
        if isPreview { return endPreview() }
        generation += 1
        stopResending()
        route.stop()
        active = nil
        // Closing the connection and the tunnel ends any simulation left on the device.
        unclearedPlace = nil
        state = .idle
        write("disconnected")
        if !renewLinkIfStuck() { await link.close() }
        syncLink()
        await releaseTunnelIfIdle()
    }

    /// Pairing file removed or replaced: the running connection still uses the old one.
    func pairingChanged() async {
        // A check still running uses the old file; its result must not show for the new one.
        generation += 1
        // Possibly another device.
        lastPort = nil
        setPairingCheck(.notChecked)
        PairingStore.clearRejection()
        // LS-402 stays: the place may still be simulated, and a new file does not change that.
        if case .failed(let error) = state, error.code != AppError.clearFailedCode { state = .idle }
        guard pairingInUse else { return }
        await disconnect()
        write("pairing file changed, connection closed")
    }

    /// A failing Set keeps the newer Set queued behind it; Clear and disconnect drop it.
    private func stopResending(keepQueued: Bool = false) {
        if !keepQueued {
            resolve(pending?.request, .notSet)
            pending = nil
        }
        resendAfterWork = false
        failedResends = 0
        backgroundFailures = 0
        resendTask?.cancel()
        resendTask = nil
        // A queued Set runs next and needs it: in the background it could not be started again.
        if !(keepQueued && pending != nil) { keepAlive.stop() }
    }

    // Assigning a @Published value redraws its views even when it did not change.
    private func syncLink() {
        let open = link.hasTunnel
        if linkOpen != open { linkOpen = open }
    }

    private func setPairingCheck(_ check: PairingCheck) {
        if pairingCheck != check { pairingCheck = check }
    }

    /// Replaces a link whose last call never returned. Its queue stays blocked, so the old
    /// link is closed once that call comes back, e.g. after the tunnel was stopped.
    @discardableResult
    private func renewLinkIfStuck() -> Bool {
        guard link.isStuck else { return false }
        replaceLink("device did not respond, connection replaced")
        return true
    }

    private func replaceLink(_ reason: String) {
        let old = link
        link = DeviceLink()
        write(reason)
        old.release()
        syncLink()
    }

    /// The tunnel extension stopped, e.g. another VPN was turned on or iOS ended it.
    private func tunnelDropped(removed: Bool) async {
        write(removed ? "local tunnel stopped, VPN configuration removed" : "local tunnel stopped")
        guard !clearing else { return }
        // Work in progress may just have rebuilt the link; resend once it is done.
        // The first Set may be about to succeed, so this does not depend on `active`.
        if busy {
            resendAfterWork = true
            return
        }
        await link.close()
        syncLink()
        guard active != nil else { return }
        await resend()
    }

    /// Sends right away after returning to the app instead of waiting for the next interval.
    func becameActive() async {
        adoptDroppedPairing()
        Notifier.removeDelivered()
        lastSent = sentAt
        TimeZoneWatch.shared.check()
        // A reload asked for in the background may never have happened; in the foreground it is free.
        // Not when only Control Center or a notification covered the app.
        if returnedFromBackground {
            returnedFromBackground = false
            WidgetSync.reload()
        }
        // The map got no points of a route while in the background.
        route.showCurrent()
        if active != nil {
            // Renewed only when it runs short: every widget change costs a reload.
            liveActivity.keepFresh()
            WidgetSync.keepFresh()
            // Brings back an activity that could not be started or was ended while in the background.
            syncActivity()
        }
        // A moving route sends every second anyway.
        guard active != nil, !isSimulated, !busy, !clearing, !route.isMoving else { return }
        if let sentAt, Date().timeIntervalSince(sentAt) < Double(Timing.minResend) { return }
        await resend()
    }

    func clearLog() { log.clear() }

    #if DEBUG
    /// Layout measurements for devices only available in the Simulator (iPhone Duo).
    func noteLayout(_ line: String) { write(line) }
    #endif

    /// Apple's route steps in test builds, for checking on a device which road each instruction names.
    func noteRoute(_ lines: [String]) {
        for line in lines { write(line) }
    }

    /// Applies the Live Activity setting to a running session. `reshow`: the user turned it on
    /// again, which also brings back an activity swiped away earlier.
    func liveActivityChanged(reshow: Bool = false) {
        if reshow { liveActivity.resetDismissal() }
        syncActivity()
    }

    /// The widgets and the Live Activity show coordinates in the chosen format too.
    func coordinateFormatChanged() {
        WidgetSync.setFavorites(FavoriteList.shared.items)
        syncActivity()
    }

    /// The probe found out that the map is, or is not, offset: a place in mainland China went to the
    /// device converted the other way, so it is sent again.
    func mapOffsetChanged() {
        guard let held, !isSimulated, state == .active, !clearing, !route.isMoving,
              ChinaOffset.isInMainland(held.geo) else { return }
        write("sending again for the new map offset")
        if busy { resendAfterWork = true } else { Task { await resend() } }
    }

    /// Applies a new resend interval now instead of after the current wait.
    func resendIntervalChanged() {
        // A resend in progress, e.g. one that restarts the tunnel, would be cancelled with it.
        // The loop reads the interval each round, so the new value counts from the next wait.
        guard resendTask != nil, !busy else { return }
        startResend()
    }

    // Not in the preview, where the location of the device does not change.
    private func syncActivity() {
        // The widget only shows a real simulation, not the preview or demo mode.
        // While a Clear waits for the device, or did not finish, the location may still be
        // simulated: the widget and the Live Activity keep showing it until that is settled.
        let mayStillShow = clearing || unclearedPlace != nil
        if let active, !isSimulated, state == .active || state.isReconnecting {
            WidgetSync.setActive(
                name: activeName ?? String(localized: "Dropped pin"), at: active, since: setAt)
        } else if (active == nil && !mayStillShow) || isSimulated {
            WidgetSync.clearActive()
        }
        // The demo shows its own activity for the screenshots; a scene change must not end it.
        if Demo.isOn { return }
        guard !isPreview else { return liveActivity.end() }
        if let active {
            guard state == .active || state.isReconnecting else { return }
            if let current = route.route, let end = current.path.end {
                liveActivity.show(
                    name: current.destination ?? String(localized: "Dropped pin"),
                    at: end.coordinate,
                    connecting: false,
                    reconnecting: state.isReconnecting,
                    set: activeSet,
                    startedAt: setAt,
                    route: activityRoute(current))
                return
            }
            liveActivity.show(
                name: activeName ?? String(localized: "Dropped pin"),
                at: active,
                connecting: false,
                reconnecting: state.isReconnecting,
                set: activeSet,
                startedAt: setAt)
        } else if state == .connecting, let next = connectingTo {
            liveActivity.show(
                name: next.name ?? String(localized: "Dropped pin"),
                at: next.coordinate,
                connecting: true,
                reconnecting: false,
                set: next.set,
                startedAt: next.since)
        } else if clearing {
            // Left as it is until the device answers.
        } else if let uncleared = unclearedPlace {
            // A Clear that did not finish: the place may still be simulated, also after a new
            // Set failed, which showed itself as connecting meanwhile.
            liveActivity.show(
                name: uncleared.name ?? String(localized: "Dropped pin"),
                at: uncleared.coordinate,
                connecting: false,
                reconnecting: false,
                set: activeSet,
                startedAt: setAt)
        } else {
            liveActivity.end()
        }
    }

    /// After a Clear that did not finish nothing keeps the place fresh any more: the Live Activity
    /// and the widget turn outdated when the tunnel would have ended. Not while a Set is queued.
    private func markUnclearedStale() {
        guard unclearedPlace != nil, active == nil, pending == nil else { return }
        // One moment, set once: later calls (each switch to the background, a failed Set) must not
        // move it on, or the display would count as current again although the tunnel is long gone.
        let at = unclearedStaleAt ?? Date().addingTimeInterval(TunnelAddress.heartbeatTimeout)
        unclearedStaleAt = at
        let seconds = max(0, at.timeIntervalSinceNow)
        liveActivity.markStale(after: seconds)
        WidgetSync.markStale(after: seconds)
    }
    private var unclearedStaleAt: Date?

    // Without Keep Alive iOS suspends LocSim soon in the background; the activity must turn outdated then.
    private func keepActivityFresh() {
        let background = UIApplication.shared.applicationState == .background
        guard !background || (keepAlive.isRunning && !backgroundDenied) else { return }
        liveActivity.keepFresh()
        WidgetSync.keepFresh()
    }

    /// Applies the Keep Alive setting to a running session.
    func keepAliveChanged(_ on: Bool) {
        // While connecting too: the first Set already started it.
        guard active != nil || state == .connecting, !isSimulated else { return }
        if on { keepAlive.start() } else { keepAlive.stop() }
        // Without it the route would stop unnoticed in the background and jump ahead on return.
        if !on { route.pause() }
    }

    // MARK: - Route

    /// A route starts at the simulated place, toward the pin. The device already holds the start,
    /// so no new connection is needed.
    var canStartRoute: Bool {
        active != nil && state == .active && !isClearing && !setInProgress && !route.isActive && !Demo.isOn
    }

    /// Seconds until a route may move again after an hour of movement; 0 when it may.
    var routeRestLeft: TimeInterval { isSimulated ? 0 : limit.restLeft(at: Date()) }

    /// Without Keep Location in Background the route would stop as soon as the app under test is in front.
    var routeNeedsBackground: Bool {
        !isSimulated && (!UserDefaults.standard.bool(forKey: SettingsKey.keepAlive) || backgroundDenied)
    }

    /// `isAutomatic`: the speeds by road were chosen, `profile` is then `automatic`. Returns whether it started.
    @discardableResult
    func startRoute(
        _ path: RoutePath, profile: SpeedProfile, automatic: SpeedProfile?, isAutomatic: Bool, to name: String?,
        mode: RoutePlayer.Mode, roads: String?, factor: Int = 1
    ) -> Bool {
        guard canStartRoute, !routeNeedsBackground, path.length > 0, path.length <= MovementLimit.maxLength,
              routeRestLeft == 0 else { return false }
        // A plan made before a Set from a widget, Shortcut or Control Center would jump back to its old start.
        guard let active, let start = path.start?.coordinate, active.distance(to: start) < 1 else {
            write("route not started: the location changed since it was planned")
            return false
        }
        // Moves only while LocSim may run in the background; the setting alone does not start it.
        keepAlive.start()
        Notifier.cancelBreakOver()
        // The route sends every second; the resends rest meanwhile.
        resendTask?.cancel()
        resendTask = nil
        // The time on the way is no use of the favorite it started at.
        if !isSimulated { FavoriteUsage.end() }
        route.start(path, origin: activeName, destination: name, mode: mode, profile: profile, automatic: automatic,
                    isAutomatic: isAutomatic, factor: factor)
        // A new route shows again in a Live Activity that was swiped away.
        liveActivity.resetDismissal()
        // The map goes to the moving point and follows it; moving the map or the pin button ends that.
        route.follow = true
        routeSpeedNoted = route.currentSpeed
        routeSpeedNotedAt = Date()
        let speed = route.isAutomatic
            ? "automatic speeds" : String(format: "%.1f km/h", profile.speed(at: 0) * 3.6)
        write("route \(mode.rawValue), \(Int(path.length.rounded())) m, \(speed)")
        if let roads { write("route roads: \(roads)") }
        syncActivity()
        return true
    }

    /// A track from a GPX file: its first point is set like any other place, then it plays as a
    /// route. A Set that fails or asks a question first shows as usual, and the track does not start.
    func playTrack(_ track: TrackStart) async {
        guard let start = track.path.start?.coordinate, !Demo.isOn else { return }
        // Without a Set only when it can start right away; a Set also ends a route that runs,
        // e.g. this track played again.
        let atStart = active.map { $0.distance(to: start) < 1 } ?? false
        if !(canStartRoute && atStart) {
            guard case .set = await setAndWait(start, name: track.name) else {
                write("track not started: its first point was not set")
                return
            }
        }
        // The Set may still be finishing its bookkeeping.
        for _ in 0..<20 where !canStartRoute {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let recorded = track.recorded.map { $0 == track.profile } ?? false
        let started = startRoute(track.path, profile: track.profile, automatic: track.recorded, isAutomatic: recorded,
                                 to: track.name, mode: .track, roads: nil, factor: track.factor)
        // The pin goes to the end, as with Move Here: after arrival it stands on the simulated place
        // instead of offering Move Here back to the start.
        if started, let end = track.path.end?.coordinate {
            target = end
            // A favorite at the end keeps its name, as when the pin is put there by hand.
            targetName = knownName(for: end) ?? track.name
        }
    }

    func pauseRoute() { route.pause() }

    func resumeRoute() {
        guard routeRestLeft == 0, !routeNeedsBackground else { return }
        Notifier.cancelBreakOver()
        route.resume()
    }

    /// Meters per second.
    func setRouteSpeed(_ speed: Double) { route.setSpeed(speed) }

    func setRouteAutomatic() { route.setAutomatic() }

    /// Ends the route where it is; the device keeps that point, as after a Set.
    func endRoute() {
        guard let position = route.stop() else { return }
        logRouteTimes()
        let moved = active.map { $0.distance(to: position) >= 1 } ?? false
        moveActive(to: position)
        if moved, !isSimulated {
            // As at arrival: Recents, Set Last Location and the pin after a restart go to where it ended.
            recents.add(position, name: nil)
            LastCoordinate.save(position, name: nil)
        }
        // A point still on its way may be one step further; the device gets this point right after it.
        if busy { resendAfterWork = true }
        write("route ended at \(CoordinateParser.format(position))")
        lastSent = sentAt
        if active != nil, !isSimulated, resendTask == nil { startResend() }
        syncActivity()
    }

    /// One point of a route: like a resend, but without a log line and without changing the simulated place.
    private func sendRoutePoint(_ point: CLLocationCoordinate2D) async -> RoutePlayer.SendResult {
        if isSimulated {
            // The preview shows the time of its last point, as the device shows its last send; the demo keeps its fixed time.
            if !Demo.isOn { sentAt = Date() }
            return .sent
        }
        guard active != nil, !clearing else { return .skipped }
        guard !busy else { return .busy }
        busy = true
        defer { finishWork() }
        let started = generation
        do {
            try await send(point, started: started)
            guard started == generation else {
                await discard()
                return .skipped
            }
            tunnel.beat()
            if failedResends > 0 { write("reconnected") }
            failedResends = 0
            backgroundFailures = 0
            if state != .active, active != nil { state = .active }
            keepActivityFresh()
            noteRouteSpeed()
            // Distance left in the Live Activity every 20 seconds; the bar moves on its own in between.
            if Date().timeIntervalSince(routeActivityAt) >= 20 { syncActivity() }
            // At the last point the route arrives instead.
            if limit.movingLeft(at: Date()) <= 0, !route.progress.isFinished(at: route.now) {
                // A testing tool, not a way to travel: after an hour the location has to rest.
                write("route paused after an hour of movement")
                route.pause()
                Notifier.routePaused(restLeft: routeRestLeft)
            } else {
                saveLimitIfDue()
            }
            return .sent
        } catch {
            guard started == generation else {
                await discard()
                return .skipped
            }
            failedResends += 1
            let appError = AppError(error)
            write("route point: \(appError.code) \(appError.detail)")
            let inBackground = UIApplication.shared.applicationState == .background
            backgroundFailures = inBackground ? backgroundFailures + 1 : 0
            if backgroundFailures >= Timing.backgroundRetries {
                await giveUp(error)
            } else {
                ask(appError.code, about: held.map { (coordinate: $0, name: String?.none) })
                state = .reconnecting(appError)
            }
            return .failed
        }
    }

    // Paused, resumed, waiting for the device, or a new speed.
    private func routeChanged() {
        if route.isMoving {
            resendTask?.cancel()
            resendTask = nil
        } else if route.isActive, active != nil, !isSimulated, resendTask == nil {
            // Paused or waiting: the resends keep the point, and try it again after a failure.
            startResend()
        }
        if !route.isMoving { lastSent = sentAt }
        syncActivity()
    }

    private func routeArrived(at point: CLLocationCoordinate2D, name: String?) {
        logRouteTimes()
        // The pin may have been renamed or saved as a favorite on the way.
        let name = target.distance(to: point) < 1 ? targetName : name
        // As after a Set of the destination: the Live Activity, the widget and Recents follow.
        activeName = name
        active = point
        setAt = Date()
        setCount += 1
        if !isSimulated {
            recents.add(point, name: name)
            // Set Last Location and the pin after a restart go to where the route arrived.
            LastCoordinate.save(point, name: name)
        }
        lastSent = sentAt
        write("route arrived at \(CoordinateParser.format(point))")
        if !isSimulated, resendTask == nil { startResend() }
        syncActivity()
    }

    /// The device holds another point than the simulated place, e.g. after a route ended midway.
    private func moveActive(to point: CLLocationCoordinate2D) {
        guard let active, active.distance(to: point) >= 1 else { return }
        activeName = nil
        self.active = point
        setAt = Date()
    }

    /// Each change of speed, by hand or by the road in the automatic mode.
    private func noteRouteSpeed() {
        let speed = route.currentSpeed
        let change = abs(speed - routeSpeedNoted)
        guard change > 0.05 else { return }
        // Recorded speeds differ on nearly every stretch: only clear changes, at most every 20 seconds.
        if route.route?.mode == .track, route.isAutomatic {
            guard change > 0.1 * routeSpeedNoted, Date().timeIntervalSince(routeSpeedNotedAt) >= 20 else { return }
        }
        routeSpeedNoted = speed
        routeSpeedNotedAt = Date()
        write("route speed \(Int((speed * 3.6).rounded())) km/h\(route.isAutomatic ? " (automatic)" : "")")
        // The Live Activity shows the speed and the arrival, which both change with it.
        syncActivity()
    }
    private var routeSpeedNoted = 0.0
    private var routeSpeedNotedAt = Date.distantPast

    private func routeMovingChanged(_ moving: Bool) {
        guard !isSimulated else { return }
        if moving { limit.startMoving(at: Date()) } else { limit.stopMoving(at: Date()) }
        saveLimit()
    }

    private func saveLimit() {
        limit.noteSaved(at: Date())
        if let data = try? JSONEncoder().encode(limit) {
            UserDefaults.standard.set(data, forKey: SettingsKey.routeLimit)
        }
    }

    /// While routes moved since the last rest, at most every 30 seconds unless `force`: a restart
    /// counts the real location from about when LocSim ended. A clock set back makes it due too.
    private func saveLimitIfDue(force: Bool = false) {
        guard !isSimulated, limit.usedTime(at: Date()) > 0 else { return }
        let since = Date().timeIntervalSince(limit.savedAt ?? .distantPast)
        if force || since > 30 || since < 0 { saveLimit() }
    }

    /// Technical state for the debug screen of test builds; no coordinates or names.
    func debugLines() -> [String] {
        let stateText: String
        switch state {
        case .idle: stateText = "idle"
        case .connecting: stateText = "connecting"
        case .active: stateText = "active"
        case .reconnecting(let error): stateText = "reconnecting \(error.code)"
        case .failed(let error): stateText = "failed \(error.code)"
        }
        let defaults = UserDefaults.standard
        let hostname = Self.setting(SettingsKey.hostname, default: Defaults.hostname) == Defaults.hostname ? "default" : "custom"
        let portSetting = Self.setting(SettingsKey.port, default: "").isEmpty ? "auto" : "manual"
        let otherVPN = tunnel.usingOtherVPN ? ", using the loopback VPN of another app" : ""
        let now = Date()
        return [
            "state \(stateText), port \(port.map { "\($0)" } ?? "-"), link \(linkOpen ? "open" : "closed"), "
                + "busy \(busy), clearing \(clearing), preview \(isPreview)\(otherVPN)",
            "keep-alive \(keepAlive.isRunning ? "on" : "off"), background location \(backgroundDenied ? "denied" : "ok"), "
                + "last sent \(sentAt.map { "\(Int(now.timeIntervalSince($0))) s ago" } ?? "-"), failed resends \(failedResends)",
            "settings: resend \(defaults.integer(forKey: SettingsKey.resend)) s, keep alive \(defaults.bool(forKey: SettingsKey.keepAlive)), "
                + "auto mount \(defaults.bool(forKey: SettingsKey.autoMount)), hostname \(hostname), port \(portSetting), "
                + "live activity \(defaults.bool(forKey: SettingsKey.liveActivity)), units \(defaults.string(forKey: SettingsKey.units) ?? "automatic")",
            "route limit: moved \(Int(limit.usedTime(at: now) / 60)) min since the last rest, "
                + "\(Int(limit.movingLeft(at: now) / 60)) min left, rest left \(Int(limit.restLeft(at: now))) s",
            "what's new: session \(WhatsNew.sessions) of \(WhatsNew.topSessions) on top, "
                + "page \(defaults.integer(forKey: SettingsKey.whatsNewSeen)) of \(WhatsNew.version) seen",
        ] + route.debugLines()
    }

    private func logRouteTimes() {
        if let times = route.sendTimes { write("route sends: \(times)") }
    }

    /// Progress for the Live Activity, which draws a moving bar from two dates without updates.
    /// Distance and speed are text and only change when the app updates them.
    private func activityRoute(_ current: RoutePlayer.Route) -> SimulationActivityAttributes.ContentState.Route {
        let length = current.path.length
        let unit = RouteText.unit
        let left = RouteText.distance(max(0, length - route.traveled), unit)
        let speed = RouteText.speed(metersPerSecond: route.currentSpeed, unit)
        let detail = String(localized: "\(left) left · \(speed)",
                            comment: "Live Activity during a route: distance left and speed, e.g. 12.3 km left · 80 km/h")
        routeActivityAt = Date()
        // By time, which with speeds by road differs a little from the share of the way; also while
        // it stands, so the bar does not jump on Pause or while waiting for the device.
        let clock = route.now
        let elapsed = route.progress.elapsed(at: clock)
        let remaining = route.progress.remaining(at: clock)
        let done = elapsed + remaining > 0 ? min(1, elapsed / (elapsed + remaining)) : 1
        guard route.isMoving else { return .init(start: nil, end: nil, done: done, detail: detail) }
        let now = Date()
        return .init(
            start: now.addingTimeInterval(-elapsed),
            end: now.addingTimeInterval(remaining),
            done: done, detail: detail)
    }
    private var routeActivityAt = Date.distantPast

    // Covers Clear or a failed Set that finished after the app went to the background.
    private func releaseIfIdleInBackground() {
        guard UIApplication.shared.applicationState == .background else { return }
        Task { await enteredBackground() }
    }

    // Release location updates and any idle tunnel while nothing is simulated.
    func enteredBackground() async {
        returnedFromBackground = true
        if active != nil {
            // Without Keep Alive iOS suspends LocSim and the simulation ends with the tunnel. With it,
            // resends keep moving the date on, so it only passes if iOS ended LocSim.
            let keptAlive = keepAlive.isRunning && !backgroundDenied
            if keptAlive {
                // No new date on every switch to the background: each one would cost a widget reload.
                liveActivity.keepFresh()
                WidgetSync.keepFresh()
            } else {
                // Without it iOS suspends LocSim, and a moving route would jump ahead on return; one
                // waiting for the device would go on once it answers.
                if route.isActive, route.phase != .paused, !isSimulated {
                    write("route paused: no location in the background")
                    route.pause()
                }
                liveActivity.markStale(after: TunnelAddress.heartbeatTimeout)
                WidgetSync.markStale(after: TunnelAddress.heartbeatTimeout)
                // The tunnel ends one heartbeat timeout after the last beat; a beat now makes that
                // the moment the activity turns outdated, not up to a beat interval earlier.
                tunnel.beat(force: true)
            }
        } else {
            markUnclearedStale()
        }
        guard active == nil, state != .connecting, !busy else { return }
        keepAlive.stop()
        if link.hasTunnel {
            await link.close()
            write("idle in background, connection closed")
        }
        await releaseTunnelIfIdle()
    }

    private func finishWork() {
        busy = false
        syncLink()
        if resendAfterWork, pending == nil {
            resendAfterWork = false
            Task { [weak self] in await self?.resend() }
        }
        runPending()
        // Not on every point of a route, which would start a task each time for nothing.
        if active == nil { Task { await releaseTunnelIfIdle() } }
    }

    private func releaseTunnelIfIdle() async {
        guard active == nil, !busy, !clearing, pending == nil else { return }
        await tunnel.stop()
    }

    private func send(_ c: CLLocationCoordinate2D, started: Int) async throws {
        renewLinkIfStuck()
        if !link.isOpen {
            try await reopen(started)
        }
        // Map positions in mainland China may be offset; the device takes GPS positions.
        let gps = MapOffset.device(c)
        do {
            try await link.set(latitude: gps.latitude, longitude: gps.longitude)
        } catch let error where !(error is CancellationError) {
            try ensureCurrent(started)
            write("send failed: \(error.localizedDescription)")
            renewLinkIfStuck()
            try await reopen(started)
            try await link.set(latitude: gps.latitude, longitude: gps.longitude)
        }
        sentAt = Date()
    }

    /// Stops a connection attempt that was started before the last Clear.
    private func ensureCurrent(_ started: Int) throws {
        guard started == generation else { throw CancellationError() }
    }

    // A tunnel survives a switch to cellular but cannot be rebuilt without Wi-Fi.
    private func reopen(_ started: Int) async throws {
        try ensureCurrent(started)
        if link.hasTunnel {
            do {
                try await link.openLocation()
                try ensureCurrent(started)
                write("location channel reopened")
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                write("reopen failed: \(error.localizedDescription)")
                renewLinkIfStuck()
            }
        }
        try await connect(started)
    }

    private func connect(_ started: Int) async throws {
        try ensureCurrent(started)
        // While a location is active the state stays as it is until a resend fails.
        if active == nil { state = .connecting }
        try await openTunnel(started)
        try await finishConnect(started)
    }

    /// Opens the RPPairing tunnel: last known or default port first, Bonjour only when that fails.
    private func openTunnel(_ started: Int) async throws {
        // A file the setup script copied in meanwhile is used for this connection right away.
        if PairingStore.adoptNow() {
            PairingStore.clearRejection()
            setPairingCheck(.notChecked)
            // Possibly another device, as in pairingChanged().
            lastPort = nil
            write("pairing file taken from Documents")
        }
        let pairing = try PairingStore.load()
        let host = TunnelAddress.peer
        try await checkVPNNotice()
        try ensureCurrent(started)
        try await tunnel.start()
        try ensureCurrent(started)
        let hostname = Self.setting(SettingsKey.hostname, default: Defaults.hostname)
        let portText = Self.setting(SettingsKey.port, default: "")
        let manual = PairingPorts.manual(portText)
        if manual == nil, !portText.isEmpty { write("ignoring invalid port \"\(portText)\"") }
        var lastError: Error = DeviceError(.tunnel, "No port to try")
        var tried: UInt16?
        var resetPorts: Set<UInt16> = []
        var localPorts: Set<UInt16> = []

        func attempt(_ candidate: UInt16) async throws -> Bool {
            // A Clear or disconnect while ports are tried stops the search here.
            try ensureCurrent(started)
            do {
                try await link.openTunnel(LinkConfig(host: host, port: candidate, hostname: hostname, pairing: pairing))
                try ensureCurrent(started)
                if port != candidate { port = candidate }
                lastPort = candidate
                return true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Failed because a Clear stopped the tunnel: no Bonjour search, the known port stays.
                try ensureCurrent(started)
                write(error.localizedDescription)
                if TunnelFailure.isReset(error.localizedDescription) { resetPorts.insert(candidate) }
                renewLinkIfStuck()
                if tried == nil || Self.rank(error) >= Self.rank(lastError) { lastError = error }
                return false
            }
        }

        if manual == nil {
            let first = lastPort ?? PortResolver.fallbackPort
            write("tunnel \(host):\(first) (\(lastPort == nil ? "default" : "last used"))")
            if try await attempt(first) {
                write("tunnel up on port \(first)")
                return
            }
            // Kept: only a port that worked replaces it. One failed attempt, e.g. on weak Wi-Fi,
            // must not make the next connection start from the default again.
            tried = first
        }

        let ports: [UInt16]
        var refused = false
        if let manual {
            ports = [manual]
            write("port \(manual) (manual)")
        } else {
            let resolver = PortResolver()
            let services = await resolver.browse()
            try ensureCurrent(started)
            refused = resolver.searchRefused
            localPorts = Set(services.filter(\.isLocal).map(\.port))
            // Names and addresses of other devices on the network stay out of the log.
            for s in services { write("bonjour port \(s.port) \(s.isLocal ? "local" : "remote")") }
            if refused {
                write("bonjour: search refused, Local Network access may be off")
            } else if services.isEmpty {
                write("bonjour: no _remotepairing._tcp service found")
            } else if !services.contains(where: { $0.isLocal }) {
                write("no local service, join any Wi-Fi to connect; cellular works once the tunnel is up")
            }
            ports = PairingPorts.candidates(services).filter { $0 != tried }
        }

        for candidate in ports {
            write("tunnel \(host):\(candidate)")
            if try await attempt(candidate) {
                write("tunnel up on port \(candidate)")
                return
            }
        }
        if refused, Self.rank(lastError) < 3 {
            throw DeviceError(.localNetwork, "Bonjour search refused; last error: \(lastError.localizedDescription)")
        }
        if Self.rank(lastError) < 3, TunnelFailure.refusedSilently(localPorts: localPorts, resetPorts: resetPorts) {
            write("pairing service of this device reset the connection: pairing refused")
            throw DeviceError(.pairingRefused,
                              "The device's pairing service reset the connection; last error: \(lastError.localizedDescription)")
        }
        throw lastError
    }

    // Which failure to report when several ports fail: a refusal says the most, "socket io" the least.
    private static func rank(_ error: Error) -> Int {
        switch AppError(error).code {
        case AppError.rejectedCode: return 3
        case AppError.unreachableCode, AppError.connectionFailedCode: return 2
        case AppError.pairingServiceCode: return 0
        default: return 1
        }
    }

    private static func setting(_ key: String, default value: String) -> String {
        let stored = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespaces) ?? ""
        return stored.isEmpty ? value : stored
    }

    private func finishConnect(_ started: Int) async throws {
        if UserDefaults.standard.bool(forKey: SettingsKey.autoMount) {
            try await ensureDDI(started)
        }
        try await link.openLocation()
        try ensureCurrent(started)
        write("location service ready")
    }

    private func ensureDDI(_ started: Int) async throws {
        let mounted = try await link.isDDIMounted()
        try ensureCurrent(started)
        if mounted {
            write("DDI mounted")
            return
        }
        let method = DDIMethod.current
        // An imported image is the user's choice: no download, no question, no hash check.
        let imported = DDIStore.imported(method)
        guard imported != nil || DDIStore.isDownloaded(method)
                || UserDefaults.standard.bool(forKey: SettingsKey.ddiDownloadAllowed) else {
            throw DeviceError(.ddiConsent, "DDI not mounted and not downloaded")
        }
        write("DDI not mounted, installing (\(method.rawValue)\(imported != nil ? ", imported" : ""))")
        defer { connectStep = nil }
        let dir: URL
        if let imported {
            dir = imported
        } else {
            if !DDIStore.isDownloaded(method) { connectStep = String(localized: "Downloading Developer Disk Image") }
            dir = try await prepareDDI(method)
            try ensureCurrent(started)
        }
        connectStep = String(localized: "Installing Developer Disk Image")
        try await link.mountDDI(from: dir, method: method)
        try ensureCurrent(started)
        write("DDI installed")
    }

    private func startResend() {
        resendTask?.cancel()
        resendTask = Task { [weak self] in
            while !Task.isCancelled {
                // A route waiting for the device tries again sooner than the set interval.
                let base = self?.route.phase == .waiting
                    ? ResendPolicy.minimum : UserDefaults.standard.integer(forKey: SettingsKey.resend)
                let seconds = ResendPolicy.delay(base: base, failures: self?.failedResends ?? 0)
                // A wide tolerance lets iOS bundle the wakeup with others; the heartbeat timeout allows it.
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(Double(seconds) / 3))
                guard !Task.isCancelled else { return }
                await self?.resend()
            }
        }
    }

    /// iOS can drop the simulation, e.g. when another device of the same Apple Account shares
    /// its real location. A fix far from the simulated place means that happened: send again
    /// right away instead of waiting for the next interval.
    private func checkFix(_ fix: CLLocationCoordinate2D, accuracy: CLLocationAccuracy) {
        // A Set or resend in progress sends anyway.
        // A moving route sends every second anyway.
        guard let held, !isSimulated, state == .active, !busy, !clearing, !route.isMoving else { return }
        // The fix is a GPS position, as sent.
        let distance = fix.distance(to: MapOffset.device(held))
        // A coarse fix that may still be at the simulated place is no reset.
        guard distance - max(0, accuracy) > KeepAlive.jump else { return }
        // A reset that keeps coming back must not turn into a send loop.
        if let sentAt, Date().timeIntervalSince(sentAt) < Double(Timing.minResend) { return }
        write("location reset by iOS, sending again")
        Task { await resend() }
    }

    private func resend() async {
        guard let held, !busy, !clearing else { return }
        busy = true
        defer { finishWork() }
        let started = generation
        do {
            try await send(held, started: started)
            guard started == generation else { return await discard() }
            tunnel.beat()
            if failedResends > 0 { write("reconnected") }
            failedResends = 0
            backgroundFailures = 0
            // A question the failed attempts asked is answered by now, e.g. LocSim was selected again in Settings.
            askedCode = nil
            askedFor = nil
            if state != .active, self.active != nil { state = .active }
            // After the state: the Live Activity gets "active" from the state change; an update sent
            // before it could arrive after it and leave "Reconnecting" on screen.
            keepActivityFresh()
            // Standing still after routes counts toward their rest, not as the real location after a restart.
            saveLimitIfDue()
            // A route that waited for the device goes on from where it stood.
            route.deviceBack()
        } catch {
            guard started == generation else { return await discard() }
            failedResends += 1
            let appError = AppError(error)
            write("\(appError.code) \(appError.detail), retry \(failedResends)")
            // In the background, give up after a few attempts instead of retrying for hours.
            let inBackground = UIApplication.shared.applicationState == .background
            backgroundFailures = inBackground ? backgroundFailures + 1 : 0
            if backgroundFailures >= Timing.backgroundRetries {
                await giveUp(error)
            } else {
                // The alert shows during reconnecting too; its answer must count, for the active place.
                ask(appError.code, about: (coordinate: held, name: route.isActive ? nil : activeName))
                state = .reconnecting(appError)
            }
        }
    }

    /// One resend with the consent of an answered question, then the consent is gone again: a later
    /// reconnect on its own must not replace another VPN without asking.
    private func resendWithConsent(takeover: Bool) async {
        // A route point may still be on its way; the consent is for the next attempt.
        var waited = 0
        while busy, waited < 40 {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 1
        }
        tunnel.allowTakeover = takeover
        defer {
            tunnel.allowTakeover = false
            tunnel.allowCreate = false
        }
        await resend()
    }

    private func giveUp(_ error: Error) async {
        let started = generation
        let routePosition = route.stop()
        if routePosition != nil { logRouteTimes() }
        let place = active.map {
            (coordinate: routePosition ?? $0, name: routePosition == nil ? activeName : nil)
        }
        stopResending(keepQueued: true)
        active = nil
        if !renewLinkIfStuck() { await link.close() }
        syncLink()
        guard started == generation else { return }
        fail(error, about: place)
        write("stopped reconnecting")
        // The app under test is in front and sees the real location now; say so.
        if place != nil { Notifier.simulationEnded(code: AppError(error).code) }
        // In the background iOS may suspend LocSim soon; the activity must be gone by then.
        await liveActivity.waitForEnd()
    }

    private func runPending() {
        if pendingCheck, pending == nil {
            pendingCheck = false
            Task { [weak self] in await self?.checkPairing() }
            return
        }
        guard pending != nil else { return }
        // Read the queue when the task runs, so a Set made in between is not overridden.
        Task { [weak self] in
            guard let self, let next = self.pending else { return }
            self.pending = nil
            await self.apply(
                next.coordinate, name: next.name, takeover: next.takeover, request: next.request, set: next.set)
        }
    }

    // Undoes a send that completed after Clear.
    private func discard() async {
        // Stopping the tunnel ends the simulation; a stuck link would only delay that.
        // A Set queued after the Clear is still connecting.
        if renewLinkIfStuck() {
            if active == nil, state == .connecting, pending == nil { state = .idle }
            return
        }
        try? await link.clear()
        await link.close()
        syncLink()
        if active == nil, state == .connecting, pending == nil { state = .idle }
        write("discarded work started before clear")
    }

    /// Tries the pairing file against the device, unless a connection is in use.
    /// After an import: checks only once the VPN configuration exists or another app's loopback
    /// VPN can be used. Before that the check would bring up the iOS prompt, which the setup steps
    /// announce for the first Set.
    func checkNewPairing() async {
        guard await tunnel.startsWithoutPrompt() else { return setPairingCheck(.notChecked) }
        await checkPairing()
    }

    func checkPairing() async {
        guard !isSimulated else { return }
        // A running simulation already proves that the device accepts the file.
        if active != nil, state == .active {
            setPairingCheck(.valid)
            return
        }
        guard active == nil else { return }
        // A second tap while a check runs would only run the same check again afterwards. A new
        // file is checked once the old check has stopped.
        guard runningCheck != generation else { return }
        // Picked up once the current work is done.
        guard !busy else {
            setPairingCheck(.checking)
            pendingCheck = true
            return
        }
        busy = true
        let started = generation
        runningCheck = started
        // Hostname or port changed meanwhile: this check is for the old values and reports nothing.
        let token = checkToken
        defer {
            if checkToken == token { runningCheck = nil }
            tunnel.allowCreate = false
            finishWork()
        }
        setPairingCheck(.checking)
        do {
            renewLinkIfStuck()
            try await openTunnel(started)
            await link.close()
            guard checkToken == token else { return }
            // The file was replaced meanwhile; the next check reports on the new one.
            guard started == generation else { return setPairingCheck(.notChecked) }
            setPairingCheck(.valid)
            write("pairing file valid")
        } catch is CancellationError {
            // A Clear stopped the check; the device side must not stay open. A link stuck in a call
            // that never returns is replaced; closing it would wait for that call.
            if !renewLinkIfStuck() { await link.close() }
            if checkToken == token { setPairingCheck(.notChecked) }
        } catch {
            guard checkToken == token else { return }
            guard started == generation else { return setPairingCheck(.notChecked) }
            let appError = AppError(error)
            setPairingCheck(appError.rejectsPairing ? .rejected(appError) : .unreachable(appError))
            write("pairing check: \(appError.code) \(appError.detail)")
        }
    }

    /// Before LocSim adds its VPN configuration: iOS turns off another VPN that is selected, so the
    /// user is told first, also when the configuration was deleted later. Not needed while it exists,
    /// or while another app's loopback VPN is used instead.
    func needsVPNNotice() async -> Bool {
        guard !isSimulated, !tunnel.allowCreate else { return false }
        let silent = await tunnel.startsWithoutPrompt()
        return !silent
    }

    /// Continue in the notice: the next tunnel start may add the configuration. A notice that a
    /// Shortcut or a reconnect left open is answered with it.
    func acceptVPNNotice() {
        tunnel.allowCreate = true
        if state.error?.code == AppError.vpnNoticeCode, active == nil {
            askedCode = nil
            askedFor = nil
            state = .idle
        }
    }

    private func checkVPNNotice() async throws {
        guard await needsVPNNotice() else { return }
        throw DeviceError(.vpnNotice, "VPN configuration not added yet")
    }

    /// Downloads the DDI ahead of time, e.g. on cellular, so that connecting later only mounts it.
    func downloadDDI() async throws {
        allowDDIDownload()
        do {
            _ = try await prepareDDI(DDIMethod.current)
        } catch {
            let appError = AppError(error)
            write("DDI download: \(appError.code) \(appError.detail)")
            throw error
        }
        write("DDI downloaded")
        ddiQuestionAnswered()
    }

    /// Takes a folder or files picked in Settings; connecting then installs them instead of the download.
    func importDDI(_ urls: [URL]) async throws {
        let method = DDIMethod.current
        do {
            try await Task.detached(priority: .userInitiated) {
                try DDIStore.importImage(from: urls, for: method)
            }.value
        } catch {
            write("DDI import failed: \(error)")
            throw error
        }
        write("DDI imported (\(method.rawValue))")
        ddiQuestionAnswered()
    }

    func removeImportedDDI() {
        DDIStore.removeImported()
        write("imported DDI removed")
    }

    // The question of the last Set is answered; the next Set mounts the image.
    private func ddiQuestionAnswered() {
        if state.error?.code == AppError.ddiConsentCode, active == nil {
            askedCode = nil
            askedFor = nil
            state = .idle
        }
    }

    private func prepareDDI(_ method: DDIMethod) async throws -> URL {
        ddiDownloads += 1
        ddiDownloading = true
        defer {
            ddiDownloads -= 1
            ddiDownloading = ddiDownloads > 0
        }
        return try await DDIStore.prepare(method) { [weak self] line in self?.write(line) }
    }

    func allowDDIDownload() {
        UserDefaults.standard.set(true, forKey: SettingsKey.ddiDownloadAllowed)
    }

    /// Hostname or port changed: a check still running is for the old values. It is dropped, and a
    /// new tap checks again right away.
    func resetPairingCheck() {
        checkToken += 1
        runningCheck = nil
        setPairingCheck(.notChecked)
    }

    func startPreview() {
        guard active == nil else { return }
        isPreview = true
        write("preview started")
    }

    func endPreview() {
        endSimulation()
        isPreview = false
    }

    #if DEBUG
    /// Screenshots: a route by car from the demo place to Amsterdam Centraal, partway already.
    /// Apple Maps plans it; without a connection it is a straight line.
    private func startDemoRoute() async {
        let start = Demo.place.coordinate
        let end = Demo.routeEnd.coordinate
        target = end
        targetName = Demo.routeEnd.name
        let unit = RouteText.unit
        let plan = try? await RoutePlanner.plan(from: start, to: end, mode: .driving, unit: unit)
        let path = plan?.path ?? RoutePath([GeoPoint(start), GeoPoint(end)])
        let fixed = SpeedProfile.constant(RouteSpeed.metersPerSecond(RouteSpeed.presets(unit)[3], unit))
        route.start(path, origin: activeName, destination: Demo.routeEnd.name, mode: plan == nil ? .straight : .driving,
                    profile: plan?.automatic ?? fixed, automatic: plan?.automatic, isAutomatic: plan?.automatic != nil)
        route.follow = false
        route.demoSkip(to: path.length * Demo.routeShare)
        // tools/screenshots.sh waits for this before it takes the shot.
        FileManager.default.createFile(atPath: Demo.routeReady.path, contents: nil)
    }
    #endif

    private func endSimulation() {
        route.stop()
        active = nil
        state = .idle
        sentAt = nil
        if port != nil { port = nil }
        write("preview cleared")
    }

    private func simulate(_ coordinate: CLLocationCoordinate2D) {
        setAt = Date()
        activeName = targetName
        active = coordinate
        state = .active
        port = Demo.isOn ? PortResolver.fallbackPort : nil
        sentAt = Demo.isOn ? Demo.sentTime : Date()
        setCount += 1
        // Only Sets on the device count as recent places; the demo has its own list.
        if !isSimulated { recents.add(coordinate, name: targetName) }
        write("set \(CoordinateParser.format(coordinate)) (demo)")
    }

    private func fail(_ error: Error, about place: (coordinate: CLLocationCoordinate2D, name: String?)? = nil) {
        let appError = AppError(error)
        ask(appError.code, about: place)
        state = .failed(appError)
        write("\(appError.code) \(appError.detail)")
    }

    private func write(_ line: String) {
        log.add("\(Self.timeFormat.string(from: Date())) \(line)", limit: Timing.logLines)
    }
}

@MainActor
final class LogStore: ObservableObject {
    struct Line: Identifiable {
        let id: Int
        let text: String
    }

    @Published private(set) var lines: [Line] = []
    private var next = 0

    var text: String { lines.map(\.text).joined(separator: "\n") }

    func add(_ text: String, limit: Int) {
        lines.append(Line(id: next, text: text))
        next += 1
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    func clear() { lines.removeAll() }
}

/// Asks iOS for a little time to finish, e.g. for a Clear tapped right before leaving the app.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

@MainActor
private final class ResumeOnce {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func finish(_ result: Bool) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}

import LocSimCore
import MapKit
import SwiftUI
import UniformTypeIdentifiers

struct MapScreen: View {
    @EnvironmentObject private var session: SimulationSession
    @EnvironmentObject private var favorites: FavoriteList
    @EnvironmentObject private var recents: RecentList
    @StateObject private var search = PlaceSearch()
    @ObservedObject private var requests = ExternalRequests.shared
    // Redraws the map once per point while a route runs; the session itself stays quiet meanwhile.
    @ObservedObject private var route = RoutePlayer.shared
    @State private var showRoute = false
    // The map is taken out a few seconds into the background: MapKit's tiles and renderer take most
    // of LocSim's memory, and nobody sees the map while the app under test is in front.
    @State private var mapSuspended = false
    @State private var suspendTask: Task<Void, Never>?
    // Kept from the last camera change, so following a route keeps the zoom.
    @State private var cameraDistance: Double = 1500
    // From the last camera change too; a route that turned the map turns it back to north.
    @State private var cameraHeading: Double = 0
    @State private var camera: MapCameraPosition = .automatic
    @AccessibilityFocusState private var routeTitleFocused: Bool
    @State private var showSettings = false
    @State private var showWelcome = false
    @State private var showWhatsNew = false
    @State private var showSurveyInvite = false
    @State private var showSurvey = false
    /// Take Part in the invitation: the questions open once it has closed.
    @State private var surveyAccepted = false
    /// The pending invitation; any sheet or alert that opens cancels it.
    @State private var surveyInvite: Task<Void, Never>?
    @State private var showFavorites = false
    @State private var favoritePick: Favorite?
    @ObservedObject private var gpx = GPXImport.shared
    @State private var showImport = false
    /// Played once the import sheet has closed, like a favorite picked in Favorites.
    @State private var trackPick: TrackStart?
    /// Played once the notice before the first VPN configuration is answered.
    @State private var noticeTrack: TrackStart?
    /// A widget or quick action that arrived while a sheet was open; run once it has closed.
    @State private var deferredRequest: ExternalRequests.Kind?
    @State private var naming = false
    @State private var favoriteName = ""
    // Where the star was tapped: the pin may move while the name is typed.
    @State private var namingAt: CLLocationCoordinate2D?
    @State private var removingFavorite: Favorite?
    @State private var confirmClearRecents = false
    // Counts keyboard searches, so only the newest one ends the progress indicator.
    @State private var searches = 0
    @State private var searching = false
    @State private var searchError: String?
    @State private var shownError: AppError?
    @ObservedObject private var timeZone = TimeZoneWatch.shared
    @ObservedObject private var mapProbe = MapOffsetProbe.shared
    @State private var showTimeZoneHelp = false
    @State private var droppedPins = 0
    @State private var feedback = 0
    @State private var resolving: String?
    @State private var mapCenter: CLLocationCoordinate2D?
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var locationOff = false
    @State private var question: AppError?
    // A question that came while a sheet was open; an alert under a sheet would not show.
    @State private var deferredQuestion: AppError?
    @State private var vpnNotice = false
    @State private var webPage: WebPage?
    @State private var suggestionsHeight: CGFloat = 0
    @FocusState private var searchFocused: Bool
    @Namespace private var mapScope
    @State private var mapFrame: CGRect = .zero
    private var mapBottom: CGFloat { mapFrame.maxY }
    @State private var containerWidth: CGFloat = 0
    // MapKit turns the map with the screen but moves its markers only afterwards; they are hidden
    // for that moment, so the pin is never seen in the wrong place.
    @State private var markersHidden = false
    @State private var markerTask: Task<Void, Never>?
    @State private var containerHeight: CGFloat = 0
    // Top of the keyboard in global coordinates, 0 while it is hidden.
    @State private var keyboardTop: CGFloat = 0
    // Only the edges the layout uses: the bottom inset changes with every keyboard frame.
    // Large until measured, so the first layout pass keeps the normal top bar offset.
    @State private var topInset: CGFloat = 100
    @State private var bottomInset: CGFloat = 0
    @State private var trailingInset: CGFloat = 0
    @State private var leadingInset: CGFloat = 0
    // Which side the Dynamic Island is on while the iPhone is held sideways; nil upright.
    @State private var islandOnLeading: Bool?
    @State private var panelLeading: CGFloat = 0
    // Trailing edge of the search and panel column in sidebar layout.
    @State private var columnTrailing: CGFloat = 0
    @State private var panelTop: CGFloat = .infinity
    @State private var topBarBottom: CGFloat = 0
    @State private var locateTask: Task<Void, Never>?
    // Camera changes before this come from fly(to:), not from the user.
    @State private var flyingUntil = Date.distantPast
    // The pin as it was when Set was tapped here; that result needs no camera follow.
    @State private var setFromApp: CLLocationCoordinate2D?
    // Annotations added before the map has settled stay invisible until the next redraw.
    @State private var mapReady = false
    // Cancelled by any newer choice, so a late result cannot move the pin back.
    @State private var searchTask: Task<Void, Never>?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // Compact height is an iPhone held sideways.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    // Shown while nothing is simulated, once location access is allowed.
    @State private var showsUserLocation = false
    @AppStorage(SettingsKey.mapStyle) private var mapStyle = MapStyleOption.standard.rawValue
    @AppStorage(SettingsKey.zoom) private var zoom = ZoomOption.district.rawValue
    @AppStorage(SettingsKey.autoApply) private var autoApply = false
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @AppStorage(SettingsKey.precision) private var precision = 5
    @AppStorage(SettingsKey.coordinateFormat) private var coordinateFormat = CoordinateFormat.decimal.rawValue
    @AppStorage(SettingsKey.recentsEnabled) private var recentsEnabled = true

    // Split in three: as one chain of modifiers the body is too much for the type checker.
    var body: some View {
        withPresentations(withFeedback(layers))
            // Behind everything and only while the probe runs; see MapOffsetProbe.
            .background {
                if mapProbe.isRunning {
                    MapOffsetProbeView()
                        .frame(width: 1, height: 1)
                        .opacity(0.01)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onAppear {
                let start: MapCameraPosition = Demo.camera
                    ?? .camera(MapCamera(centerCoordinate: session.target, distance: zoom))
                camera = start
                mapCenter = session.target
                // Saved before names were kept, or set from a Shortcut with bare coordinates.
                if session.targetName == nil { session.targetName = session.knownName(for: session.target) }
                showRealPositionIfAllowed()
                MapOffsetProbe.shared.start()
                if !session.hasPairing { showWelcome = true } else { showWhatsNewIfDue(); inviteToSurveySoon() }
                askForNotificationsIfFree()
                showDemo()
            }
            // Here, not on the map: a route often ends in the background, when the map is taken out.
            .onChange(of: route.isActive) { _, active in
                guard !active else { return }
                routeTitleFocused = false
                // After the other changes of this update: an arrival out of view flies there, north up already.
                Task { @MainActor in turnNorthAfterRoute() }
            }
    }

    /// On wide screens, such as the unfolded iPhone Duo held sideways, search and panel form a
    /// column at the leading edge and the map gets the rest, instead of a wide panel across it.
    // The full width: a side status bar must not take the sidebar away.
    /// The Duo's unfolded screen: a column with search and panel beside the map.
    private var usesSidebar: Bool {
        !phoneLandscape && containerWidth + leadingInset + trailingInset >= Metrics.sidebarMinWidth
    }

    /// An iPhone held sideways: search across the top, the panel at the bottom right and the map
    /// buttons at the bottom left, so the low screen keeps as much map as possible.
    private var phoneLandscape: Bool { verticalSizeClass == .compact }

    /// Sideways, only the Dynamic Island's side needs its inset; the other side goes nearer the edge.
    private var freeSide: Edge.Set {
        // Without side insets (iPhone SE) both sides are already the same distance from the edge.
        guard phoneLandscape, leadingInset > 0, trailingInset > 0, let islandOnLeading else { return [] }
        return islandOnLeading ? .trailing : .leading
    }

    /// The iPhone Duo's status bar runs down one side only. An iPhone held sideways has insets on
    /// both sides instead (Dynamic Island, home indicator); nothing may go under those.
    private var sideStatusColumn: Bool { trailingInset > 0 && leadingInset == 0 }

    private var chromeWidth: CGFloat { usesSidebar ? Metrics.sidebarWidth : 640 }

    /// The sidebar column is far taller than the iPhone SE the fixed cap was made for.
    private var panelMaxHeight: CGFloat {
        // Sideways on an iPhone the column is lower than the usual cap; the panel must stay below the bar.
        if verticalSizeClass == .compact { return max(120, containerHeight - barBottom - 24) }
        return usesSidebar ? max(Metrics.panelMaxHeight, containerHeight - barBottom - 24) : Metrics.panelMaxHeight
    }

    /// Ends above the keyboard: the layers ignore it, and rows behind it could not be reached.
    private var dropdownMaxHeight: CGFloat {
        guard keyboardTop > 0, topBarBottom > 0 else { return Metrics.dropdownMaxHeight }
        return max(88, min(Metrics.dropdownMaxHeight, keyboardTop - topBarBottom - Metrics.dropdownGap - 8))
    }

    /// On the iPhone Duo's cover screen the system bar runs down the side, over the map. The
    /// panel and the pin and locate buttons reach under it too, so they get the full width.
    private var extendsIntoSideBar: Bool { !usesSidebar && sideStatusColumn }

    // On the cover screen the bar starts about where the system's own controls begin.
    private var barTop: CGFloat {
        max(Metrics.barTop, (extendsIntoSideBar ? Metrics.coverTopGap : Metrics.minTopGap) - topInset)
    }
    private var barBottom: CGFloat { barTop + Metrics.control }

    private var layers: some View {
        ZStack(alignment: usesSidebar || phoneLandscape ? .topLeading : .top) {
            Group {
                if mapSuspended {
                    Color(.systemBackground)
                } else {
                    map
                }
            }
                .ignoresSafeArea()
                // VoiceOver reads search and panel first, then the map.
                .accessibilitySortPriority(-1)
            topBar
                .frame(maxWidth: phoneLandscape ? .infinity : chromeWidth)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .ignoresSafeArea(.container, edges: freeSide)
                .padding(freeSide, Metrics.freeSideGap)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    topBarBottom = $0.maxY
                    columnTrailing = $0.maxX
                }
        }
        .overlay(alignment: usesSidebar ? .bottomLeading : phoneLandscape ? .bottomTrailing : .bottom) {
            VStack(spacing: 0) {
                if !usesSidebar && !phoneLandscape {
                    HStack {
                        Spacer()
                        mapButtons
                    }
                    .padding(.horizontal, Metrics.margin)
                    .padding(.bottom, 10)
                }
                bottomPanel
            }
            .frame(maxWidth: phoneLandscape ? Metrics.landscapePanelWidth : chromeWidth)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .ignoresSafeArea(.keyboard)
            .ignoresSafeArea(.container, edges: freeSide)
            .padding(freeSide, Metrics.freeSideGap)
            .ignoresSafeArea(.container, edges: extendsIntoSideBar ? .trailing : [])
            // The cover screen leaves more room below than the home indicator needs.
            // Never closer than 12 pt to the edge, whatever the device reports below.
            .padding(.bottom, extendsIntoSideBar ? -min(Metrics.coverBottomTrim, max(0, bottomInset - 8)) : 0)
        }
        .overlay(alignment: .bottomLeading) {
            // Sideways the buttons stand at the left, above MapKit's legal link.
            if phoneLandscape {
                mapButtons
                    .padding(.leading, Metrics.margin)
                    .padding(.bottom, Metrics.legalHeight + Metrics.legalInset)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .ignoresSafeArea(.keyboard)
                    .ignoresSafeArea(.container, edges: freeSide.intersection(.leading))
                    .padding(freeSide.intersection(.leading), Metrics.freeSideGap)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            // Beside the column the buttons sit at the map's own edge, under the side status bar
            // like on the cover screen.
            if usesSidebar {
                mapButtons
                    .padding(.trailing, Metrics.margin)
                    .padding(.bottom, 4)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .ignoresSafeArea(.keyboard)
                    .ignoresSafeArea(.container, edges: sideStatusColumn ? .trailing : [])
            }
        }
        .overlay(alignment: usesSidebar || phoneLandscape ? .topLeading : .top) {
            dropdown
                .padding(.horizontal, Metrics.margin)
                .padding(.top, barBottom + Metrics.dropdownGap)
                .frame(maxWidth: phoneLandscape ? Metrics.landscapeSearchWidth + Metrics.control + 8 + 2 * Metrics.margin : chromeWidth)
                .ignoresSafeArea(.container, edges: freeSide.intersection(.leading))
                .padding(freeSide.intersection(.leading), Metrics.freeSideGap)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if containerWidth > 0, width != containerWidth { hideMarkersWhileTurning() }
            containerWidth = width
            updateIslandSide()
        }
        // Turning from one side to the other keeps the width, so the rotation itself is watched too;
        // the interface orientation is read once the rotation has been applied.
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                updateIslandSide()
            }
        }
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications() }
        .onChange(of: verticalSizeClass) { _, _ in updateIslandSide() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { containerHeight = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // Not UIScreen.main: on the iPhone Duo it is unclear which display that is.
            keyboardTop = frame.height > 0 ? frame.minY : 0
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardTop = 0
        }
        // The controls are rebuilt in other places when the layout switches; VoiceOver should look again.
        .onChange(of: usesSidebar) { _, _ in AccessibilityNotification.LayoutChanged().post() }
        // Turning the phone moves the buttons and the panel too.
        .onChange(of: phoneLandscape) { _, _ in AccessibilityNotification.LayoutChanged().post() }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingInset = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leadingInset = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        #if DEBUG
        .onGeometryChange(for: String.self) { proxy in
            let i = proxy.safeAreaInsets
            let s = proxy.size
            return "layout \(Int(s.width))x\(Int(s.height)) insets t\(Int(i.top)) l\(Int(i.leading)) b\(Int(i.bottom)) r\(Int(i.trailing))"
        } action: { session.noteLayout($0) }
        #endif
        .ignoresSafeArea(.keyboard)
        .mapScope(mapScope)
    }

    /// On both screens of the iPhone Duo the compass joins the pin and locate buttons.
    private var compassWithButtons: Bool { usesSidebar || extendsIntoSideBar || phoneLandscape }

    // Where the top of the iPhone, with the Dynamic Island, is. The device orientation says it
    // directly; the scene's interface orientation stayed unknown on iOS 26 and later.
    private func updateIslandSide() {
        guard phoneLandscape else { return islandOnLeading = nil }
        switch UIDevice.current.orientation {
        // Turned to the left: the top of the device, and the island, is on the left.
        case .landscapeLeft: islandOnLeading = true
        case .landscapeRight: islandOnLeading = false
        // Flat on a table or upside down: keep the side last seen.
        default: break
        }
    }

    private func hideMarkersWhileTurning() {
        markerTask?.cancel()
        markersHidden = true
        markerTask = Task { @MainActor in
            // A little longer than the system's rotation animation.
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                markersHidden = false
            } else {
                withAnimation(.easeOut(duration: 0.2)) { markersHidden = false }
            }
        }
    }

    private var mapButtons: some View {
        VStack(spacing: 10) {
            if compassWithButtons {
                MapCompass(scope: mapScope)
                    .frame(width: Metrics.control)
            }
            pinButton
            locateButton
        }
    }

    private func withFeedback(_ content: some View) -> some View {
        content
        .sensoryFeedback(trigger: session.setCount) { _, _ in haptics ? .success : nil }
        .onChange(of: session.setCount) { _, _ in
            // Its plan starts at the place before; a Set from a widget or Shortcut makes it outdated.
            showRoute = false
            // With the place: another announcement right after would otherwise cut it short.
            let place = session.announcedPlace
            let spokenPlace = place.map { $0.name ?? CoordinateParser.spoken($0.coordinate) }
            AccessibilityNotification.Announcement(
                spokenPlace.map { String(localized: "Location set: \($0)") } ?? String(localized: "Location set")).post()
            // A Shortcut can set a place the map does not show; the map follows it there.
            // A Set from this screen does not: the user may have panned away on purpose,
            // and a fly still running would only restart.
            let fromApp = setFromApp.map { same($0, session.active) } ?? false
            setFromApp = nil
            if let active = session.active, !fromApp, Date() >= flyingUntil, !isVisible(active) {
                fly(to: active)
            }
        }
        .sensoryFeedback(trigger: session.state) { old, new in
            guard haptics, old != new, case .failed = new else { return nil }
            return .error
        }
        .sensoryFeedback(trigger: feedback) { _, _ in haptics ? .impact(weight: .light) : nil }
        // Quick actions and widget taps; also delivered when they arrived before this screen.
        .onReceive(requests.$next) { request in
            guard let request else { return }
            requests.next = nil
            handle(request.kind)
        }
        .onChange(of: session.state) { old, new in
            announce(old, new)
            if new.error != nil { setFromApp = nil }
            if let error = new.error, AppError.questionCodes.contains(error.code) {
                if showSettings || showFavorites || webPage != nil || showWelcome || showWhatsNew || showSurveyInvite || showSurvey || showRoute
                    || showImport {
                    deferredQuestion = error
                } else {
                    question = error
                }
            } else {
                // Answered another way, e.g. LocSim selected again in Settings: the question is outdated.
                if let asked = question, new.error?.code != asked.code { question = nil }
                if let asked = deferredQuestion, new.error?.code != asked.code { deferredQuestion = nil }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                showsUserLocation = false
                MapOffsetProbe.shared.stop()
            }
            if phase == .active {
                showRealPositionIfAllowed()
                MapOffsetProbe.shared.start()
                inviteToSurveySoon()
            } else {
                surveyInvite?.cancel()
            }
            suspendMapInBackground(phase)
        }
        .onChange(of: session.state) { _, _ in showRealPositionIfAllowed() }
        // A sheet or alert that opens puts the invitation off until it has closed.
        .onChange(of: somethingShown) { _, shown in
            if shown {
                if !showSurveyInvite { surveyInvite?.cancel() }
            } else {
                inviteToSurveySoon()
            }
        }
        // A Clear from Control Center or a Shortcut ends an open question; its alert goes with it.
        .onChange(of: session.isClearing) { _, clearing in if clearing { question = nil } }
        // A renamed favorite renames the pin on it, unless the pin got its name elsewhere. The
        // simulated place follows too when the pin is elsewhere or iCloud renamed it, and so do
        // recent places with the old name.
        .onChange(of: favorites.items) { old, new in
            for after in new {
                guard let before = old.first(where: { $0.id == after.id }), after.name != before.name else { continue }
                recents.rename(at: before.coordinate, from: before.name, to: after.name)
                if before.coordinate.distance(to: session.target) < 1, session.targetName == before.name {
                    session.targetName = after.name
                    if LastCoordinate.isSaved, same(LastCoordinate.load(), session.target) {
                        LastCoordinate.save(session.target, name: after.name)
                    }
                    session.renameActive(at: session.target, to: after.name)
                } else {
                    session.favoriteRenamed(at: before.coordinate, from: before.name, to: after.name)
                    if LastCoordinate.isSaved, same(LastCoordinate.load(), before.coordinate),
                       LastCoordinate.loadName() == before.name {
                        LastCoordinate.save(before.coordinate, name: after.name)
                    }
                }
            }
        }
        .onChange(of: session.active == nil) { _, idle in
            if idle {
                showRoute = false
                showRealPositionIfAllowed()
            } else {
                showsUserLocation = false
                locateTask?.cancel()
            }
        }
    }

    private func withPresentations(_ content: some View) -> some View {
        content
        .sheet(isPresented: $showWelcome, onDismiss: {
            // New users see the new features once set up, or in the preview.
            if deferredRequest == nil, deferredQuestion == nil, session.hasPairing || session.isPreview {
                showWhatsNewIfDue()
                askForNotificationsIfFree()
            }
            runDeferredRequest()
        }) {
            WelcomeView().environmentObject(session)
        }
        .sheet(isPresented: $showWhatsNew, onDismiss: {
            askForNotificationsIfFree()
            runDeferredRequest()
        }) {
            WhatsNewView()
        }
        .sheet(isPresented: $showSurveyInvite, onDismiss: {
            let accepted = surveyAccepted
            surveyAccepted = false
            // A request from outside or a question that waited goes first.
            if accepted, deferredRequest == nil, deferredQuestion == nil, !somethingShown {
                showSurvey = true
            } else {
                runDeferredRequest()
            }
        }) {
            SurveyInviteView { surveyAccepted = true }
        }
        .sheet(isPresented: $showSurvey, onDismiss: runDeferredRequest) {
            SurveyView()
        }
        .webPageSheet($webPage, onDismiss: runDeferredRequest)
        .sheet(isPresented: $showRoute, onDismiss: {
            // Closed by Start: VoiceOver goes to the title of the route, which says where it goes.
            if route.isActive { focusRouteTitle() }
            runDeferredRequest()
        }) {
            if let active = session.active {
                RouteSheet(start: active, destination: session.target, name: session.targetName)
                    .environmentObject(session)
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: runDeferredRequest) {
            SettingsView()
                .environmentObject(session)
                .environmentObject(recents)
        }
        .sheet(isPresented: $showImport, onDismiss: {
            runDeferredRequest()
            guard let track = trackPick else { return }
            trackPick = nil
            play(track)
        }) {
            if let opened = gpx.opened {
                GPXImportView(opened: opened) { track in
                    trackPick = track
                    showImport = false
                }
                .environmentObject(session)
                .environmentObject(favorites)
            }
        }
        // The pick is applied once the sheet is gone: a setup sheet opened while this one
        // is still closing would not appear.
        .sheet(isPresented: $showFavorites, onDismiss: {
            runDeferredRequest()
            guard let favorite = favoritePick else { return }
            favoritePick = nil
            select(favorite.coordinate, name: favorite.name, apply: autoApply)
        }) {
            FavoritesView { favorite in
                favoritePick = favorite
                showFavorites = false
            }
            .equatable()
            .environmentObject(favorites)
        }
        .alert(
            shownError?.title ?? "",
            isPresented: Binding(get: { shownError != nil }, set: { if !$0 { shownError = nil } }),
            presenting: shownError
        ) { error in
            Button("Copy Details") { Clipboard.copy(error.report) }
            Button("OK", role: .cancel) {}
        } message: { error in
            Text("\(errorMessage(error))\n\nError \(error.code)")
        }
        .alert(
            question?.title ?? "",
            isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
            presenting: question
        ) { error in
            // Only this button gives consent; a Set that was waiting in the queue never does.
            Button(error.code == AppError.ddiConsentCode ? String(localized: "Download") : String(localized: "Continue")) {
                // No setFromApp here: the question may come from a Shortcut or a reconnect, and the
                // map then follows the place once it is set (it stays put when the place is in view).
                Task { await session.apply(consent: true) }
            }
            // The notice before the first VPN configuration leads to the system prompt, which can
            // be declined; a way around it is not offered (guideline 5.1.1).
            if error.code != AppError.vpnNoticeCode {
                Button("Cancel", role: .cancel) {}
            }
        } message: { error in
            // The general LS-207 text names Set Location and Continue; in this alert Continue is all that is left.
            Text(error.code == AppError.otherVPNCode
                 ? String(localized: "LocSim's local connection replaces it while a location is active. Select your VPN again in Settings afterwards.")
                 : error.message)
        }
        // Before the very first Set: iOS turns off another selected VPN when LocSim's configuration is added.
        .alert(AppError(DeviceError(.vpnNotice, "")).title, isPresented: $vpnNotice) {
            // Only Continue: a notice before a system prompt must lead to it (guideline 5.1.1).
            Button("Continue") {
                session.acceptVPNNotice()
                if let track = noticeTrack {
                    noticeTrack = nil
                    play(track)
                } else {
                    setLocation()
                }
            }
        } message: {
            Text(AppError(DeviceError(.vpnNotice, "")).message)
        }
        .alert("Time Zone Changed", isPresented: $showTimeZoneHelp) {
            // Apps may only open their own page in Settings; the message names the path from there.
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            // Until the next simulation, which may be in another time zone.
            Button("Hide Until Next Location") { timeZone.dismiss() }
            Button("OK", role: .cancel) {}
        } message: {
            if let zone = timeZone.changedTo { Text(TimeZoneWatch.help(for: zone)) }
        }
        .alert("Location access is off", isPresented: $locationOff) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow location access for LocSim in Settings to show your position.")
        }
        .alert("Save favorite", isPresented: $naming) {
            TextField("Name", text: $favoriteName)
            Button("Save") { saveFavorite() }
            Button("Cancel", role: .cancel) {}
        }
        // Favorites may be synced to other devices; one tap on the star should not remove one.
        .alert(
            removingFavorite.map { String(localized: "Remove “\($0.name)” from favorites?") } ?? "",
            isPresented: Binding(get: { removingFavorite != nil }, set: { if !$0 { removingFavorite = nil } }),
            presenting: removingFavorite
        ) { favorite in
            Button("Remove", role: .destructive) {
                favorites.items.removeAll { $0.id == favorite.id }
                feedback += 1
                AccessibilityNotification.Announcement(String(localized: "Favorite removed")).post()
            }
            Button("Cancel", role: .cancel) {}
        }
        // Here, not on the button: the list it is in closes with the keyboard when the alert opens.
        .alert("Clear recent locations?", isPresented: $confirmClearRecents) {
            Button("Clear List", role: .destructive) {
                recents.clear()
                feedback += 1
                AccessibilityNotification.Announcement(String(localized: "Recent locations cleared")).post()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, scope: mapScope) {
                // MapKit draws this one itself, so it is left out while the screen turns.
                if showsUserLocation, session.active == nil, scenePhase == .active, !markersHidden {
                    UserAnnotation()
                }
                if mapReady {
                    Annotation(
                        session.targetName ?? String(localized: "Dropped pin"),
                        coordinate: session.target, anchor: MapPin.anchor
                    ) {
                        MapPin(showsActiveDot: activeIsAtPin)
                            .opacity(markersHidden ? 0 : 1)
                            .accessibilityLabel(session.targetName ?? String(localized: "Dropped pin"))
                            .accessibilityValue(CoordinateParser.spoken(session.target))
                    }
                    // The panel already shows the name.
                    .annotationTitles(.hidden)
                }
                if mapReady, let current = route.route {
                    // A long straight line follows the earth's curve; a road is drawn as it is.
                    MapPolyline(coordinates: current.line,
                                contourStyle: current.mode == .straight ? .geodesic : .straight)
                        .stroke(Color.blue.opacity(0.6), lineWidth: 4)
                }
                // Anchored at the status line's position, which changes every 3 seconds: each new anchor
                // is a moment MapKit moves the annotation, a chance for a one-frame jump.
                if mapReady, route.isMoving, let anchor = route.statusPosition ?? route.shownPosition {
                    Annotation(String(localized: "Active"), coordinate: anchor) {
                        MovingDot(route: route, proxy: proxy, anchor: anchor)
                            .opacity(markersHidden ? 0 : 1)
                            .accessibilityLabel("Active location")
                    }
                    .annotationTitles(.hidden)
                } else if mapReady, let active = route.shownPosition ?? session.active, !activeIsAtPin {
                    Annotation(String(localized: "Active"), coordinate: active) {
                        ActiveDot()
                            .opacity(markersHidden ? 0 : 1)
                            .accessibilityLabel("Active location")
                    }
                    // The panel already shows the state.
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(resolvedMapStyle)
            .mapControls {}
            // Measured from the panel, which stays put; safe area insets would include the keyboard.
            // In sidebar layout the panel is beside the map, not on it.
            .safeAreaPadding(.bottom, usesSidebar ? 0 : phoneLandscape ? Metrics.legalInset : max(0, mapBottom - panelTop - 2))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { mapFrame = $0 }
            // Symmetric to keep the camera centered; moves the legal label past the panel corner.
            // Beside the column, the camera centers in the part of the map that is not covered.
            // From fixed values, not from the measured column: MapKit animates its insets, and a
            // measured value fed back into them ended in a layout loop that froze the screen.
            .safeAreaPadding(.leading, usesSidebar ? leadingInset + Metrics.sidebarWidth : phoneLandscape ? 16 + Metrics.legalInset : 16)
            // Sideways the panel sits at the right; the camera centers left of it. Fixed values, as above.
            .safeAreaPadding(.trailing, phoneLandscape ? Metrics.landscapePanelWidth + Metrics.margin : 16)
            // The user moved the map, so a late location fix must not pull it back.
            .onMapCameraChange(frequency: .continuous) { _ in
                if Date() >= flyingUntil { locateTask?.cancel() }
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                cameraDistance = context.camera.distance
                cameraHeading = context.camera.heading
                search.bias(to: context.region)
                // The camera centers in the area the panel leaves free; the region covers the whole view.
                mapCenter = context.camera.centerCoordinate
                visibleRegion = context.region
                mapReady = true
            }
            // In case the camera reports no change after the first layout.
            .task {
                try? await Task.sleep(nanoseconds: 500_000_000)
                mapReady = true
            }
            // Simultaneous, so MapKit's double tap to zoom still works.
            .simultaneousGesture(TapGesture().onEnded { searchFocused = false })
            // Moving the map by hand ends following the route, as in Maps.
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                if route.follow { route.follow = false }
            })
            .onReceive(route.$shownPosition) { position in
                guard route.follow, let position else { return }
                followCamera(to: position)
            }
            .onChange(of: route.follow) { _, follow in
                if follow, let position = route.shownPosition ?? session.active { followCamera(to: position) }
            }
            .onLongPress { dropPin(at: $0, proxy: proxy) }
            .sensoryFeedback(trigger: droppedPins) { _, _ in haptics ? .impact : nil }
            // Long press has no VoiceOver equivalent.
            .accessibilityAction(named: "Drop Pin at Map Center") { dropPinAtCenter() }
        }
    }

    // MapKit picks the order of separate annotations, so at the same spot they are drawn as one.
    private var activeIsAtPin: Bool {
        guard let active = route.shownPosition ?? session.active else { return false }
        return abs(active.latitude - session.target.latitude) < 1e-7
            && abs(active.longitude - session.target.longitude) < 1e-7
    }

    private func dropPinAtCenter() {
        guard let center = mapCenter else { return }
        cancelSearch()
        locateTask?.cancel()
        session.target = center
        session.targetName = nil
        droppedPins += 1
        AccessibilityNotification.Announcement(
            String(localized: "Pin dropped at map center: \(CoordinateParser.spoken(center))")).post()
    }

    private func dropPin(at point: CGPoint, proxy: MapProxy) {
        guard !legalZone.contains(point) else { return }
        // Beside the globe a point still maps to its edge; accept only points that project back.
        guard let coordinate = proxy.convert(point, from: .global),
              let back = proxy.convert(coordinate, to: .global),
              hypot(back.x - point.x, back.y - point.y) < 24 else { return }
        searchFocused = false
        cancelSearch()
        locateTask?.cancel()
        session.target = coordinate
        session.targetName = nil
        droppedPins += 1
    }

    // Area around MapKit's legal link where taps must not move the pin.
    private var legalZone: CGRect {
        if phoneLandscape {
            // MapKit puts the link at the bottom left, below the map buttons.
            let height = Metrics.legalHeight + Metrics.legalInset + 12
            return CGRect(x: 0, y: mapBottom - height, width: Metrics.legalZone.width + 80, height: height)
        }
        if usesSidebar {
            // At the bottom of the map, next to the column; the home indicator area is included.
            let height = Metrics.legalZone.height * 2
            return CGRect(x: columnTrailing, y: mapBottom - height, width: Metrics.legalZone.width, height: height)
        }
        return CGRect(x: 0, y: panelTop - Metrics.legalZone.height,
                      width: Metrics.legalZone.width, height: Metrics.legalZone.height)
    }

    private var resolvedMapStyle: MapStyle {
        switch MapStyleOption(rawValue: mapStyle) ?? .standard {
        case .standard: return .standard(elevation: .realistic, pointsOfInterest: Demo.isOn ? .excludingAll : .all)
        case .hybrid: return .hybrid(elevation: .realistic)
        case .imagery: return .imagery(elevation: .realistic)
        }
    }

    // MARK: - Search bar

    /// A tap that reaches the bar while a sheet is still up, e.g. beside a half-height sheet,
    /// would queue a second sheet; SwiftUI then showed the first one again after the second closed.
    private var sheetShown: Bool {
        showSettings || showFavorites || showImport || showWelcome || showWhatsNew || showSurveyInvite || showSurvey || showRoute
            || webPage != nil
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            iconButton("globe", label: "Website") {
                guard !sheetShown else { return }
                webPage = WebPage(url: AppLinks.website)
            }
            searchField
                // Sideways the bar spans the screen; the field stays a readable width at the left.
                .frame(maxWidth: phoneLandscape ? Metrics.landscapeSearchWidth : .infinity)
                // Otherwise the spacer takes half the room and the field ends short of the dropdown.
                .layoutPriority(1)
            if phoneLandscape { Spacer(minLength: 8) }
            iconButton("star", label: "Favorites") { if !sheetShown { showFavorites = true } }
            iconButton("gearshape", label: "Settings") { if !sheetShown { showSettings = true } }
        }
        .padding(.horizontal, Metrics.margin)
        // When the status bar sits at the side (iPhone Duo cover screen), iOS leaves almost no
        // inset at the top; the bar keeps a minimum distance from the edge anyway.
        .padding(.top, barTop)
        .overlay(alignment: .topTrailing) {
            // On the iPhone Duo it sits above the pin button instead.
            if !compassWithButtons {
                MapCompass(scope: mapScope)
                    .frame(width: Metrics.control)
                    .padding(.trailing, Metrics.margin)
                    .offset(y: barBottom + Metrics.compassGap)
            }
        }
        .overlay(alignment: .topLeading) {
            MapScaleView(scope: mapScope)
                .padding(.leading, 16)
                .offset(y: barBottom + Metrics.compassGap + 6)
        }
        .zIndex(1)
        .accessibilitySortPriority(2)
    }

    @ViewBuilder
    private var dropdown: some View {
        if let searchError {
            Label {
                Text(searchError).foregroundStyle(.primary)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilitySortPriority(1)
            // Long enough to read, and gone with a tap.
            .onTapGesture { self.searchError = nil }
            .task(id: searchError) {
                AccessibilityNotification.Announcement(searchError).post()
                // VoiceOver users need longer: the message is read out, then found again by swiping.
                let base = max(8, UInt64(searchError.count / 10))
                let seconds: UInt64 = UIAccessibility.isVoiceOverRunning ? max(12, base) : base
                // Cancelled by a newer error, which must stay for its own time.
                guard (try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)) != nil else { return }
                self.searchError = nil
            }
        } else if searchFocused || Demo.screen == .search || Demo.screen == .recents, hasSuggestions {
            // Declared after the panel, but VoiceOver should reach it right after the search field.
            suggestions
                .accessibilitySortPriority(1)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            // Own placeholder so it is never cut off on narrow screens.
            TextField("Search place or coordinates", text: $search.query, prompt: Text(verbatim: ""))
                .overlay(alignment: .leading) {
                    if search.query.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            Text("Search place or coordinates")
                            Text("Place or coordinates")
                                .minimumScaleFactor(0.75)
                            // Large text in the narrow sidebar column.
                            Text("Search")
                                .minimumScaleFactor(0.75)
                        }
                        .lineLimit(1)
                        // Stronger than the system's placeholder color, which is hard to read on the map.
                        .foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(submitSearch)
                .onChange(of: search.query) { _, _ in
                    searchError = nil
                    // A result for what was there before must not land on what is typed now.
                    cancelSearch()
                    resolving = nil
                }
                .onChange(of: searchFocused) { _, focused in if !focused { searchError = nil } }
            if searching || (resolving != nil && !search.query.isEmpty && search.completions.isEmpty) {
                ProgressView().controlSize(.small)
            }
            if !search.query.isEmpty {
                Button {
                    search.reset()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(uiColor: .systemGray))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.trailing, -12)
                .accessibilityLabel("Clear search")
                .accessibilityShowsLargeContentViewer()
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: Metrics.control)
        .glassCapsule(interactive: true)
    }

    private var hasSuggestions: Bool {
        // An empty field offers pasting and the last locations.
        guard !search.query.trimmingCharacters(in: .whitespaces).isEmpty else { return Demo.screen != .search }
        return search.coordinate != nil || !search.completions.isEmpty || search.hasNoMatches
            || Demo.suggestions != nil
    }

    private var showsRecents: Bool { recentsEnabled && !recents.items.isEmpty }

    // Secondary content uses opaque colors: translucent ones were sometimes not drawn on the material.
    private var suggestions: some View {
        ScrollView {
            suggestionRows
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { suggestionsHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // The list closes with the keyboard; scrolling through it must not close both.
        .scrollDismissesKeyboard(.never)
        .frame(height: min(suggestionsHeight, dropdownMaxHeight))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }

    private var suggestionRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            if search.query.trimmingCharacters(in: .whitespaces).isEmpty {
                emptyQueryRows
            }
            if search.hasNoMatches {
                Text("No suggestions. Tap Search to look it up.")
                    .font(.subheadline)
                    .foregroundStyle(Color.dropdownSecondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
            }
            if let coordinate = search.coordinate {
                suggestionRow(
                    icon: "scope",
                    title: CoordinateParser.format(coordinate),
                    subtitle: String(localized: "Coordinates"),
                    spokenTitle: CoordinateParser.spoken(coordinate)
                ) {
                    select(coordinate, name: CoordinateParser.linkName(in: search.query), apply: autoApply)
                }
            }
            if let demo = Demo.suggestions {
                ForEach(Array(demo.enumerated()), id: \.offset) { index, place in
                    if index > 0 { Divider().overlay(Color(uiColor: .opaqueSeparator)).padding(.leading, 44) }
                    suggestionRow(icon: "mappin", title: place.title, subtitle: place.subtitle) {
                        select(place.coordinate, name: place.title, apply: autoApply)
                    }
                }
            } else {
                ForEach(Array(search.completions.enumerated()), id: \.element.id) { index, completion in
                    if index > 0 || search.coordinate != nil {
                        Divider().overlay(Color(uiColor: .opaqueSeparator)).padding(.leading, 44)
                    }
                    suggestionRow(icon: "mappin", title: completion.title, subtitle: completion.subtitle,
                                  loading: resolving == completion.id) {
                        cancelSearch()
                        resolving = completion.id
                        searchTask = Task {
                            await pick(completion)
                            if resolving == completion.id { resolving = nil }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    // Paste goes through the system button, which reads the clipboard without a permission prompt.
    @ViewBuilder
    private var emptyQueryRows: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.on.clipboard")
                .frame(width: 20)
                .foregroundStyle(Color.dropdownSecondary)
                .accessibilityHidden(true)
            Text("Coordinates or a Maps link")
                .font(.subheadline)
                .foregroundStyle(Color.dropdownSecondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if resolving != nil {
                ProgressView().controlSize(.small)
            } else if Demo.isOn {
                // The Simulator's pasteboard is not reliable for screenshots; this looks like the
                // enabled system button.
                Button(String(localized: "Paste", comment: "Demo stand-in for the system paste button")) {}
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            } else {
                // Links copied from Maps or Safari are often only a URL on the pasteboard, not text.
                PasteButton(supportedContentTypes: [.plainText, .text, .url]) { providers in
                    Task { @MainActor in
                        if let text = await Self.pastedText(providers) { paste(text) }
                    }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        if showsRecents {
            Divider().overlay(Color(uiColor: .opaqueSeparator)).padding(.leading, 44)
            HStack {
                Text("Recent")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.dropdownSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                // The frame is part of the label, so the whole 44 pt can be tapped.
                Button {
                    confirmClearRecents = true
                } label: {
                    Text(String(localized: "Clear List", defaultValue: "Clear", comment: "Removes all recent locations"))
                        .font(.footnote.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear recent locations")
                // Voice Control: the visible word first, so "Tap Clear" works in every language.
                .accessibilityInputLabels([
                    Text(String(localized: "Clear List", defaultValue: "Clear", comment: "Removes all recent locations")),
                    Text("Clear recent locations"),
                ])
                // Lines up with the label inside the paste button above, not with its edge.
                .padding(.trailing, 12)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 2)
            ForEach(recents.items) { item in
                suggestionRow(
                    icon: "clock",
                    title: item.name ?? CoordinateParser.format(item.coordinate),
                    subtitle: item.name == nil ? "" : CoordinateParser.format(item.coordinate),
                    spokenTitle: item.name ?? CoordinateParser.spoken(item.coordinate),
                    spokenSubtitle: item.name == nil ? nil : CoordinateParser.spoken(item.coordinate)
                ) {
                    select(item.coordinate, name: item.name, apply: autoApply)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        recents.remove(item)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
                // A context menu is hard to reach with VoiceOver.
                .accessibilityAction(named: "Remove") {
                    recents.remove(item)
                    AccessibilityNotification.Announcement(String(localized: "Recent location removed")).post()
                }
            }
        }
    }

    private func paste(_ text: String) {
        if let coordinate = CoordinateParser.parse(text) {
            select(coordinate, name: CoordinateParser.linkName(in: text), apply: autoApply)
        } else if MapLink.url(in: text).map(MapLink.isPlaceLink) == true {
            cancelSearch()
            resolving = text
            searchTask = Task { await openLink(text) }
        } else {
            // Not a coordinate or Maps link: search for it like typed text.
            search.query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Text first, since it can hold the place name next to the link; a bare URL otherwise.
    private static func pastedText(_ providers: [NSItemProvider]) async -> String? {
        for provider in providers {
            // A file URL is where iOS put a copy of the data, not what was copied.
            if let text = await load(String.self, from: provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty, !text.lowercased().hasPrefix("file:") {
                return text
            }
        }
        for provider in providers {
            if let url = await load(URL.self, from: provider), !url.isFileURL { return url.absoluteString }
        }
        return nil
    }

    private static func load<T: _ObjectiveCBridgeable & Sendable>(
        _ type: T.Type, from provider: NSItemProvider
    ) async -> T? where T._ObjectiveCType: NSItemProviderReading {
        guard provider.canLoadObject(ofClass: type) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { value, _ in continuation.resume(returning: value) }
        }
    }

    private func openLink(_ text: String) async {
        defer { if resolving == text { resolving = nil } }
        do {
            guard let place = try await search.place(fromLink: text) else { return }
            guard !Task.isCancelled else { return }
            select(place.coordinate, name: place.name, apply: autoApply)
        } catch {
            guard !Task.isCancelled else { return }
            searchError = error.localizedDescription
        }
    }

    private func suggestionRow(
        icon: String, title: String, subtitle: String, spokenTitle: String? = nil, spokenSubtitle: String? = nil,
        loading: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 20)
                    .foregroundStyle(Color.dropdownSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .accessibilityLabel(spokenTitle ?? title)
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .accessibilityLabel(spokenSubtitle ?? subtitle)
                            .font(.caption)
                            .foregroundStyle(Color.dropdownSecondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                    }
                }
                Spacer(minLength: 0)
                if loading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    private func iconButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: Metrics.control, height: Metrics.control)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle()
        .accessibilityLabel(Text(label))
        .accessibilityShowsLargeContentViewer()
    }

    // MARK: - Panel

    private var pinButton: some View {
        Button {
            locateTask?.cancel()
            // On a route the pin is the destination; the map stays there instead of following.
            route.follow = false
            fly(to: session.target)
        } label: {
            PinGlyph(height: 22)
                .frame(width: Metrics.control, height: Metrics.control)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle()
        .accessibilityLabel("Show pin")
        // The glyph is a shape the viewer cannot show by itself.
        .accessibilityShowsLargeContentViewer {
            Label("Show pin", systemImage: "mappin")
        }
        // The map itself is hard to reach with VoiceOver, so the action is offered here too.
        .accessibilityAction(named: "Drop Pin at Map Center") { dropPinAtCenter() }
    }

    private var locateButton: some View {
        Button {
            locateTask?.cancel()
            // On a route: the moving point, which the map then follows; a second tap stops that.
            if route.isActive {
                route.follow.toggle()
                return
            }
            // After a Clear that did not finish, the device may still be at the simulated place.
            if let active = session.active ?? session.unclearedPlace?.coordinate {
                fly(to: active)
            } else {
                showsUserLocation = true
                locateTask = Task { await flyToRealLocation() }
            }
        } label: {
            Image(systemName: route.follow ? "location.north.line.fill" : session.active != nil ? "location.fill" : "location")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(session.active != nil ? Color.blue : Color.primary)
                .frame(width: Metrics.control, height: Metrics.control)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle()
        // While clearing, the device still reports the simulated place as its own position.
        .disabled(session.isClearing)
        .accessibilityLabel(locateLabel)
        .accessibilityShowsLargeContentViewer()
    }

    private var locateLabel: String {
        if route.isActive {
            return route.follow ? String(localized: "Stop Following") : String(localized: "Follow Route")
        }
        return session.active != nil ? String(localized: "Show active location") : String(localized: "Show my location")
    }

    /// Keeps the moving point in the middle, turned in the direction of travel.
    private func followCamera(to point: CLLocationCoordinate2D) {
        let target = MapCameraPosition.camera(
            MapCamera(centerCoordinate: point, distance: cameraDistance, heading: route.heading ?? 0, pitch: 0))
        if reduceMotion {
            camera = target
        } else {
            // The map gets a point about once a second; gliding that long, the camera does not jump.
            withAnimation(.linear(duration: 1)) { camera = target }
        }
    }

    /// Following turned the map in the direction of travel; once the route is over, north is up
    /// again, at the same place and zoom.
    private func turnNorthAfterRoute() {
        // A flight started meanwhile, e.g. to an arrival out of view, turns north by itself.
        guard !route.isActive, Date() >= flyingUntil else { return }
        // Set by following; after the user moved the map only the last camera change knows it.
        let current = camera.camera
        guard abs((current?.heading ?? cameraHeading).remainder(dividingBy: 360)) >= 1,
              let center = current?.centerCoordinate ?? mapCenter else { return }
        let target = MapCameraPosition.camera(
            MapCamera(centerCoordinate: center, distance: current?.distance ?? cameraDistance, heading: 0, pitch: 0))
        if reduceMotion {
            camera = target
        } else {
            withAnimation(.smooth(duration: 0.6)) { camera = target }
        }
    }

    /// After the route sheet closed with Start. As after the file picker in the welcome sheet,
    /// VoiceOver first settles on the screen below.
    private func focusRouteTitle() {
        routeTitleFocused = false
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if route.isActive { routeTitleFocused = true }
        }
    }

    // Only read for its authorization status; one instance instead of a new one per state change.
    private static let locationManager = CLLocationManager()

    /// Only the part of the map between the top bar and the panel counts as visible.
    private func isVisible(_ c: CLLocationCoordinate2D) -> Bool {
        guard let r = visibleRegion, r.span.latitudeDelta > 0, mapBottom > 0 else { return false }
        // Wrapped to -180...180, so a point just across the antimeridian is not half a world away.
        var dLon = (c.longitude - r.center.longitude).truncatingRemainder(dividingBy: 360)
        if dLon > 180 { dLon -= 360 } else if dLon < -180 { dLon += 360 }
        guard abs(dLon) <= r.span.longitudeDelta / 2 else { return false }
        // Close enough on the spans a camera move can leave; the map is shown from the top of the screen.
        let y = (r.center.latitude + r.span.latitudeDelta / 2 - c.latitude) / r.span.latitudeDelta * mapBottom
        let x = mapFrame.minX + (dLon / r.span.longitudeDelta + 0.5) * mapFrame.width
        if phoneLandscape {
            return x > mapFrame.minX && x < panelLeading && y > topBarBottom && y < mapBottom
        }
        if usesSidebar {
            return x > columnTrailing && x < mapFrame.maxX - trailingInset && y > 0 && y < mapBottom
        }
        return y > topBarBottom && y < min(panelTop, mapBottom)
    }

    private func fly(to coordinate: CLLocationCoordinate2D, duration: Double = 1.0) {
        let target = MapCameraPosition.camera(MapCamera(centerCoordinate: coordinate, distance: zoom))
        flyingUntil = Date().addingTimeInterval(reduceMotion ? 0.3 : duration + 0.3)
        if reduceMotion {
            camera = target
        } else {
            withAnimation(.smooth(duration: duration)) { camera = target }
        }
    }

    // Never asks for permission; that happens when the user taps the locate button.
    private func showRealPositionIfAllowed() {
        // After a failed Clear the simulation may still be in force.
        // While clearing, the device still reports the simulated place as its own.
        guard !Demo.isOn, session.active == nil, !session.isClearing, !session.mayStillBeSimulated,
              session.state.error?.code != AppError.clearFailedCode else {
            showsUserLocation = false
            return
        }
        switch Self.locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: showsUserLocation = true
        default: break
        }
    }

    private func flyToRealLocation() async {
        session.requestLocationPermission()
        // The wait for a fix below should not run while the permission prompt is open.
        let manager = Self.locationManager
        let wasAsked = manager.authorizationStatus == .notDetermined
        while manager.authorizationStatus == .notDetermined {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return }
        }
        guard manager.authorizationStatus != .denied, manager.authorizationStatus != .restricted else {
            // Only an earlier denial needs an explanation, not the answer just given.
            if !wasAsked { locationOff = true }
            return
        }
        let requested = Date().addingTimeInterval(-1)
        let fix = Task { () -> CLLocationCoordinate2D? in
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    // The first update can be the last known fix, which may still be the simulated one.
                    if let location = update.location, location.timestamp >= requested { return location.coordinate }
                }
            } catch {}
            return nil
        }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            fix.cancel()
        }
        // Cancelling this task does not cancel the unstructured one, which would keep updates running.
        let coordinate = await withTaskCancellationHandler {
            await fix.value
        } onCancel: {
            fix.cancel()
        }
        timeout.cancel()
        guard !Task.isCancelled else { return }
        if let coordinate {
            // A fix is a GPS position; on an offset map in mainland China the dot is drawn shifted.
            fly(to: MapOffset.map(fromGPS: coordinate))
        } else if reduceMotion {
            camera = .userLocation(fallback: camera)
        } else {
            withAnimation { camera = .userLocation(fallback: camera) }
        }
    }

    private var bottomPanel: some View {
        // At the largest text sizes on small iPhones the panel can grow past the top bar;
        // then it scrolls instead. Its height follows the content, so a short panel stays short.
        Group {
            // Sideways the column is short, so the panel may scroll at any text size there.
            if dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact {
                // Sized in the layout pass, not from a measurement: an unmeasured scroll view
                // would take the whole height for a frame.
                CappedHeight(maxHeight: panelMaxHeight) {
                    ScrollView {
                        // Inside the scroll view, so scrolled text reaches the rounded edge instead of being cut.
                        panelContent
                            .padding(18)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                panelContent
                    .padding(18)
            }
        }
        .glassPanel(cornerRadius: Metrics.panelRadius)
        .padding(.horizontal, Metrics.margin)
        // Without a home indicator (iPhone SE) the panel keeps the side margin below too.
        .padding(.bottom, max(4, Metrics.margin - bottomInset))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            panelTop = $0.minY
            panelLeading = $0.minX
        }
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.targetName ?? String(localized: "Dropped pin"))
                        .font(.headline)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    Text(CoordinateParser.format(session.target))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(CoordinateParser.spoken(session.target))
                        // Own menu instead of text selection, which would copy through Universal Clipboard.
                        .contextMenu {
                            Button {
                                copyCoordinates()
                            } label: {
                                Label("Copy Coordinates", systemImage: "doc.on.doc")
                            }
                        }
                        .accessibilityAction(named: "Copy Coordinates") { copyCoordinates() }
                }
                Spacer(minLength: 0)
                favoriteButton
            }

            if let error = session.state.error {
                // A question cancelled earlier can still be answered here while it is open. Once it
                // is answered or a Clear ends it, the details (with Copy Details) are shown instead.
                let asks = AppError.questionCodes.contains(error.code) && session.questionPlace != nil
                    && !session.isClearing
                Button {
                    if asks { question = error } else { shownError = error }
                } label: {
                    status
                }
                .buttonStyle(.plain)
                .accessibilityHint(asks ? Text("Shows the question again.") : Text("Shows error details"))
            } else {
                status
                    .accessibilityElement(children: .combine)
            }

            if session.isPreview {
                let row = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
                row {
                    Label("Preview: the location of this iPhone does not change.", systemImage: "eye")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Button {
                        session.endPreview()
                        if !session.hasPairing { showWelcome = true }
                    } label: {
                        Text("End Preview")
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }

            if session.backgroundDenied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label {
                        Text("Without location access, the simulation stops in the background. Tap to allow.")
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }

            if timeZone.showsNotice, let zone = timeZone.changedTo {
                Button {
                    showTimeZoneHelp = true
                } label: {
                    Label {
                        Text("The time zone changed to \(TimeZoneWatch.name(of: zone)) with the simulated place. Tap for details.")
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange)
                    }
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .onAppear { timeZone.askForNotifications() }
            }

            if route.isActive {
                RouteBar(titleFocus: $routeTitleFocused)
            } else if canMoveHere {
                Button {
                    showRoute = true
                } label: {
                    Label("Move Here", systemImage: "point.bottomleft.forward.to.point.topright.scurvepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .secondaryButton()
                .accessibilityHint(Text("Moves the simulated location to the pin in small steps."))
            }

            // Side by side; long translations (de, fr) get a smaller font, then no icons. Stacked
            // only when even that does not fit, and at large text sizes. ViewThatFits ignores
            // minimumScaleFactor, so each smaller form is a variant of its own.
            if dynamicTypeSize.isAccessibilitySize {
                actionButtons(stacked: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    actionButtons(stacked: false)
                    actionButtons(stacked: false, compact: true)
                    actionButtons(stacked: false, compact: true, icons: false)
                    actionButtons(stacked: true)
                }
            }
        }
    }

    @ViewBuilder
    private func actionButtons(stacked: Bool, compact: Bool = false, icons: Bool = true) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Button {
                setLocation()
            } label: {
                HStack(spacing: 8) {
                    // A Set made while reconnecting waits for it; without this it looked ignored.
                    if session.state == .connecting || session.setInProgress {
                        ProgressView().controlSize(.small)
                    } else if icons {
                        Image(systemName: "location.fill")
                    }
                    Text(session.state == .connecting ? String(localized: "Connecting") : String(localized: "Set Location"))
                }
                .font(compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .primaryButton()
            .disabled(session.state == .connecting)

            Button {
                feedback += 1
                Task { await session.clear() }
            } label: {
                // While connecting this stops the attempt.
                let title = session.state == .connecting ? String(localized: "Cancel") : String(localized: "Clear")
                Group {
                    if icons {
                        Label(title, systemImage: "arrow.uturn.backward")
                    } else {
                        Text(title)
                    }
                }
                .font(compact ? .subheadline : nil)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: stacked ? .infinity : nil)
                .padding(.vertical, 6)
            }
            .secondaryButton()
            .disabled(!session.canClear)
        }
    }

    private var status: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(session.statusColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(statusLine(time: false))
                .accessibilityLabel(statusLine(spoken: true))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            // Its own text at the end, so it keeps its place while the coordinates change.
            if let time = statusTime {
                Spacer(minLength: 8)
                Text(time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            if session.state.isFailure {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        // The moving point glides in an animation; the text must not fade along with it.
        .transaction { $0.animation = nil }
    }

    // Not while a route moves: the session does not publish the time of each point, so it would stand still.
    private var statusTime: String? {
        guard let sent = session.lastSent, session.state == .active, !session.isClearing, !route.isMoving
        else { return nil }
        return sent.formatted(date: .omitted, time: .standard)
    }

    private var favoriteButton: some View {
        let saved = favorites.favorite(at: session.target)
        return Button {
            if let saved {
                removingFavorite = saved
            } else {
                favoriteName = session.targetName ?? ""
                namingAt = session.target
                naming = true
            }
        } label: {
            Image(systemName: saved == nil ? "star" : "star.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(saved == nil ? Color.primary : Color.yellow)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle()
        .accessibilityLabel(saved == nil ? String(localized: "Save favorite") : String(localized: "Remove favorite"))
        .accessibilityShowsLargeContentViewer()
    }

    /// After a few seconds, so the App Switcher's snapshot, taken right away, still shows the map.
    /// Back in front, the map comes back with the same camera.
    private func suspendMapInBackground(_ phase: ScenePhase) {
        suspendTask?.cancel()
        suspendTask = nil
        if phase == .background {
            suspendTask = Task {
                try? await Task.sleep(for: .seconds(5))
                // Any other phase meanwhile cancelled this task.
                guard !Task.isCancelled else { return }
                mapReady = false
                mapSuspended = true
            }
        } else if phase == .active, mapSuspended {
            mapSuspended = false
        }
    }

    /// A route goes from the simulated place to the pin, so both must be set and apart.
    private var canMoveHere: Bool {
        guard session.canStartRoute, let active = session.active else { return false }
        return active.distance(to: session.target) >= 5
    }

    private func copyCoordinates() {
        Clipboard.copy(CoordinateParser.format(session.target))
        feedback += 1
        AccessibilityNotification.Announcement(String(localized: "Coordinates copied")).post()
    }

    private func announce(_ old: SimulationSession.State, _ new: SimulationSession.State) {
        guard old != new else { return }
        let text: String
        switch new {
        case .idle where old == .active || old.isReconnecting: text = String(localized: "Location cleared")
        // A second Clear after one that did not finish. Not after a removed pairing file, which
        // also ends a failure without clearing anything.
        case .idle where old.error?.code == AppError.clearFailedCode && session.unclearedPlace == nil:
            text = String(localized: "Location cleared")
        case .idle where old == .connecting: text = String(localized: "Connection cancelled")
        case .active where old.isReconnecting: text = String(localized: "Reconnected")
        case .reconnecting(let error) where !old.isReconnecting:
            text = String(localized: "Reconnecting: \(error.title)", comment: "VoiceOver announcement, then the error title")
        case .failed(let error): text = error.title
        default: return
        }
        AccessibilityNotification.Announcement(text).post()
    }

    /// `spoken` reads the coordinate in words for VoiceOver.
    private func statusLine(spoken: Bool = false, time: Bool = true) -> String {
        if session.isClearing { return session.statusTitle }
        var parts: [String] = []
        switch session.state {
        case .idle: parts.append(session.statusTitle)
        case .connecting:
            if let step = session.connectStep {
                // Without the ellipsis of the status title, which would stand right before the dot.
                parts.append(String(localized: "Connecting (status)", defaultValue: "Connecting",
                                    comment: "Status line while connecting, followed by the current step"))
                parts.append(step)
            } else {
                parts.append(session.statusTitle)
            }
        case .active:
            parts.append(session.statusTitle)
            // The pin shows the active location unless it was moved since. On a route: where the
            // location is now, the pin being the destination, at most every few seconds.
            if let active = route.statusPosition ?? session.active,
               CoordinateParser.format(active) != CoordinateParser.format(session.target) {
                parts.append(spoken ? CoordinateParser.spoken(active) : CoordinateParser.format(active))
            }
        case .reconnecting(let error):
            // Without the ellipsis the other "Reconnecting" has, since a separator follows.
            let title = String(localized: "Reconnecting (status)", defaultValue: "Reconnecting",
                               comment: "Status line on the map, followed by the error code")
            parts.append("\(title)  ·  \(error.code)")
        case .failed(let error): parts.append("\(error.title)  ·  \(error.code)")
        }
        if time, let sent = session.lastSent, session.state == .active, !route.isMoving {
            parts.append(sent.formatted(date: .omitted, time: .standard))
        }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: - Actions

    private func submitSearch() {
        if let coordinate = search.coordinate {
            select(coordinate, name: CoordinateParser.linkName(in: search.query), apply: autoApply)
            return
        }
        if MapLink.url(in: search.query).map(MapLink.isPlaceLink) == true {
            paste(search.query)
            return
        }
        guard !search.query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searchTask?.cancel()
        searches += 1
        let number = searches
        searching = true
        searchTask = Task {
            defer { if searches == number { searching = false } }
            do {
                let place = try await search.search()
                guard !Task.isCancelled else { return }
                select(place.coordinate, name: place.name, apply: autoApply)
            } catch {
                guard !Task.isCancelled else { return }
                searchError = error.localizedDescription
            }
        }
    }

    private func pick(_ completion: MKLocalSearchCompletion) async {
        do {
            let place = try await search.resolve(completion)
            guard !Task.isCancelled else { return }
            select(place.coordinate, name: place.name, apply: autoApply)
        } catch {
            guard !Task.isCancelled else { return }
            searchError = error.localizedDescription
        }
    }

    /// Stops a search or link lookup in progress, and the progress shown for a keyboard search.
    private func cancelSearch() {
        searchTask?.cancel()
        searches += 1
        searching = false
    }

    private func select(_ coordinate: CLLocationCoordinate2D, name: String?, apply: Bool = false) {
        cancelSearch()
        locateTask?.cancel()
        // The map goes to the chosen place; following the route would pull it back within a second.
        route.follow = false
        session.target = coordinate
        session.targetName = name ?? session.knownName(for: coordinate)
        searchFocused = false
        search.reset()
        fly(to: coordinate, duration: 1.2)
        // Focus leaves the closed list or sheet; say where the pin went.
        let pinName = session.targetName ?? CoordinateParser.spoken(coordinate)
        AccessibilityNotification.Announcement(String(localized: "Pin: \(pinName)")).post()
        if apply { setLocation() }
    }

    private func same(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D?) -> Bool {
        guard let b else { return false }
        return abs(a.latitude - b.latitude) < 1e-7 && abs(a.longitude - b.longitude) < 1e-7
    }

    private func handle(_ kind: ExternalRequests.Kind) {
        // Closing the survey while it sends would hide whether the answers arrived. The request
        // runs when the survey or Settings is closed.
        if Survey.isSending {
            deferredRequest = kind
            return
        }
        // Settings and Favorites would hide the map and the search field. The request waits until
        // the sheet has closed: a setup sheet opened while another one closes would not appear.
        // A request that arrives while the sheet is still closing replaces the waiting one.
        if showSettings || showFavorites || webPage != nil || showWhatsNew || showSurveyInvite || showSurvey || showRoute || showImport
            || deferredRequest != nil {
            deferredRequest = kind
            showSettings = false
            showFavorites = false
            showWhatsNew = false
            showSurveyInvite = false
            showSurvey = false
            showRoute = false
            showImport = false
            webPage = nil
            return
        }
        switch kind {
        case .set(let latitude, let longitude, let name):
            select(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), name: name, apply: true)
        case .search:
            // On a cold launch the field is not there yet and an early focus request is dropped.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                searchFocused = true
            }
        case .gpx:
            // The setup steps stay open; the file waits until they are done.
            if showWelcome {
                deferredRequest = kind
                return
            }
            if gpx.opened != nil { showImport = true }
        }
    }

    /// Sets the first point of the track, as a tap on Set Location would, then plays it.
    private func play(_ track: TrackStart) {
        guard let start = track.path.start?.coordinate else { return }
        guard session.hasPairing else {
            showWelcome = true
            return
        }
        select(start, name: track.name, apply: false)
        setFromApp = start
        Task {
            if await session.needsVPNNotice() {
                noticeTrack = track
                vpnNotice = true
                return
            }
            await session.playTrack(track)
            if route.isActive { focusRouteTitle() }
        }
    }

    private func runDeferredRequest() {
        if let asked = deferredQuestion {
            deferredQuestion = nil
            if session.state.error?.code == asked.code { question = asked }
        }
        guard let kind = deferredRequest else { return }
        deferredRequest = nil
        handle(kind)
    }

    /// Adds the way the app itself offers, which the general texts (also used on the website and
    /// in Shortcuts) leave out.
    private func errorMessage(_ error: AppError) -> String {
        session.message(for: error)
    }

    /// Every Set goes through here; without a pairing file it opens the setup steps instead.
    private func setLocation() {
        searchFocused = false
        guard session.hasPairing else {
            showWelcome = true
            return
        }
        // The pin as it is now; a Shortcut may move it while the VPN check runs.
        let coordinate = session.target, name = session.targetName
        setFromApp = coordinate
        Task {
            if await session.needsVPNNotice() {
                noticeTrack = nil
                vpnNotice = true
                return
            }
            await session.apply(at: coordinate, name: name)
        }
    }

    /// Once after an update, never over another sheet or a question.
    private func showWhatsNewIfDue() {
        guard WhatsNew.isDue, question == nil, !showSettings, !showFavorites, webPage == nil else { return }
        showWhatsNew = true
    }

    /// The survey's invitation, about two seconds after the map came up or the last sheet or alert,
    /// e.g. What's New, closed (see Survey.isDue); never over another sheet, an alert, the search
    /// field or a route. A sheet or alert that opens meanwhile cancels it.
    private func inviteToSurveySoon() {
        surveyInvite?.cancel()
        // Whether it is due is asked after the wait: the session count of a return to the app may
        // only be raised after this runs.
        guard Survey.isOpen, !somethingShown else { return }
        Survey.inviteNote = "waiting"
        surveyInvite = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            // The reason stays on the debug screen when the invitation did not show.
            let blocker: String? = if !Survey.isDue { "not due" }
                else if !session.hasPairing { "no pairing file" }
                // The environment's scene phase is the one of when the task started.
                else if UIApplication.shared.applicationState != .active { "not active" }
                else if somethingShown { "sheet or alert open" }
                else if deferredQuestion != nil || deferredRequest != nil { "request waiting" }
                else if searchFocused { "search field" }
                else if route.isActive { "route" }
                else { nil }
            if let blocker {
                Survey.inviteNote = "skipped: " + blocker
                return
            }
            Survey.inviteNote = "shown"
            showSurveyInvite = true
        }
    }

    /// Any sheet or alert of the map screen.
    private var somethingShown: Bool {
        sheetShown || question != nil || shownError != nil || vpnNotice || naming || removingFavorite != nil
            || confirmClearRecents || locationOff || showTimeZoneHelp
    }

    /// Once, at launch: after the setup and What's New, so the question does not cover them.
    private func askForNotificationsIfFree() {
        guard session.hasPairing || session.isPreview, !showWelcome, !showWhatsNew, !showSurveyInvite, !showSurvey else { return }
        Notifier.askOnce()
    }

    private func showDemo() {
        switch Demo.screen {
        case .search:
            search.query = Demo.query
        case .favorites:
            showFavorites = true
        case .map, .recents, .live, .route, .routelive, nil:
            break
        }
    }

    private func saveFavorite() {
        let name = favoriteName.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = namingAt ?? session.target
        namingAt = nil
        guard favorites.favorite(at: c) == nil else { return }
        feedback += 1
        favorites.items.append(Favorite(
            name: name.isEmpty ? CoordinateParser.format(c) : name,
            latitude: c.latitude,
            longitude: c.longitude))
        guard !name.isEmpty else { return }
        // The pin carries the name from now on, also into the next Set, if it is still there.
        if same(c, session.target) { session.targetName = name }
        // Set Last Location and the next launch show it too, once a location was ever set.
        if LastCoordinate.isSaved, same(LastCoordinate.load(), c) { LastCoordinate.save(c, name: name) }
        // The Live Activity and the widget show the new name of the simulated place.
        session.renameActive(at: c, to: name)
    }
}

private enum Metrics {
    static let margin: CGFloat = 12
    static let control: CGFloat = 46
    static let barTop: CGFloat = 4
    static let compassGap: CGFloat = 7.5
    static let dropdownGap: CGFloat = 8
    static let dropdownMaxHeight: CGFloat = 320
    static let panelRadius: CGFloat = 30
    // Leaves the top bar free on a 667 pt iPhone SE at the largest text sizes.
    static let panelMaxHeight: CGFloat = 420
    static let legalZone = CGSize(width: 170, height: 44)
    // The unfolded iPhone Duo is about 951 pt wide sideways and 669 pt upright; only sideways
    // leaves room for a column next to a usable map.
    static let sidebarMinWidth: CGFloat = 800
    static let sidebarWidth: CGFloat = 380
    static let landscapePanelWidth: CGFloat = 380
    static let landscapeSearchWidth: CGFloat = 420
    // Room for MapKit's legal link below the map buttons when sideways.
    static let legalHeight: CGFloat = 34
    // Sideways MapKit's legal link sat partly at the screen edge; this moves it into view.
    static let legalInset: CGFloat = 10
    // On the side without the Dynamic Island, a little room to the edge instead of the full inset.
    static let freeSideGap: CGFloat = 12
    static let minTopGap: CGFloat = 16
    // Estimates for the iPhone Duo until measured on the device.
    // Apple gives no number for the cover screen; 3/4 of the bar's height above the clock
    // in the status column looked right in the Simulator.
    static let coverTopGap: CGFloat = 60 - control * 3 / 4
    // About 50 pt stayed free below the panel; this leaves a little above the home indicator.
    static let coverBottomTrim: CGFloat = 36
}

private let longPressDuration = 0.3

/// As tall as its content, at most `maxHeight`. A scroll view asked without a height reports its content's.
/// The moving point of a route. MapKit places the annotation at the position the map last got,
/// every few seconds, and does not animate it; inside it the dot moves on to where the route is
/// now, 20 times a second, smooth enough at any speed. Both points go through the same conversion, so an error the
/// conversion makes (MapKit's insets shifted it by the map's side padding) cancels out.
private struct MovingDot: View {
    @ObservedObject var route: RoutePlayer
    let proxy: MapProxy
    let anchor: CLLocationCoordinate2D
    // MapKit's conversion fails now and then while the camera moves; the dot keeps its last
    // shift then instead of flicking back to the anchor. A reference, so a frame can update it.
    @State private var last = LastShift()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { _ in
            ActiveDot()
                .offset(shift())
        }
    }

    private func shift() -> CGSize {
        guard let current = route.route, let point = current.path.point(at: route.traveled),
              let here = proxy.convert(point.coordinate, to: .global),
              let base = proxy.convert(anchor, to: .global) else { return last.value }
        last.value = CGSize(width: here.x - base.x, height: here.y - base.y)
        return last.value
    }
}

private final class LastShift {
    var value = CGSize.zero
}

private struct CappedHeight: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let limit = min(maxHeight, proposal.height ?? maxHeight)
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private extension View {
    /// Reports where the finger is as soon as the press is long enough, while it is still down.
    @ViewBuilder
    func onLongPress(_ action: @escaping (CGPoint) -> Void) -> some View {
        if #available(iOS 18, *) {
            gesture(LongPressRecognizer(action: action))
        } else {
            // SwiftUI only reports the position again once the finger moves or lifts.
            simultaneousGesture(
                LongPressGesture(minimumDuration: longPressDuration)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                    .onEnded { value in
                        guard case .second(true, let drag?) = value,
                              hypot(drag.translation.width, drag.translation.height) < 10 else { return }
                        action(drag.startLocation)
                    })
        }
    }
}

@available(iOS 18, *)
private struct LongPressRecognizer: UIGestureRecognizerRepresentable {
    let action: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = longPressDuration
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began { action(context.converter.location(in: .global)) }
    }

    /// Keeps panning and zooming the map working next to the long press.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}

private extension Color {
    /// Secondary text on the suggestions' material: system gray is too faint in light mode.
    static let dropdownSecondary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGray : UIColor(red: 0.424, green: 0.424, blue: 0.439, alpha: 1)
    })
}

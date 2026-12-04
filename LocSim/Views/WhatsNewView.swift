import SwiftUI

/// When the page of new features shows by itself.
enum WhatsNew {
    /// Raise when the page gets new features: everyone sees it once more.
    static let version = 2

    // Builds run from Xcode show it on every launch, to try it out.
    private static var shownThisLaunch = false

    static var isDue: Bool {
        guard !Demo.isOn, !shownThisLaunch else { return false }
        #if DEBUG
        return true
        #else
        return UserDefaults.standard.integer(forKey: SettingsKey.whatsNewSeen) < version
        #endif
    }

    static func markSeen() {
        shownThisLaunch = true
        // A build from Xcode shares its data with the TestFlight build on the same iPhone; what it
        // has seen must not count there.
        #if !DEBUG
        UserDefaults.standard.set(version, forKey: SettingsKey.whatsNewSeen)
        #endif
    }

    // Builds from Xcode count their sessions apart from the TestFlight build on the same iPhone.
    private static func key(_ name: String) -> String {
        #if DEBUG
        return name + ".debug"
        #else
        return name
        #endif
    }

    /// For the first sessions after an update What's New stands at the top of Settings, then under About.
    static let topSessions = 10
    // Switching to the app under test and back is part of one session.
    private static let sessionGap: TimeInterval = 30 * 60

    static var sessions: Int { UserDefaults.standard.integer(forKey: key(SettingsKey.whatsNewSessions)) }
    static var isOnTop: Bool { sessions <= topSessions }

    /// LocSim came to the front: a new version starts the count again, a return after a while counts.
    static func noteForeground() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: key(SettingsKey.whatsNewBuild)) != AppLinks.version {
            defaults.set(AppLinks.version, forKey: key(SettingsKey.whatsNewBuild))
            defaults.set(0, forKey: key(SettingsKey.whatsNewSessions))
            defaults.removeObject(forKey: key(SettingsKey.whatsNewLastSeen))
        }
        let lastSeen = defaults.object(forKey: key(SettingsKey.whatsNewLastSeen)) as? Date
        if lastSeen.map({ Date().timeIntervalSince($0) > sessionGap }) ?? true {
            defaults.set(sessions + 1, forKey: key(SettingsKey.whatsNewSessions))
        }
        defaults.set(Date(), forKey: key(SettingsKey.whatsNewLastSeen))
    }

    static func noteBackground() {
        UserDefaults.standard.set(Date(), forKey: key(SettingsKey.whatsNewLastSeen))
    }
}

/// New features, shown once after an update and from Settings.
struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Pushed in Settings: no navigation of its own and no button to close it.
    var fromSettings = false

    var body: some View {
        if fromSettings {
            list.navigationTitle("What's New")
        } else {
            NavigationStack {
                list
                    // Large titles never wrap, so at accessibility sizes the title moves into the list.
                    .navigationTitle(dynamicTypeSize.isAccessibilitySize ? Text(verbatim: "") : Text("What's New in LocSim"))
                    .navigationBarTitleDisplayMode(dynamicTypeSize.isAccessibilitySize ? .inline : .large)
                    .safeAreaInset(edge: .bottom) {
                        Button {
                            dismiss()
                        } label: {
                            Text("Continue")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .primaryButton()
                        .padding()
                    }
            }
            .onAppear(perform: WhatsNew.markSeen)
        }
    }

    private var list: some View {
        List {
            if !fromSettings, dynamicTypeSize.isAccessibilitySize {
                Text("What's New in LocSim")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
            }
            Section {
                row("GPX Files", "square.and.arrow.down", .indigo,
                    "Open GPX files from Files, AirDrop or Import in Favorites and add their places to your favorites. Export Favorites shares yours as a GPX file.")
                row("Play Tracks", "play.fill", .teal,
                    "Play a track or route from a GPX file at the speeds it was recorded at, 2× or 4× faster, or at a speed you choose.")
                row("Move Here", "point.topleft.down.to.point.bottomright.curvepath", .blue,
                    "With a location set, drop a pin and tap Move Here. The location moves there in a straight line or along roads, by car or on foot.")
                row("Speed", "speedometer", .orange,
                    "Choose a speed, enter your own, or use Automatic, which goes by the roads it knows. Pause or end the route at any time.")
                row("Notifications", "bell.badge.fill", .red,
                    "LocSim tells you when the simulated location ended in the background, and when a route may move again after its break.")
                row("Questions & Ideas", "bubble.left.and.bubble.right.fill", .green,
                    "Ask a question or share an idea in GitHub Discussions, in any language, from Settings. Posts there are public.")
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

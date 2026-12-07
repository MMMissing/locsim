import SwiftUI

/// When the page of new features shows by itself.
enum WhatsNew {
    /// Raise when the page gets new features: everyone sees it once more.
    static let version = 3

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
        let defaults = UserDefaults.standard
        let seen = defaults.integer(forKey: SettingsKey.whatsNewSeen)
        if seen < version {
            defaults.set(seen, forKey: SettingsKey.whatsNewSince)
            defaults.set(version, forKey: SettingsKey.whatsNewSeen)
        }
        #endif
    }

    /// The page shows the features of the versions after this one: whoever missed a page sees
    /// its features too. Builds from Xcode show all of them.
    static var since: Int {
        #if DEBUG
        return 0
        #else
        let defaults = UserDefaults.standard
        let seen = defaults.integer(forKey: SettingsKey.whatsNewSeen)
        if seen < version { return seen }
        return defaults.object(forKey: SettingsKey.whatsNewSince) as? Int ?? version - 1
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
                ForEach(Self.items.indices.filter { Self.items[$0].version > WhatsNew.since }, id: \.self) { index in
                    row(Self.items[index])
                }
            }
        }
    }

    private struct Item {
        /// The version of the page the feature came with.
        let version: Int
        let title: LocalizedStringKey
        let symbol: String
        let color: Color
        let text: LocalizedStringKey
        var link: (title: LocalizedStringKey, url: URL)? = nil
    }

    private static let items = [
        Item(version: 3, title: "Maps in China", symbol: "map.fill", color: .red,
             text: "On iPhones in mainland China, Apple Maps shows places a few hundred meters from their GPS position. With location access, LocSim notices this and sets the location where the map shows it."),
        Item(version: 3, title: "Disk Image from a Mac", symbol: "externaldrive.fill.badge.plus", color: .gray,
             text: "Instead of the download, LocSim can use the Developer Disk Image from a Mac with Xcode: choose it with Import Disk Image… in Settings."),
        Item(version: 3, title: "StosVPN and LocalDevVPN", symbol: "network", color: .teal,
             text: "If StosVPN or LocalDevVPN is connected, LocSim uses it and leaves it on, instead of turning it off for its own VPN."),
        Item(version: 3, title: "Simplified Chinese", symbol: "character.book.closed.fill", color: .orange,
             text: "LocSim is now also in Simplified Chinese. It uses your iPhone's language, or the one set for LocSim in the Settings app."),
        Item(version: 3, title: "Translators Wanted", symbol: "character.bubble.fill", color: .purple,
             text: "Help translate LocSim into your language. All you need is your native language and English, no technical knowledge.",
             link: (title: "Help Translate", url: AppLinks.translationDiscussion)),
        // Shown to everyone once more with build 14.
        Item(version: 3, title: "Questions & Ideas", symbol: "bubble.left.and.bubble.right.fill", color: .green,
             text: "Ask a question or share an idea in GitHub Discussions, in any language, from Settings."),
        Item(version: 2, title: "GPX Files", symbol: "square.and.arrow.down", color: .indigo,
             text: "Open GPX files from Files, AirDrop or Import in Favorites and add their places to your favorites. Export Favorites shares yours as a GPX file."),
        Item(version: 2, title: "Play Tracks", symbol: "play.fill", color: .teal,
             text: "Play a track or route from a GPX file at the speeds it was recorded at, 2× or 4× faster, or at a speed you choose."),
        Item(version: 1, title: "Move Here", symbol: "point.topleft.down.to.point.bottomright.curvepath", color: .blue,
             text: "With a location set, drop a pin and tap Move Here. The location moves there in a straight line or along roads, by car or on foot."),
        Item(version: 1, title: "Speed", symbol: "speedometer", color: .orange,
             text: "Choose a speed, enter your own, or use Automatic, which goes by the roads it knows. Pause or end the route at any time."),
        Item(version: 1, title: "Notifications", symbol: "bell.badge.fill", color: .red,
             text: "LocSim tells you when the simulated location ended in the background, and when a route may move again after its break."),
    ]

    private func row(_ item: Item) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: item.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(item.color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.headline)
                    Text(item.text)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    #if DEBUG
                    if item.version < WhatsNew.version {
                        // Only in builds from Xcode, which show every row.
                        Text(verbatim: "From page \(item.version): shown only to people who did not see it")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    #endif
                }
                // The link stays an element of its own, so VoiceOver can open it.
                .accessibilityElement(children: .combine)
                if let link = item.link {
                    Link(destination: link.url) {
                        Label(link.title, systemImage: "arrow.up.right")
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

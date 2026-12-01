import SwiftUI

/// When the page of new features shows by itself.
enum WhatsNew {
    /// Raise when the page gets new features: everyone sees it once more.
    static let version = 1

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
        UserDefaults.standard.set(version, forKey: SettingsKey.whatsNewSeen)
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
                row("Move Here", "point.topleft.down.to.point.bottomright.curvepath", .blue,
                    "With a location set, drop a pin and tap Move Here. The location moves there in a straight line or along roads, by car or on foot.")
                row("Speed", "speedometer", .orange,
                    "Choose a speed, enter your own, or use Automatic, which goes by the roads it knows. Pause or end the route at any time.")
                row("Export Favorites", "square.and.arrow.up", .indigo,
                    "Share all favorites as a GPX file, or a single one with Share… in its menu.")
                row("Units", "ruler", .gray,
                    "Kilometers or miles, in Settings.")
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

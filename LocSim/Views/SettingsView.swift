import LocSimCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var session: SimulationSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var recents: RecentList
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage(SettingsKey.hostname) private var hostname = Defaults.hostname
    @AppStorage(SettingsKey.port) private var port = ""
    @AppStorage(SettingsKey.resend) private var resend = Defaults.resend
    @AppStorage(SettingsKey.keepAlive) private var keepAlive = true
    @AppStorage(SettingsKey.autoMount) private var autoMount = true
    @AppStorage(SettingsKey.mapStyle) private var mapStyle = MapStyleOption.standard.rawValue
    @AppStorage(SettingsKey.precision) private var precision = 5
    @AppStorage(SettingsKey.coordinateFormat) private var coordinateFormat = CoordinateFormat.decimal.rawValue
    @AppStorage(SettingsKey.enteredCoordinates) private var enteredCoordinates = EnteredCoordinates.gps.rawValue
    @AppStorage(SettingsKey.zoom) private var zoom = ZoomOption.district.rawValue
    @AppStorage(SettingsKey.units) private var units = UnitsOption.automatic.rawValue
    @AppStorage(SettingsKey.autoApply) private var autoApply = false
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @AppStorage(SettingsKey.recentsEnabled) private var recentsEnabled = true
    @AppStorage(SettingsKey.liveActivity) private var liveActivity = true
    @AppStorage(SettingsKey.iCloudFavorites) private var iCloudFavorites = false
    @ObservedObject private var favorites = FavoriteList.shared

    @State private var importing = false
    // Seven quick taps on Commit show the debug screen in test builds.
    @State private var commitTaps: [Date] = []
    // Read in onAppear: an initial value here would touch the disk every time the parent redraws.
    @State private var notes = PairingNotes()
    @State private var ddiDownloaded = false
    @State private var ddiFiles = false
    @State private var ddiLoading = false
    @State private var ddiError: String?
    @State private var ddiImported: Date?
    @State private var importingDDI = false
    @State private var ddiImporting = false
    @State private var ddiImportError: String?
    @State private var confirmRemoveImportedDDI = false
    @State private var showWelcome = false
    @State private var confirmRemove = false
    @State private var confirmRecentsOff = false
    @State private var confirmDeleteDDI = false
    @State private var webPage: WebPage?
    @AppStorage(SettingsKey.surveySent) private var surveySent = false
    @AppStorage(SettingsKey.surveyClosed) private var surveyClosed = false
    @State private var showSurvey = false

    private var hasPairing: Bool { notes.hasPairing }

    var body: some View {
        NavigationStack {
            Form {
                // Easy to find in the first sessions after an update, then under About. The survey
                // stays here until it is sent or ends.
                if WhatsNew.isOnTop || surveyOpen {
                    Section {
                        if WhatsNew.isOnTop { whatsNewRow }
                        if surveyOpen {
                            NavigationLink {
                                SurveyInviteView(fromSettings: true) { showSurvey = true }
                            } label: {
                                item("Survey", "checklist", .teal)
                            }
                        }
                    }
                }
                statusSection
                pairingSection
                mapSection
                // Only where it matters: on an iPhone whose map is offset, or once chosen.
                if MapOffset.isActive || enteredCoordinates != EnteredCoordinates.gps.rawValue {
                    chinaSection
                }
                favoritesSection
                connectionSection
                ddiSection
                Section {
                    NavigationLink {
                        LogView(log: session.log).environmentObject(session)
                    } label: {
                        LogRow(log: session.log, label: item)
                    }
                }
                helpSection
                aboutSection
                legalSection
            }
            .onAppear(perform: readFiles)
            .onChange(of: session.state) { _, _ in readFiles() }
            // A file copied in by the setup script replaces the stored one; the old connection must go.
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                refreshPairing()
            }
            .sheet(isPresented: $showWelcome, onDismiss: {
                refreshPairing()
                notes.message = nil
            }) {
                WelcomeView(fromSettings: true).environmentObject(session)
            }
            .webPageSheet($webPage)
            .sheet(isPresented: $showSurvey) { SurveyView() }
            .alert("Remove the pairing file?", isPresented: $confirmRemove) {
                Button("Remove Pairing File", role: .destructive) {
                    PairingStore.remove()
                    refreshPairing()
                    Task { await session.pairingChanged() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("A running simulation stops. You need the setup script to create a new one.")
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .pairingImporter(isPresented: $importing, notes: $notes)
            // Turning it off deletes the list; turning it on again would not bring it back.
            .alert("Turn off Recent Locations?", isPresented: $confirmRecentsOff) {
                Button("Turn Off and Delete", role: .destructive) {
                    recentsEnabled = false
                    recents.clear()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The recent locations on this iPhone are deleted.")
            }
            .alert("Delete the DDI files?", isPresented: $confirmDeleteDDI) {
                Button("Delete DDI Files", role: .destructive) {
                    DDIStore.remove()
                    // Deleting also takes back the consent: the next download asks again.
                    UserDefaults.standard.removeObject(forKey: SettingsKey.ddiDownloadAllowed)
                    readFiles()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("About 16 MB. LocSim asks again before it downloads them.")
            }
            .alert("Remove the imported disk image?", isPresented: $confirmRemoveImportedDDI) {
                Button("Remove Imported Disk Image", role: .destructive) {
                    session.removeImportedDDI()
                    ddiImportError = nil
                    readFiles()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("LocSim then uses the download from GitHub again.")
            }
        }
    }

    /// Takes in a file the setup script dropped into Documents and shows the current state.
    private func refreshPairing() {
        let adopted = session.adoptDroppedPairing()
        notes.refresh()
        // A file taken in replaces whatever an earlier import failed with.
        if adopted { notes.message = nil }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                Circle()
                    .fill(session.statusColor)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.statusTitle)
                        .font(.headline)
                    if let detail = stateDetail() {
                        // An error is shown in full: the advice and the code come last.
                        Text(detail)
                            .accessibilityLabel(stateDetail(spoken: true) ?? detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize || session.state.isFailure ? nil : 3)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if session.isPreview || session.canClear {
                    Button(session.isPreview ? String(localized: "End Preview") : String(localized: "Clear")) {
                        if session.isPreview {
                            session.endPreview()
                        } else {
                            Task { await session.clear() }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isClearing)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var pairingSection: some View {
        Section {
            item("Pairing File", "key.fill", .orange,
                 value: hasPairing ? String(localized: "Imported") : String(localized: "Missing"))
            Button {
                importing = true
            } label: {
                item(hasPairing ? "Replace Pairing File" : "Import Pairing File", "square.and.arrow.down.fill", .blue)
            }
            .foregroundStyle(.primary)
            if hasPairing {
                // The setup steps on top have their own row; one announcement is enough.
                PairingCheckRow(announces: !showWelcome) {
                    item("Check Pairing File", "checkmark.shield.fill", .green)
                }
                .foregroundStyle(.primary)
                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    item("Remove Pairing File", "trash.fill", .red)
                }
                .foregroundStyle(.red)
            }
            Button {
                showWelcome = true
            } label: {
                item("Setup Steps", "list.number", .gray)
            }
            .foregroundStyle(.primary)
        } header: {
            Text("Pairing")
        } footer: {
            PairingFooter(notes: notes, fallback: "Created once with the setup script on a computer.")
        }
    }

    private var mapSection: some View {
        Section {
            Picker(selection: $mapStyle) {
                ForEach(MapStyleOption.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                item("Map Style", "map.fill", .teal)
            }
            Picker(selection: $zoom) {
                ForEach(ZoomOption.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                item("Zoom on Selection", "plus.magnifyingglass", .teal)
            }
            Picker(selection: $coordinateFormat) {
                ForEach(CoordinateFormat.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                item("Coordinate Format", "globe.europe.africa", .teal)
            }
            .onChange(of: coordinateFormat) { _, _ in session.coordinateFormatChanged() }
            if coordinateFormat == CoordinateFormat.decimal.rawValue {
                Stepper(value: $precision, in: 3...7) {
                    item("Decimal Places", "number", .teal, value: "\(precision)")
                }
                .onChange(of: precision) { _, _ in session.coordinateFormatChanged() }
            }
            Picker(selection: $units) {
                ForEach(UnitsOption.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                item("Units", "ruler", .teal)
            }
            // The Live Activity of a route shows distance and speed; a standing route sends it nothing new.
            .onChange(of: units) { _, _ in session.liveActivityChanged() }
            Toggle(isOn: $autoApply) {
                item("Set on Selection", "location.fill", .red)
            }
            Toggle(isOn: $haptics) {
                item("Haptics", "iphone.radiowaves.left.and.right", .pink)
            }
            // Off asks first when there is something to delete.
            Toggle(isOn: Binding(get: { recentsEnabled }, set: { on in
                if !on, !recents.items.isEmpty {
                    confirmRecentsOff = true
                } else {
                    recentsEnabled = on
                    if !on { recents.clear() }
                }
            })) {
                item("Recent Locations", "clock.fill", .gray, value: recentsEnabled ? "\(recents.items.count)" : nil)
            }
            Toggle(isOn: $liveActivity) {
                item("Live Activity", "platter.filled.bottom.iphone", .blue)
            }
            .onChange(of: liveActivity) { _, on in session.liveActivityChanged(reshow: on) }
        } header: {
            Text("Map")
        } footer: {
            Text("Recent Locations keeps the last five; turning it off deletes them.")
        }
    }

    private var chinaSection: some View {
        Section {
            Picker(selection: $enteredCoordinates) {
                ForEach(EnteredCoordinates.allCases) { Text($0.title).tag($0.rawValue) }
            } label: {
                item("Coordinates in China", "globe.asia.australia.fill", .teal)
            }
            .onChange(of: enteredCoordinates) { _, _ in session.coordinateFormatChanged() }
        } footer: {
            Text("Maps in mainland China show places 100 to 700 m from their GPS position. This sets which of the two typed, pasted and shown coordinates use. Places picked on the map or found in search are converted automatically.")
        }
    }

    private var favoritesSection: some View {
        Section {
            Toggle(isOn: $iCloudFavorites) {
                item("iCloud Sync", "icloud.fill", .blue)
            }
            .onChange(of: iCloudFavorites) { _, on in
                if on { FavoriteSync.turnedOn(FavoriteList.shared) } else { FavoriteSync.turnedOff() }
            }
            if !favorites.removedByICloud.isEmpty {
                Button {
                    favorites.restoreRemovedByICloud()
                } label: {
                    item("Restore Removed Favorites", "arrow.uturn.backward", .orange,
                         value: "\(favorites.removedByICloud.count)")
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Text("Favorites")
        }
    }

    private var connectionSection: some View {
        Section {
            field("Port", "number", .blue, text: $port, placeholder: String(localized: "Auto"))
            field("Hostname", "desktopcomputer", .blue, text: $hostname,
                  placeholder: Defaults.hostname, keyboard: .asciiCapable)
                // A check result was for the old values.
                .onChange(of: hostname) { _, _ in session.resetPairingCheck() }
                .onChange(of: port) { _, _ in session.resetPairingCheck() }
            Stepper(value: $resend, in: 3...60) {
                item("Resend Interval", "arrow.clockwise", .green,
                     value: Duration.seconds(resend).formatted(.units(allowed: [.seconds], width: .abbreviated)))
            }
            // Applies now, not only after the current wait.
            .onChange(of: resend) { _, _ in session.resendIntervalChanged() }
            Toggle(isOn: $keepAlive) {
                item("Keep Location in Background", "moon.fill", .indigo)
            }
            .onChange(of: keepAlive) { _, on in session.keepAliveChanged(on) }
        } header: {
            Text("Connection")
        } footer: {
            // Same rule as the session: surrounding spaces are ignored, blank means automatic.
            if !port.trimmingCharacters(in: .whitespaces).isEmpty, PairingPorts.manual(port) == nil {
                ErrorFooter(String(localized: "Port must be a number from 1 to 65535. Leave it empty to find it automatically."))
            } else {
                Text("Connecting needs Wi-Fi, then cellular works too.")
            }
        }
    }

    private var ddiSection: some View {
        Section {
            item("Files", "externaldrive.fill", .purple, value: ddiState)
            Toggle(isOn: $autoMount) {
                item("Mount Automatically", "arrow.down.circle.fill", .purple)
            }
            if ddiImported != nil {
                Button(role: .destructive) {
                    confirmRemoveImportedDDI = true
                } label: {
                    item("Remove Imported Disk Image", "trash.fill", .red)
                }
                .foregroundStyle(.red)
                .disabled(ddiBusy)
            } else {
                // Also images for another iOS version, which the current one does not use.
                if ddiFiles {
                    Button(role: .destructive) {
                        confirmDeleteDDI = true
                    } label: {
                        item("Delete DDI Files", "trash.fill", .red)
                    }
                    .foregroundStyle(.red)
                    .disabled(ddiBusy)
                }
                if !ddiDownloaded {
                    Button {
                        downloadDDI()
                    } label: {
                        HStack {
                            item("Download DDI Files", "arrow.down.to.line", .purple)
                            if ddiLoading || session.ddiDownloading { ProgressView() }
                        }
                    }
                    .disabled(ddiLoading || session.ddiDownloading)
                }
            }
            // Only while there is none for this iOS version: once downloaded or imported, it is not needed.
            if ddiImported == nil, !ddiDownloaded {
                Button {
                    importingDDI = true
                } label: {
                    HStack {
                        item("Import Disk Image…", "square.and.arrow.down.fill", .purple)
                        if ddiImporting { ProgressView() }
                    }
                }
                .disabled(ddiBusy)
                // Kept off the form, which already has the pairing file importer.
                .fileImporter(isPresented: $importingDDI, allowedContentTypes: [.folder, .data],
                              allowsMultipleSelection: true) { result in
                    if case .success(let urls) = result, !urls.isEmpty { importDDI(urls) }
                }
            }
        } header: {
            Text("Developer Disk Image")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let ddiError { ErrorFooter(ddiError) }
                if let ddiImportError { ErrorFooter(ddiImportError) }
                if ddiImported != nil {
                    Text("LocSim uses the imported image instead of downloading it. iOS checks its signature when installing it.")
                } else {
                    Text("Needed if iOS does not provide it. About 16 MB from GitHub, can be downloaded here in advance.")
                    if !ddiDownloaded {
                        Text("Or import the Restore folder from /Library/Developer/DeveloperDiskImages/iOS_DDI on a Mac with Xcode.")
                    }
                }
            }
        }
    }

    private var ddiState: String {
        if let ddiImported {
            return String(localized: "Imported \(ddiImported.formatted(date: .abbreviated, time: .omitted))",
                          comment: "Developer Disk Image files; %@ is the date they were imported")
        }
        return ddiDownloaded ? String(localized: "Downloaded") : String(localized: "Not downloaded")
    }

    // A connection may be about to mount the files, or they are being downloaded or imported.
    private var ddiBusy: Bool {
        ddiLoading || ddiImporting || session.ddiDownloading || session.state == .connecting
            || session.state.isReconnecting
    }

    private func importDDI(_ urls: [URL]) {
        ddiImporting = true
        ddiImportError = nil
        Task {
            defer { ddiImporting = false }
            do {
                try await session.importDDI(urls)
                announce(String(localized: "Developer Disk Image imported"))
            } catch {
                ddiImportError = (error as? DDIStore.ImportFailure ?? .unreadable).message
                announce(ddiImportError)
            }
            readFiles()
        }
    }

    private func downloadDDI() {
        ddiLoading = true
        ddiError = nil
        Task {
            defer { ddiLoading = false }
            do {
                try await session.downloadDDI()
                announce(String(localized: "Developer Disk Image downloaded"))
            } catch {
                ddiError = AppError(error).summary
                announce(ddiError)
            }
            readFiles()
        }
    }

    // The result appears in a footer VoiceOver would not reach on its own.
    private func announce(_ text: String?) {
        guard let text else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    private var aboutSection: some View {
        Section {
            item("Version", "info.circle.fill", .gray, value: AppLinks.version)
            item("Commit", "number.circle.fill", .gray, value: AppLinks.commit)
                .contentShape(Rectangle())
                .onTapGesture { commitTapped() }
                .sensoryFeedback(trigger: session.debugUnlocked) { _, unlocked in unlocked && haptics ? .success : nil }
            if session.debugUnlocked {
                NavigationLink {
                    DebugView()
                        .environmentObject(session)
                } label: {
                    item("Debug Info", "ladybug.fill", .gray)
                }
            }
            if !WhatsNew.isOnTop {
                whatsNewRow
            }
            // iOS shows the language choice there only when more than one language is set up.
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                HStack {
                    item("Language", "globe", .blue, value: AppLinks.languageName)
                    Image(systemName: "arrow.up.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary)
            externalLink("Website", "safari.fill", .blue, AppLinks.website)
            externalLink("Repository", "chevron.left.forwardslash.chevron.right", .indigo, AppLinks.repository)
        } header: {
            // The support page and the problem report point here for version and commit.
            Text("About")
        } footer: {
            Text("If Settings shows no Language option for LocSim, add another language under General > Language & Region first.")
        }
    }

    private var helpSection: some View {
        Section {
            externalLink("Support", "questionmark.circle.fill", .blue, AppLinks.support)
            externalLink("Questions & Ideas", "bubble.left.and.bubble.right.fill", .green, AppLinks.discussions)
        } header: {
            Text("Help")
        } footer: {
            Text("“Questions & Ideas” opens GitHub Discussions.")
        }
    }

    private var legalSection: some View {
        Section {
            externalLink("Privacy Policy", "hand.raised.fill", .blue, AppLinks.privacy)
            NavigationLink {
                AcknowledgementsView()
            } label: {
                item("Acknowledgements", "doc.text.fill", .gray)
            }
        } header: {
            Text("Legal")
        }
    }

    // Read through the stored flags, so the row goes away as soon as the survey is sent. Builds
    // run from Xcode keep it, to send again.
    private var surveyOpen: Bool {
        (!surveySent || Survey.canSendAgain) && !surveyClosed && Survey.isOpen
    }

    private var whatsNewRow: some View {
        NavigationLink {
            WhatsNewView(fromSettings: true)
        } label: {
            item("What's New", "star.fill", .orange)
        }
    }

    private func externalLink(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ url: URL) -> some View {
        Button {
            webPage = WebPage(url: url)
        } label: {
            HStack {
                item(title, symbol, color)
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
    }

    private func readFiles() {
        refreshPairing()
        ddiDownloaded = DDIStore.isDownloaded(DDIMethod.current)
        ddiFiles = DDIStore.hasFiles
        ddiImported = DDIStore.importedDate(DDIMethod.current)
        // A download that failed here may have worked since, e.g. while connecting.
        if ddiDownloaded { ddiError = nil }
    }

    /// Test builds only, and only until LocSim ends: App Store builds have no hidden features.
    private func commitTapped() {
        guard ProcessStats.isTestBuild, !session.debugUnlocked else { return }
        let now = Date()
        commitTaps = commitTaps.filter { now.timeIntervalSince($0) < 3 } + [now]
        if commitTaps.count >= 7 {
            commitTaps = []
            session.debugUnlocked = true
        }
    }

    private func item(
        _ title: LocalizedStringKey, _ symbol: String, _ color: Color, value: String? = nil
    ) -> some View {
        // At large text sizes the value goes below the title, which then has the full width.
        let stacked = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let value, !stacked { valueText(value) }
            }
            if let value, stacked { valueText(value) }
        }
    }

    private func valueText(_ value: String) -> some View {
        Text(value)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    private func field(
        _ title: LocalizedStringKey, _ symbol: String, _ color: Color, text: Binding<String>, placeholder: String,
        keyboard: UIKeyboardType = .numbersAndPunctuation
    ) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            item(title, symbol, color)
            TextField(placeholder, text: text)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(keyboard)
                // Without it VoiceOver reads only the placeholder, e.g. "Auto".
                .accessibilityLabel(Text(title))
        }
    }

    /// `spoken` reads the coordinate in words for VoiceOver.
    private func stateDetail(spoken: Bool = false) -> String? {
        if session.isClearing { return nil }
        switch session.state {
        case .active:
            var parts: [String] = []
            if let active = session.active {
                parts.append(spoken ? CoordinateParser.spoken(active) : CoordinateParser.format(active))
            }
            if let port = session.port { parts.append(String(localized: "Port \(Int(port))")) }
            if session.isPreview { parts.append(String(localized: "The location of this iPhone does not change.")) }
            return parts.joined(separator: " · ")
        // Reconnecting shows no title elsewhere in this row; the question texts need it.
        case .reconnecting(let error): return error.summary
        case .failed(let error):
            let message = session.message(for: error).replacingOccurrences(of: "\n\n", with: " ")
            return String(localized: "\(message) (\(error.code))")
        case .connecting: return session.connectStep
        default: return nil
        }
    }
}

/// Observes the log on its own, so Settings is not redrawn for every new line.
private struct LogRow<Label: View>: View {
    @ObservedObject var log: LogStore
    let label: (LocalizedStringKey, String, Color, String?) -> Label

    var body: some View {
        label("Log", "text.alignleft", .gray, "\(log.lines.count)")
    }
}

struct LogView: View {
    @EnvironmentObject private var session: SimulationSession
    @ObservedObject var log: LogStore
    @AppStorage(SettingsKey.haptics) private var haptics = true
    @State private var copied = 0

    var body: some View {
        ScrollView {
            if log.lines.isEmpty {
                ContentUnavailableView("No Entries", systemImage: "text.alignleft")
                    .padding(.top, 80)
            } else {
                // One text per line: VoiceOver can step through them, and only new lines are laid out.
                // No text selection: the system copy would go through Universal Clipboard.
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(log.lines) { line in
                        Text(line.text)
                    }
                }
                .font(.system(.caption, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
        .defaultScrollAnchor(.bottom)
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    // The log holds coordinates; keep it off the user's other devices.
                    Clipboard.copy(log.text, expiresAfter: 600)
                    copied += 1
                    AccessibilityNotification.Announcement(String(localized: "Log copied")).post()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("Copy Log")
                .disabled(log.lines.isEmpty)
                Button(role: .destructive) {
                    session.clearLog()
                    AccessibilityNotification.Announcement(String(localized: "Log cleared")).post()
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Clear Log")
                .disabled(log.lines.isEmpty)
            }
        }
        .sensoryFeedback(trigger: copied) { _, _ in haptics ? .success : nil }
    }
}

/// Footer for an error: the icon carries the color, the text stays readable.
struct ErrorFooter: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }
}

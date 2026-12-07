import Foundation
import LocSimCore

/// User-facing error with a stable code for support. `detail` keeps the
/// technical message from the device layer.
struct AppError: Error, Equatable {
    let code: String
    let title: String
    let message: String
    let detail: String

    static let clearFailedCode = "LS-402"
    static let otherVPNCode = "LS-207"
    static let ddiConsentCode = "LS-303"
    static let unreachableCode = "LS-201"
    static let pairingServiceCode = "LS-202"
    static let rejectedCode = "LS-203"
    static let connectionFailedCode = "LS-206"
    static let vpnNoticeCode = "LS-209"
    static let notConnectedCode = "LS-204"
    /// Errors that ask the user something; the answer (Continue, Download) sets the location.
    static let questionCodes = [otherVPNCode, ddiConsentCode, vpnNoticeCode]

    /// The device or the file itself refuses the pairing, as opposed to not being reachable.
    var rejectsPairing: Bool { ["LS-100", "LS-101", "LS-102", Self.rejectedCode].contains(code) }

    init(_ error: Error) {
        let detail = error.localizedDescription
        let kind: DeviceError.Kind = (error as? DeviceError)?.kind ?? (error is URLError ? .ddiDownload : .other)
        let entry = Self.entry(for: kind, error: error as? DeviceError, detail: detail)
        code = entry.code
        title = entry.title
        message = entry.message
        self.detail = detail
    }

    /// Title, message and code in one line, e.g. for a footer.
    var summary: String { String(localized: "\(title): \(message) (\(code))") }

    /// Message followed by the code, for places that already show the title.
    var messageWithCode: String { String(localized: "\(message) (\(code))") }

    /// Text for the clipboard, so a support request contains everything needed.
    /// Whether hostname and port were changed is included, not their values.
    var report: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let hostname = UserDefaults.standard.string(forKey: SettingsKey.hostname)?.trimmingCharacters(in: .whitespaces) ?? ""
        let port = UserDefaults.standard.string(forKey: SettingsKey.port)?.trimmingCharacters(in: .whitespaces) ?? ""
        let hostnameNote = hostname.isEmpty || hostname == Defaults.hostname ? "default" : "custom"
        // An invalid value is ignored when connecting, so it is no manual port.
        let portNote = port.isEmpty ? "auto" : PairingPorts.manual(port) == nil ? "invalid, auto" : "manual"
        let mount = UserDefaults.standard.bool(forKey: SettingsKey.autoMount) ? "on" : "off"
        let imported = DDIStore.imported(DDIMethod.current) != nil ? ", imported DDI" : ""
        let build = Self.osBuild.map { " (\($0))" } ?? ""
        return """
            \(code) \(title)
            \(detail)
            LocSim \(AppLinks.version) \(AppLinks.commit), iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)\(build), \(Self.model)
            hostname \(hostnameNote), port \(portNote), auto mount \(mount)\(imported)
            """
    }

    /// The iOS build, e.g. 23C5027a, which tells a beta apart from a release.
    static var osBuild: String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    /// The model identifier, e.g. iPhone18,3.
    static var model: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private typealias Entry = (code: String, title: String, message: String)

    private static func entry(for kind: DeviceError.Kind, error: DeviceError?, detail: String) -> Entry {
        switch kind {
        case .pairingMissing:
            return ("LS-100", String(localized: "No pairing file"),
                    String(localized: "Run the setup script, or import a pairing file in LocSim's settings under Pairing."))
        case .pairingInvalid:
            return ("LS-101", String(localized: "Pairing file not valid"),
                    String(localized: "The file could not be read. Create a new one with the setup script."))
        case .pairingLockdown:
            return ("LS-102", String(localized: "Wrong pairing file"),
                    String(localized: "This is a lockdown pairing file. LocSim needs the RPPairing file from the setup script."))
        case .pairingRefused:
            return rejectedEntry
        case .localTunnel:
            return ("LS-205", String(localized: "Local connection not started"),
                    String(localized: "LocSim could not start its connection to this iPhone. Allow the VPN configuration when iOS asks and try again."))
        case .otherVPN:
            return (otherVPNCode, String(localized: "Another VPN is selected"),
                    String(localized: "LocSim's local connection replaces it while a location is active. Tap Set Location on the map, then Continue, and select your VPN again in Settings afterwards."))
        case .localNetwork:
            return ("LS-208", String(localized: "Local Network access off"),
                    String(localized: "Allow Local Network for LocSim under Settings > Privacy & Security > Local Network, then try again."))
        case .vpnNotice:
            return (vpnNoticeCode, String(localized: "Local connection"),
                    String(localized: "LocSim adds a VPN configuration to reach this iPhone, and iOS asks to allow it. iOS may also ask for location access, so the simulated location holds while LocSim is in the background. If another VPN is selected, iOS turns it off; select it again in Settings afterwards."))
        case .tunnel:
            return tunnelEntry(error, detail: detail)
        case .notConnected:
            return (notConnectedCode, String(localized: "Connection lost"),
                    String(localized: "The connection to the device closed. Check Wi-Fi. LocSim reconnects on its own while a location is active."))
        case .ddiQuery:
            return ("LS-300", String(localized: "Developer Disk Image not available"),
                    String(localized: "The disk image state could not be read. Check that Developer Mode is on."))
        case .ddiConsent:
            return (ddiConsentCode, String(localized: "Developer Disk Image needed"),
                    String(localized: "iOS has not provided it. LocSim can download it from GitHub, about 16 MB."))
        case .ddiDownload:
            return ("LS-301", String(localized: "Download failed"),
                    String(localized: "The Developer Disk Image could not be downloaded. Check the internet connection."))
        case .ddiInstall:
            // The device refuses an imported image that does not fit; only the user can replace it.
            let message = DDIStore.imported(DDIMethod.current) != nil
                ? String(localized: "Installing the imported disk image failed. It needs an internet connection; if it keeps failing, remove it in LocSim's settings to use the download.")
                : String(localized: "Installing the disk image failed. It needs an internet connection; try again.")
            return ("LS-302", String(localized: "Developer Disk Image not installed"), message)
        case .locationService:
            // With the switch on, the image was mounted or connecting stopped before this point.
            let message = UserDefaults.standard.bool(forKey: SettingsKey.autoMount)
                ? String(localized: "The device did not provide location simulation. Try again; if it keeps failing, restart the device.")
                : String(localized: "The device did not provide location simulation. Turn on Mount Automatically in LocSim's settings under Developer Disk Image, or restart the device.")
            return ("LS-400", String(localized: "Location service unavailable"), message)
        case .setLocation:
            return ("LS-401", String(localized: "Location not set"),
                    String(localized: "Sending the location failed. Tap Set Location to try again."))
        case .storage:
            return ("LS-901", String(localized: "Not enough storage"),
                    String(localized: "Free up storage on this iPhone, then try again."))
        case .clearLocation:
            return (clearFailedCode, String(localized: "Location not cleared"),
                    String(localized: "Quit LocSim in the App Switcher to restore the real location."))
        case .other:
            return ("LS-900", String(localized: "Unexpected error"),
                    String(localized: "Copy the details and include them in a support request."))
        }
    }

    private static func tunnelEntry(_ error: DeviceError?, detail: String) -> Entry {
        switch TunnelFailure.classify(code: error?.code, subCode: error?.subCode, message: detail) {
        case .rejected:
            return rejectedEntry
        case .timeout:
            return (unreachableCode, String(localized: "Device not reachable"),
                    String(localized: "Join a Wi-Fi network and try again."))
        case .unavailable:
            return (pairingServiceCode, String(localized: "Pairing service unavailable"),
                    String(localized: "Join a Wi-Fi network. If it keeps failing, enable Show this iPhone when on Wi-Fi in Finder, or in the Apple Devices app on Windows. Also allow Local Network for LocSim under Settings > Privacy & Security > Local Network."))
        case .other:
            return (connectionFailedCode, String(localized: "Connection failed"),
                    String(localized: "The connection to the device broke off. Check Wi-Fi and try again."))
        }
    }

    private static var rejectedEntry: Entry {
        (rejectedCode, String(localized: "Pairing rejected"),
         String(localized: "The device did not accept the pairing file. Check that the hostname in LocSim's settings matches the one used by the setup script, or create a new file, for example after clearing trusted computers."))
    }
}

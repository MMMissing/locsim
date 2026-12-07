import DeviceCheck
import Foundation
import UIKit

/// A survey before the App Store release, offered once and kept in Settings until it ends.
/// Nothing leaves the device until Send; the answers carry no name, and the website's Worker
/// keeps them 90 days at most (see the privacy policy).
enum Survey {
    static let endpoint = URL(string: "https://locsim.rockykln.com/api/survey")!
    /// The server takes answers until the end of 31 January 2027 (UTC); `site/src/survey.mjs` has the same date.
    static let end = Date(timeIntervalSince1970: 1_801_440_000)

    private static var defaults: UserDefaults { .standard }

    static var isSent: Bool { defaults.bool(forKey: SettingsKey.surveySent) }

    /// Running, and not yet sent from this installation.
    static var isOpen: Bool {
        !Demo.isOn && Date() < end && !isSent && !defaults.bool(forKey: SettingsKey.surveyClosed)
    }

    /// Shows by itself once: in a later session than What's New, after a location was set.
    static var isDue: Bool {
        isOpen && !defaults.bool(forKey: SettingsKey.surveyOffered) && LastCoordinate.isSaved && WhatsNew.sessions >= 2
    }

    static func markOffered() {
        defaults.set(true, forKey: SettingsKey.surveyOffered)
    }

    /// Random and only for this survey: the server takes one set of answers per installation.
    static var sender: String {
        if let id = defaults.string(forKey: SettingsKey.surveySender) { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: SettingsKey.surveySender)
        return id
    }

    /// Answers so far, kept until they are sent, so closing the survey loses nothing.
    static var draft: SurveyAnswers {
        get {
            defaults.data(forKey: SettingsKey.surveyDraft)
                .flatMap { try? JSONDecoder().decode(SurveyAnswers.self, from: $0) } ?? SurveyAnswers()
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: SettingsKey.surveyDraft)
        }
    }

    enum Outcome {
        case sent, closed, failed
    }

    /// Sends the answers once. The server also answers "sent" when it has this installation's answers already.
    @MainActor
    static func send(_ answers: SurveyAnswers) async -> Outcome {
        // Apple's DeviceCheck lets the server check that this is a real iPhone with LocSim and that it
        // has not sent before. Without a token (Simulator) the server refuses.
        guard DCDevice.current.isSupported, let token = try? await DCDevice.current.generateToken() else {
            return .failed
        }
        var trimmed = answers
        trimmed.feedback = String(answers.feedback.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SurveyAnswers.feedbackLimit))
        let payload = Payload(
            sender: sender, app: AppLinks.version, device: AppError.model, ios: iOSVersion,
            language: Bundle.main.preferredLocalizations.first ?? "en", test: isTestBuild,
            token: token.base64EncodedString(), answers: trimmed
        )
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(payload)
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        switch status {
        // 409: this iPhone or installation sent before.
        case 200, 201, 409:
            defaults.set(true, forKey: SettingsKey.surveySent)
            defaults.removeObject(forKey: SettingsKey.surveyDraft)
            return .sent
        case 410:
            defaults.set(true, forKey: SettingsKey.surveyClosed)
            return .closed
        default:
            return .failed
        }
    }

    /// Debug screen: as if never offered or sent, with a new sender, so it can be sent again.
    static func reset() {
        for key in [SettingsKey.surveySent, SettingsKey.surveyClosed, SettingsKey.surveyOffered,
                    SettingsKey.surveySender, SettingsKey.surveyDraft] {
            defaults.removeObject(forKey: key)
        }
    }

    static var debugLine: String {
        "survey: " + (isSent ? "sent" : isOpen ? "open" : "closed")
            + (defaults.bool(forKey: SettingsKey.surveyOffered) ? ", offered" : ", not offered")
    }

    /// Answers from builds run from Xcode are marked, so they can be left out.
    private static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// Major and minor version, e.g. 26.4.
    @MainActor
    private static var iOSVersion: String {
        UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
    }

    private struct Payload: Encodable {
        let sender: String
        let app: String
        let device: String
        let ios: String
        let language: String
        let test: Bool
        let token: String
        let answers: SurveyAnswers
    }
}

/// The answers, by the keys the server knows (`site/src/survey.mjs`). Every question is optional.
struct SurveyAnswers: Codable, Equatable {
    var uses: [String] = []
    var setup: String?
    var hardest: String?
    var ratings: [String: String] = [:]
    var price: String?
    var wish: String?
    var feedback = ""

    static let feedbackLimit = 1000

    var isEmpty: Bool {
        uses.isEmpty && setup == nil && hardest == nil && ratings.isEmpty && price == nil && wish == nil
            && feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Questions and their answers in the order shown.
enum SurveyQuestions {
    struct Option: Identifiable {
        let key: String
        let title: String
        var id: String { key }

        init(_ key: String, _ title: String) {
            self.key = key
            self.title = title
        }
    }

    static var uses: [Option] {
        [Option("games", String(localized: "Games")),
         Option("testing", String(localized: "Testing apps or websites")),
         Option("social", String(localized: "Social or dating apps")),
         Option("privacy", String(localized: "Privacy")),
         Option("other", String(localized: "Something else"))]
    }

    static var setup: [Option] {
        [Option("easy", String(localized: "Easy")),
         Option("effort", String(localized: "Took some effort")),
         Option("hard", String(localized: "Hard, but I made it")),
         Option("help", String(localized: "I needed help"))]
    }

    static var hardest: [Option] {
        [Option("developerMode", String(localized: "Developer Mode")),
         Option("pairingFile", String(localized: "Creating the pairing file")),
         Option("wifi", String(localized: "The Wi-Fi connection")),
         Option("diskImage", String(localized: "The Developer Disk Image")),
         Option("nothing", String(localized: "Nothing"))]
    }

    static var rated: [Option] {
        [Option("setLocation", String(localized: "Setting a location")),
         Option("background", String(localized: "Keeping it in the background")),
         Option("routes", String(localized: "Routes")),
         Option("favorites", String(localized: "Favorites")),
         Option("gpx", String(localized: "GPX files")),
         Option("widgets", String(localized: "Widgets and Shortcuts"))]
    }

    static var ratings: [Option] {
        [Option("good", String(localized: "Works well")),
         Option("okay", String(localized: "Works mostly")),
         Option("poor", String(localized: "Works poorly")),
         Option("unused", String(localized: "Not used"))]
    }

    static var price: [Option] {
        let (low, high) = priceLimits
        return [Option("free", String(localized: "Only if it's free")),
                Option("onceLow", String(localized: "Once, up to \(low)")),
                Option("onceMid", String(localized: "Once, up to \(high)")),
                Option("onceHigh", String(localized: "Once, more than \(high)")),
                Option("subscription", String(localized: "A small subscription"))]
    }

    static var wish: [Option] {
        [Option("drawnRoutes", String(localized: "Routes drawn on the map")),
         Option("savedRoutes", String(localized: "Saved routes to play again")),
         Option("joystick", String(localized: "A joystick to walk around")),
         Option("ipad", String(localized: "iPad layout")),
         Option("other", String(localized: "Something else"))]
    }

    /// About 3 and 6 euros in the person's currency, rounded to amounts people know from stores.
    /// The server only gets the step (onceLow, onceMid, onceHigh), not the amount.
    private static var priceLimits: (String, String) {
        let table: [String: (Double, Double)] = [
            "EUR": (3, 6), "USD": (3, 6), "GBP": (3, 5), "CHF": (3, 6), "CAD": (4, 8), "AUD": (5, 10),
            "NZD": (5, 10), "SGD": (4, 8), "CNY": (20, 40), "HKD": (25, 50), "TWD": (100, 200),
            "JPY": (500, 1000), "KRW": (4000, 8000), "INR": (250, 500), "BRL": (15, 30), "MXN": (60, 120),
            "PLN": (15, 30), "CZK": (80, 150), "HUF": (1200, 2400), "SEK": (35, 70), "NOK": (35, 70),
            "DKK": (25, 45), "TRY": (100, 200), "ZAR": (60, 120),
        ]
        let local = Locale.current.currency?.identifier ?? "USD"
        let code = table[local] == nil ? "USD" : local
        let amounts = table[code] ?? (3, 6)
        let style = FloatingPointFormatStyle<Double>.Currency(code: code).precision(.fractionLength(0))
        return (amounts.0.formatted(style), amounts.1.formatted(style))
    }
}

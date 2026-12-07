import DeviceCheck
import Foundation
import SwiftUI
import UIKit

/// A survey before the App Store release: an invitation once per installation, about two seconds
/// after What's New, then in Settings until it is sent or ends. Nothing leaves the device until
/// Send; the answers carry no name, and the website's Worker keeps them 90 days at most (see the
/// privacy policy).
enum Survey {
    static let endpoint = URL(string: "https://locsim.rockykln.com/api/survey")!
    /// The server takes answers until the end of 31 January 2027 (UTC); `site/src/survey.mjs` has the same date.
    static let end = Date(timeIntervalSince1970: 1_801_440_000)
    /// 31 January 2027, for the texts; shown in UTC like the end above.
    static let lastDay = Date(timeIntervalSince1970: 1_801_353_600)

    private static var defaults: UserDefaults { .standard }

    static var isSent: Bool { defaults.bool(forKey: SettingsKey.surveySent) }

    /// Builds run from Xcode invite on every launch and can send again, to try it out.
    static var canSendAgain: Bool { isXcodeBuild }

    /// Running, and not yet sent from this installation.
    static var isOpen: Bool {
        !Demo.isOn && Date() < end && !defaults.bool(forKey: SettingsKey.surveyClosed) && (canSendAgain || !isSent)
    }

    private static var offeredThisLaunch = false

    /// The invitation shows by itself once per installation, after a location was set: right after
    /// What's New, or else in a later session than What's New.
    static func isDue(afterWhatsNew: Bool) -> Bool {
        guard isOpen, !offeredThisLaunch else { return false }
        if canSendAgain { return true }
        return !defaults.bool(forKey: SettingsKey.surveyOffered) && LastCoordinate.isSaved
            && (afterWhatsNew || WhatsNew.sessions >= 2)
    }

    static func markOffered() {
        offeredThisLaunch = true
        defaults.set(true, forKey: SettingsKey.surveyOffered)
    }

    /// Taking part. A build run from Xcode that sent already starts over, as a new installation.
    static func begin() {
        guard canSendAgain, isSent else { return }
        for key in [SettingsKey.surveySent, SettingsKey.surveySender, SettingsKey.surveyDraft] {
            defaults.removeObject(forKey: key)
        }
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
            language: Bundle.main.preferredLocalizations.first ?? "en", test: isXcodeBuild,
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

    /// What became of the last invitation this launch, for the debug screen.
    static var inviteNote = "not checked"

    static var debugLine: String {
        "survey: " + (isSent ? "sent" : isOpen ? "open" : "closed")
            + (defaults.bool(forKey: SettingsKey.surveyOffered) ? ", offered" : ", not offered")
            + ", invitation " + inviteNote
    }

    /// Answers from builds run from Xcode are marked, so they can be left out.
    static var isXcodeBuild: Bool {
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
    /// Stars from 1 to 5; 0 is "not used".
    var ratings: [String: Int] = [:]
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
        let symbol: String
        let color: Color
        var id: String { key }

        init(_ key: String, _ title: String, _ symbol: String, _ color: Color) {
            self.key = key
            self.title = title
            self.symbol = symbol
            self.color = color
        }
    }

    static var uses: [Option] {
        [Option("games", String(localized: "Games"), "gamecontroller.fill", .purple),
         Option("testing", String(localized: "Testing apps or websites"), "hammer.fill", .gray),
         Option("social", String(localized: "Social or dating apps"), "person.2.fill", .pink),
         Option("privacy", String(localized: "Privacy"), "hand.raised.fill", .blue),
         Option("other", String(localized: "Something else"), "ellipsis", .secondary)]
    }

    static var setup: [Option] {
        [Option("easy", String(localized: "Easy"), "face.smiling.inverse", .green),
         Option("effort", String(localized: "Took some effort"), "clock.fill", .yellow),
         Option("hard", String(localized: "Hard, but I made it"), "figure.climbing", .orange),
         Option("help", String(localized: "I needed help"), "questionmark.bubble.fill", .blue)]
    }

    static var hardest: [Option] {
        [Option("developerMode", String(localized: "Developer Mode"), "hammer.fill", .gray),
         Option("pairingFile", String(localized: "Creating the pairing file"), "doc.badge.gearshape.fill", .blue),
         Option("wifi", String(localized: "The Wi-Fi connection"), "wifi", .teal),
         Option("diskImage", String(localized: "The Developer Disk Image"), "externaldrive.fill", .purple),
         Option("nothing", String(localized: "Nothing"), "checkmark.seal.fill", .green)]
    }

    static var rated: [Option] {
        [Option("setLocation", String(localized: "Setting a location"), "mappin.and.ellipse", .red),
         Option("background", String(localized: "Keeping the location in the background"), "clock.arrow.circlepath", .indigo),
         Option("routes", String(localized: "Routes"), "point.topleft.down.to.point.bottomright.curvepath", .blue),
         Option("favorites", String(localized: "Favorites"), "list.star", .orange),
         Option("gpx", String(localized: "GPX files"), "doc.text.fill", .teal),
         Option("widgets", String(localized: "Widgets and Shortcuts"), "square.grid.2x2.fill", .purple)]
    }

    static var price: [Option] {
        let (low, high) = priceLimits
        return [Option("free", String(localized: "Only if it's free"), "gift.fill", .green),
                Option("onceLow", String(localized: "Once, up to \(low)"), "tag.fill", .blue),
                Option("onceMid", String(localized: "Once, up to \(high)"), "tag.fill", .indigo),
                Option("onceHigh", String(localized: "Once, more than \(high)"), "tag.fill", .purple),
                Option("subscription", String(localized: "A small subscription"), "arrow.triangle.2.circlepath", .orange)]
    }

    static var wish: [Option] {
        [Option("drawnRoutes", String(localized: "Routes drawn on the map"), "scribble.variable", .blue),
         Option("savedRoutes", String(localized: "Saved routes to play again"), "bookmark.fill", .orange),
         Option("joystick", String(localized: "A joystick to walk around"), "dpad.fill", .purple),
         Option("ipad", String(localized: "iPad layout"), "ipad", .gray),
         Option("other", String(localized: "Something else"), "ellipsis", .secondary)]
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

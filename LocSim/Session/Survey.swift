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

    /// While answers are on their way: the map waits with requests from widgets and links.
    private(set) static var isSending = false

    /// After the end, unsent answers and the survey number have no use on the iPhone any more.
    static func removeLeftovers() {
        guard Date() >= end || defaults.bool(forKey: SettingsKey.surveyClosed) else { return }
        defaults.removeObject(forKey: SettingsKey.surveyDraft)
        defaults.removeObject(forKey: SettingsKey.surveySender)
    }

    /// Builds run from Xcode invite on every launch and can send again, to try it out.
    static var canSendAgain: Bool { isXcodeBuild }

    /// Running, and not yet sent from this installation.
    static var isOpen: Bool {
        !Demo.isOn && Date() < end && !defaults.bool(forKey: SettingsKey.surveyClosed) && (canSendAgain || !isSent)
    }

    private static var offeredThisLaunch = false

    /// The invitation shows by itself once per installation, after a location was set: after What's
    /// New, or in a later session. Builds run from Xcode invite on every launch.
    static var isDue: Bool {
        // Not in the demo for the screenshots, which runs as a build from Xcode.
        guard isOpen, !offeredThisLaunch, !Demo.isOn else { return false }
        if canSendAgain { return true }
        return !defaults.bool(forKey: SettingsKey.surveyOffered) && LastCoordinate.isSaved
            && (WhatsNew.shownThisLaunch || WhatsNew.sessions >= 2)
    }

    static func markOffered() {
        offeredThisLaunch = true
        // A build run from Xcode shares its data with the TestFlight build on the same iPhone; its
        // invitations and sends must not count there.
        if !canSendAgain { defaults.set(true, forKey: SettingsKey.surveyOffered) }
    }

    /// Random and only for this survey: the server takes one set of answers per installation. It
    /// is deleted once the answers are sent, so nothing on the iPhone points to them any more.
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
        /// `alreadySent`: this iPhone or installation sent before, nothing new was stored.
        case sent, alreadySent, closed, failed
    }

    /// Sends the answers once. The server also answers "sent" when it has this installation's answers already.
    @MainActor
    static func send(_ answers: SurveyAnswers) async -> Outcome {
        isSending = true
        defer { isSending = false }
        // Apple's DeviceCheck lets the server check that this is a real iPhone with LocSim and that it
        // has not sent before. Without a token (Simulator) the server refuses.
        guard DCDevice.current.isSupported, let token = try? await DCDevice.current.generateToken() else {
            return .failed
        }
        let trimmed = answers.forSending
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
        case 200, 201, 409:
            if !canSendAgain { defaults.set(true, forKey: SettingsKey.surveySent) }
            defaults.removeObject(forKey: SettingsKey.surveyDraft)
            defaults.removeObject(forKey: SettingsKey.surveySender)
            return status == 409 ? .alreadySent : .sent
        case 410:
            defaults.set(true, forKey: SettingsKey.surveyClosed)
            removeLeftovers()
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
    /// Own words after "Something else".
    var usesOther = ""
    var setup: String?
    /// Own words after "I needed help".
    var setupHelp = ""
    var hardest: String?
    /// Stars from 1 to 5; 0 is "not used".
    var ratings: [String: Int] = [:]
    var price: String?
    var wishes: [String] = []
    /// The languages after "More languages".
    var wishLanguages = ""
    /// Own words after "Something else".
    var wishOther = ""
    var feedback = ""

    static let feedbackLimit = 1000
    static let shortTextLimit = 300

    /// Control and direction characters, which the server removes as well (`site/src/survey.mjs`):
    /// a text of only these counts as empty here too.
    private static let removedScalars: Set<Unicode.Scalar> = {
        let ranges: [ClosedRange<UInt32>] = [0x00...0x08, 0x0B...0x1F, 0x7F...0x9F, 0x61C...0x61C, 0x200E...0x200F,
                                             0x202A...0x202E, 0x2066...0x2069]
        return Set(ranges.flatMap { $0 }.compactMap { Unicode.Scalar($0) })
    }()

    init() {}

    // A draft from an earlier build may lack newer keys; it is kept anyway.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uses = try c.decodeIfPresent([String].self, forKey: .uses) ?? []
        usesOther = try c.decodeIfPresent(String.self, forKey: .usesOther) ?? ""
        setup = try c.decodeIfPresent(String.self, forKey: .setup)
        setupHelp = try c.decodeIfPresent(String.self, forKey: .setupHelp) ?? ""
        hardest = try c.decodeIfPresent(String.self, forKey: .hardest)
        ratings = (try? c.decodeIfPresent([String: Int].self, forKey: .ratings)) ?? [:]
        price = try c.decodeIfPresent(String.self, forKey: .price)
        wishes = try c.decodeIfPresent([String].self, forKey: .wishes) ?? []
        wishLanguages = try c.decodeIfPresent(String.self, forKey: .wishLanguages) ?? ""
        wishOther = try c.decodeIfPresent(String.self, forKey: .wishOther) ?? ""
        feedback = try c.decodeIfPresent(String.self, forKey: .feedback) ?? ""
    }

    var isEmpty: Bool {
        let sent = forSending
        return sent.uses.isEmpty && sent.setup == nil && sent.hardest == nil && sent.ratings.isEmpty && sent.price == nil
            && sent.wishes.isEmpty && sent.usesOther.isEmpty && sent.setupHelp.isEmpty && sent.wishLanguages.isEmpty
            && sent.wishOther.isEmpty && sent.feedback.isEmpty
    }

    /// The same choices, apart from what is typed: for the haptic feedback on a choice.
    func sameChoices(as other: SurveyAnswers) -> Bool {
        uses == other.uses && setup == other.setup && hardest == other.hardest && ratings == other.ratings
            && price == other.price && wishes == other.wishes
    }

    /// Texts trimmed and within their limits; own words only if their choice is still made.
    var forSending: SurveyAnswers {
        func clean(_ text: String, _ limit: Int) -> String {
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            let kept = String(lines.unicodeScalars.filter { !Self.removedScalars.contains($0) })
            return String(kept.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        }
        var sent = self
        sent.usesOther = uses.contains("other") ? clean(usesOther, Self.shortTextLimit) : ""
        sent.setupHelp = setup == "help" ? clean(setupHelp, Self.shortTextLimit) : ""
        sent.wishLanguages = wishes.contains("languages") ? clean(wishLanguages, Self.shortTextLimit) : ""
        sent.wishOther = wishes.contains("other") ? clean(wishOther, Self.shortTextLimit) : ""
        sent.feedback = clean(feedback, Self.feedbackLimit)
        return sent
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
         Option("other", String(localized: "Something else"), "ellipsis", .gray)]
    }

    static var setup: [Option] {
        [Option("easy", String(localized: "Easy"), "face.smiling.inverse", .green),
         Option("effort", String(localized: "Took some effort"), "clock.fill", .orange),
         Option("hard", String(localized: "Hard, but I made it"), "figure.climbing", .red),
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
         Option("languages", String(localized: "More languages"), "character.bubble.fill", .purple),
         Option("ipad", String(localized: "iPad layout"), "ipad", .gray),
         Option("other", String(localized: "Something else"), "ellipsis", .gray)]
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

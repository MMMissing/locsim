import SwiftUI

/// Asks whether to take part, and says what is sent, why and for how long. Shown once by itself
/// and from Settings; Take Part opens the questions (SurveyView).
struct SurveyInviteView: View {
    @Environment(\.dismiss) private var dismiss
    /// Pushed in Settings: no navigation of its own and no button to close it.
    var fromSettings = false
    let onTakePart: () -> Void

    @State private var webPage: WebPage?

    var body: some View {
        Group {
            if fromSettings {
                content.navigationTitle("Survey").navigationBarTitleDisplayMode(.inline)
            } else {
                NavigationStack {
                    content
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close", systemImage: "xmark") { dismiss() }
                            }
                        }
                }
            }
        }
        .onAppear(perform: Survey.markOffered)
        .webPageSheet($webPage)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "checklist")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 58, height: 58)
                        .background(Color.teal.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Help Shape LocSim")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("Before LocSim comes to the App Store, we would like to know how it works for you: seven short questions, about two minutes. Every question is optional.")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 20) {
                    point("hand.raised.fill", .blue, "Voluntary",
                          "Nothing is sent until you tap Send after the last question. By sending, you agree that your answers are processed as described here and in the privacy policy. You can withdraw your consent at any time.")
                    point("eye.slash.fill", .indigo, "Without Your Name",
                          "No name, email address, location or device identifier. Sent along are the app version, iPhone model, iOS version, language and a random number made only for the survey. Please don't enter personal data in the free text.")
                    point("checkmark.shield.fill", .green, "Protected Against Misuse",
                          "Apple's DeviceCheck confirms that the answers come from a real iPhone, so each iPhone can send only once. Apple does not see your answers.")
                    point("calendar.badge.clock", .orange, "Kept 90 Days at Most",
                          "Each answer is deleted after 90 days at the latest, and all of them when LocSim comes to the App Store. Your IP address is not stored with the answers.")
                }
                Button {
                    webPage = WebPage(url: AppLinks.surveyPrivacy)
                } label: {
                    Label("Privacy Policy", systemImage: "arrow.up.right")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    Survey.begin()
                    onTakePart()
                    if !fromSettings { dismiss() }
                } label: {
                    Text("Take Part")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .primaryButton()
                if !fromSettings {
                    Button("Not Now") { dismiss() }
                        .padding(.vertical, 4)
                    Text("You can also take part later in Settings, until \(Survey.lastDay.formatted(Self.dayStyle)).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    /// The last day in UTC, as the server counts it.
    private static let dayStyle = Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt)

    private func point(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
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
        .accessibilityElement(children: .combine)
    }
}

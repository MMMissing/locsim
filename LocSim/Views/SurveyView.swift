import SwiftUI

/// The questions, one at a time, after Take Part in the invitation (SurveyInviteView).
struct SurveyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.haptics) private var haptics = true

    @State private var answers = Survey.draft
    @State private var step = Page.uses
    @State private var forward = true
    @State private var sending = false
    @State private var outcome: Survey.Outcome?
    @State private var success = 0
    @FocusState private var writing: Bool

    private enum Page: Int, CaseIterable {
        case uses, setup, hardest, ratings, price, wish, feedback
    }

    var body: some View {
        NavigationStack {
            Group {
                switch outcome {
                case .sent:
                    finished(symbol: "checkmark.seal.fill", color: .green, title: Text("Thank You!"),
                             text: Text("Your answers were sent. They help shape LocSim for the App Store."))
                case .closed:
                    finished(symbol: "calendar.badge.exclamationmark", color: .orange, title: Text("The Survey Has Ended"),
                             text: Text("Thank you for your interest."))
                case .failed, nil:
                    questions
                }
            }
            .navigationTitle("Survey")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if outcome != .sent, outcome != .closed {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
            }
        }
        .onChange(of: answers) { _, new in Survey.draft = new }
        .sensoryFeedback(.selection, trigger: answers) { old, new in haptics && old.feedback == new.feedback }
        .sensoryFeedback(trigger: success) { _, _ in haptics ? .success : nil }
    }

    // MARK: Pages

    private var questions: some View {
        ZStack {
            ScrollView {
                page(step)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .id(step)
            .transition(pageTransition)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { controls }
    }

    @ViewBuilder private func page(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            switch page {
            case .uses:
                heading("target", .red, Text("What do you use LocSim for?"), hint: Text("Choose all that apply."))
                ForEach(SurveyQuestions.uses) { option in
                    choice(option, selected: answers.uses.contains(option.key), multiple: true) {
                        if let index = answers.uses.firstIndex(of: option.key) {
                            answers.uses.remove(at: index)
                        } else {
                            answers.uses.append(option.key)
                        }
                    }
                }
            case .setup:
                heading("wrench.and.screwdriver.fill", .gray, Text("How did the setup go?"))
                single(SurveyQuestions.setup, $answers.setup)
            case .hardest:
                heading("mountain.2.fill", .brown, Text("What was the hardest part of the setup?"))
                single(SurveyQuestions.hardest, $answers.hardest)
            case .ratings:
                heading("star.fill", .yellow, Text("How well does it work for you?"),
                        hint: Text("Tap the stars, or Not used for what you don't use."))
                ForEach(SurveyQuestions.rated) { item in
                    rating(item)
                }
            case .price:
                heading("tag.fill", .blue, Text("Would you pay for LocSim in the App Store?"))
                single(SurveyQuestions.price, $answers.price)
            case .wish:
                heading("wand.and.stars", .purple, Text("What would you like most?"))
                single(SurveyQuestions.wish, $answers.wish)
            case .feedback:
                heading("text.bubble.fill", .teal, Text("Anything else?"),
                        hint: Text("Feedback, problems or ideas, in any language."))
                feedbackField
            }
        }
    }

    private func heading(_ symbol: String, _ color: Color, _ title: Text, hint: Text? = nil) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                title
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let hint {
                    hint
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.bottom, 4)
    }

    private func single(_ options: [SurveyQuestions.Option], _ value: Binding<String?>) -> some View {
        ForEach(options) { option in
            // A second tap takes the answer back.
            choice(option, selected: value.wrappedValue == option.key, multiple: false) {
                value.wrappedValue = value.wrappedValue == option.key ? nil : option.key
            }
        }
    }

    private func choice(_ option: SurveyQuestions.Option, selected: Bool, multiple: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                icon(option.symbol, option.color)
                Text(option.title)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected
                      ? (multiple ? "checkmark.square.fill" : "checkmark.circle.fill")
                      : (multiple ? "square" : "circle"))
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: card)
            .overlay { card.strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2) }
            .contentShape(card)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func rating(_ item: SurveyQuestions.Option) -> some View {
        let value = answers.ratings[item.key]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                icon(item.symbol, item.color)
                Text(item.title)
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    answers.ratings[item.key] = value == 0 ? nil : 0
                } label: {
                    Text("Not used")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(value == 0 ? Color.white : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(value == 0 ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                        .fixedSize()
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(item.title): not used"))
                .accessibilityAddTraits(value == 0 ? .isSelected : [])
            }
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        // The same star again takes the rating back.
                        answers.ratings[item.key] = value == star ? nil : star
                    } label: {
                        Image(systemName: (value ?? 0) >= star ? "star.fill" : "star")
                            .font(.title2)
                            .foregroundStyle((value ?? 0) >= star ? Color.yellow : Color.secondary.opacity(0.4))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(item.title))
            .accessibilityValue(Self.ratingText(value))
            .accessibilityAdjustableAction { direction in
                let current = value ?? 0
                switch direction {
                case .increment: answers.ratings[item.key] = min(current + 1, 5)
                case .decrement: answers.ratings[item.key] = current > 1 ? current - 1 : nil
                @unknown default: break
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: card)
    }

    private static func ratingText(_ value: Int?) -> String {
        switch value {
        case nil: String(localized: "Not rated")
        case 0?: String(localized: "Not used")
        case let stars?: String(localized: "\(stars) of 5 stars")
        }
    }

    private var feedbackField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Your text", text: $answers.feedback, axis: .vertical)
                .lineLimit(6...14)
                .focused($writing)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: card)
                .onChange(of: answers.feedback) { _, text in
                    if text.count > SurveyAnswers.feedbackLimit {
                        answers.feedback = String(text.prefix(SurveyAnswers.feedbackLimit))
                    }
                }
            HStack(alignment: .firstTextBaseline) {
                Text("Please don't enter personal data.")
                Spacer()
                Text(verbatim: "\(answers.feedback.count)/\(SurveyAnswers.feedbackLimit)")
                    .monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func icon(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }

    private var card: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    // MARK: Moving between pages

    private var controls: some View {
        VStack(spacing: 10) {
            if outcome == .failed {
                Text("Could not send. Check the internet connection and try again.")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if step == .feedback {
                (answers.isEmpty
                    ? Text("Answer at least one question to send.")
                    : Text("Only when you tap Send, your answers are sent, with the app version, iPhone model, iOS version and language."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Question \(step.rawValue + 1) of \(Page.allCases.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: Double(step.rawValue + 1), total: Double(Page.allCases.count))
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 12) {
                if step != .uses {
                    Button {
                        move(to: Page(rawValue: step.rawValue - 1))
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 30)
                            .padding(.vertical, 6)
                    }
                    .secondaryButton()
                }
                Button {
                    if step == .feedback {
                        Task { await send() }
                    } else {
                        move(to: Page(rawValue: step.rawValue + 1))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(nextTitle)
                        if sending { ProgressView() }
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .primaryButton()
                .disabled(sending || (step == .feedback && answers.isEmpty))
            }
        }
        .padding()
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var nextTitle: LocalizedStringKey {
        if step == .feedback { return "Send" }
        return isAnswered(step) ? "Next" : "Skip"
    }

    private func isAnswered(_ page: Page) -> Bool {
        switch page {
        case .uses: !answers.uses.isEmpty
        case .setup: answers.setup != nil
        case .hardest: answers.hardest != nil
        case .ratings: !answers.ratings.isEmpty
        case .price: answers.price != nil
        case .wish: answers.wish != nil
        case .feedback: !answers.feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .move(edge: forward ? .trailing : .leading),
                           removal: .move(edge: forward ? .leading : .trailing))
            .combined(with: .opacity)
    }

    private func move(to page: Page?) {
        guard let page else { return }
        writing = false
        if outcome == .failed { outcome = nil }
        // The direction first, so the page that leaves slides the right way.
        forward = page.rawValue > step.rawValue
        Task { @MainActor in
            withAnimation(.snappy) { step = page }
        }
    }

    private func finished(symbol: String, color: Color, title: Text, text: Text) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 64))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            title
                .font(.title.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            text
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom) {
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .primaryButton()
            .padding()
            .frame(maxWidth: 600)
        }
    }

    private func send() async {
        writing = false
        sending = true
        let result = await Survey.send(answers)
        sending = false
        withAnimation { outcome = result }
        if result == .sent {
            success += 1
            AccessibilityNotification.Announcement(String(localized: "Sent")).post()
        }
    }
}

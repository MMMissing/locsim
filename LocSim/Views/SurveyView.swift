import SwiftUI

/// The questions, one at a time, after Take Part in the invitation (SurveyInviteView).
struct SurveyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(SettingsKey.haptics) private var haptics = true

    @State private var answers = Survey.draft
    @State private var step = Page.uses
    @State private var forward = true
    @State private var sending = false
    /// While a page slides in: a quick second tap on Next must not send from the last page unseen.
    @State private var moving = false
    @State private var outcome: Survey.Outcome?
    @State private var success = 0
    @FocusState private var writing: Bool
    @AccessibilityFocusState private var headingFocused: Bool

    /// In the order shown. The pages for own words follow their question only when its "Something
    /// else", "I needed help" or "More languages" is chosen.
    private enum Page: CaseIterable {
        case uses, usesOther, setup, setupHelp, hardest, ratings, price, wishes, wishLanguages, wishOther, feedback
    }

    private var pages: [Page] {
        Page.allCases.filter { page in
            switch page {
            case .usesOther: answers.uses.contains("other")
            case .setupHelp: answers.setup == "help"
            case .wishLanguages: answers.wishes.contains("languages")
            case .wishOther: answers.wishes.contains("other")
            default: true
            }
        }
    }

    private var index: Int { pages.firstIndex(of: step) ?? 0 }

    var body: some View {
        NavigationStack {
            Group {
                switch outcome {
                case .sent:
                    finished(symbol: "checkmark.seal.fill", color: .green, title: Text("Thank You!"),
                             text: Text("Your answers were sent. They help shape LocSim for the App Store."))
                case .alreadySent:
                    finished(symbol: "checkmark.circle.fill", color: .green, title: Text("Already Sent"),
                             text: Text("This iPhone has already sent its answers. Thank you!"))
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
                    if outcome == nil || outcome == .failed {
                        Button("Close", systemImage: "xmark") { dismiss() }
                            .disabled(sending)
                    }
                }
            }
        }
        // Closing while sending would hide whether it worked.
        .interactiveDismissDisabled(sending)
        .onChange(of: answers) { _, new in Survey.draft = new }
        .sensoryFeedback(.selection, trigger: answers) { old, new in haptics && old.sameChoices(as: new) == false }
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
        .disabled(sending)
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { controls }
    }

    @ViewBuilder private func page(_ page: Page) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            switch page {
            case .uses:
                heading(Text("What do you use LocSim for?"), hint: Text("Choose all that apply."))
                several(SurveyQuestions.uses, $answers.uses)
            case .usesOther:
                heading(Text("What else do you use LocSim for?"), hint: Text("In your own words, in any language."))
                textField($answers.usesOther, limit: SurveyAnswers.shortTextLimit)
            case .setup:
                heading(Text("How did the setup go?"))
                single(SurveyQuestions.setup, $answers.setup)
            case .setupHelp:
                heading(Text("What did you need help with?"), hint: Text("In your own words, in any language."))
                textField($answers.setupHelp, limit: SurveyAnswers.shortTextLimit)
            case .hardest:
                heading(Text("What was the hardest part of the setup?"))
                single(SurveyQuestions.hardest, $answers.hardest)
            case .ratings:
                heading(Text("How well does it work for you?"),
                        hint: Text("Tap the stars, or Not used for what you don't use."))
                ForEach(SurveyQuestions.rated) { item in
                    rating(item)
                }
            case .price:
                heading(Text("Would you pay for LocSim in the App Store?"))
                single(SurveyQuestions.price, $answers.price)
            case .wishes:
                heading(Text("What would you like?"), hint: Text("Choose all that apply."))
                several(SurveyQuestions.wish, $answers.wishes)
            case .wishLanguages:
                heading(Text("Which languages would you like?"))
                textField($answers.wishLanguages, limit: SurveyAnswers.shortTextLimit)
            case .wishOther:
                heading(Text("What else would you like?"), hint: Text("In your own words, in any language."))
                textField($answers.wishOther, limit: SurveyAnswers.shortTextLimit)
            case .feedback:
                heading(Text("Anything else?"),
                        hint: Text("Feedback, problems or ideas, in any language."))
                textField($answers.feedback, limit: SurveyAnswers.feedbackLimit)
                (answers.isEmpty
                    ? Text("Answer at least one question to send.")
                    : Text("Your answers are sent only when you tap Send, together with the app version, iPhone model, iOS version, language and a random number made only for the survey."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func heading(_ title: Text, hint: Text? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            title
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
            if let hint {
                hint
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func several(_ options: [SurveyQuestions.Option], _ value: Binding<[String]>) -> some View {
        ForEach(options) { option in
            choice(option, selected: value.wrappedValue.contains(option.key), multiple: true) {
                if let index = value.wrappedValue.firstIndex(of: option.key) {
                    value.wrappedValue.remove(at: index)
                } else {
                    value.wrappedValue.append(option.key)
                }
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
                    .foregroundStyle(selected ? Color.accentColor : Color(.systemGray))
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
        let notUsed = Button {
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
        // The stars and Not used carry the name for VoiceOver.
        let title = Text(item.title)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
        return VStack(alignment: .leading, spacing: 8) {
            // At accessibility sizes the name gets its own line, so long words are not broken.
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 12) {
                    icon(item.symbol, item.color)
                    Spacer(minLength: 0)
                    notUsed
                }
                title
            } else {
                HStack(spacing: 12) {
                    icon(item.symbol, item.color)
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    notUsed
                }
            }
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        // The same star again takes the rating back.
                        answers.ratings[item.key] = value == star ? nil : star
                    } label: {
                        Image(systemName: (value ?? 0) >= star ? "star.fill" : "star")
                            .font(.title2)
                            .foregroundStyle((value ?? 0) >= star ? Color.yellow : Color(.systemGray))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .opacity(value == 0 ? 0.4 : 1)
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

    private func textField(_ text: Binding<String>, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Your text", text: text, axis: .vertical)
                .lineLimit(3...8)
                .focused($writing)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: card)
                .onChange(of: text.wrappedValue) { _, new in
                    if new.count > limit { text.wrappedValue = String(new.prefix(limit)) }
                }
            HStack(alignment: .firstTextBaseline) {
                Text("Please don't enter personal data.")
                Spacer()
                Text(verbatim: "\(text.wrappedValue.count)/\(limit)")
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
            }
            // Room for the text while the keyboard is up.
            if !writing {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Question \(index + 1) of \(pages.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(index + 1), total: Double(pages.count))
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 12) {
                if index > 0 {
                    Button {
                        move(by: -1)
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 30)
                            .padding(.vertical, 6)
                    }
                    .secondaryButton()
                    .disabled(sending)
                }
                Button {
                    if step == .feedback {
                        Task { await send() }
                    } else {
                        move(by: 1)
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
                .disabled(sending || moving || (step == .feedback && answers.isEmpty))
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
        case .usesOther: !answers.usesOther.isBlank
        case .setup: answers.setup != nil
        case .setupHelp: !answers.setupHelp.isBlank
        case .hardest: answers.hardest != nil
        case .ratings: !answers.ratings.isEmpty
        case .price: answers.price != nil
        case .wishes: !answers.wishes.isEmpty
        case .wishLanguages: !answers.wishLanguages.isBlank
        case .wishOther: !answers.wishOther.isBlank
        case .feedback: !answers.feedback.isBlank
        }
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .move(edge: forward ? .trailing : .leading),
                           removal: .move(edge: forward ? .leading : .trailing))
            .combined(with: .opacity)
    }

    private func move(by offset: Int) {
        let target = index + offset
        guard pages.indices.contains(target) else { return }
        let page = pages[target]
        writing = false
        if outcome == .failed { outcome = nil }
        // The direction first, so the page that leaves slides the right way.
        forward = offset > 0
        moving = true
        Task { @MainActor in
            withAnimation(.snappy) { step = page }
            // VoiceOver reads the new question instead of staying on the button.
            try? await Task.sleep(for: .milliseconds(400))
            moving = false
            headingFocused = true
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
        if result == .sent || result == .alreadySent {
            success += 1
            AccessibilityNotification.Announcement(String(localized: "Sent")).post()
        }
    }
}

private extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

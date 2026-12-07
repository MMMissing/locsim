import SwiftUI

/// The survey: shown once by itself, and from Settings until it is sent or ends.
struct SurveyView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.haptics) private var haptics = true
    /// Pushed in Settings: no navigation of its own and no button to close it.
    var fromSettings = false

    @State private var answers = Survey.draft
    @State private var sending = false
    @State private var sent = Survey.isSent
    @State private var problem: LocalizedStringKey?
    @State private var feedback = 0

    var body: some View {
        if fromSettings {
            form.navigationTitle("Survey")
        } else {
            NavigationStack {
                form
                    .navigationTitle("Survey")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(sent ? "Done" : "Not Now") { dismiss() }
                        }
                    }
            }
        }
    }

    private var form: some View {
        Form {
            if sent {
                Section {
                    Text("Thank you! Your answers were sent.")
                }
            } else {
                questions
            }
        }
        .onAppear(perform: Survey.markOffered)
        .onChange(of: answers) { _, new in Survey.draft = new }
        .sensoryFeedback(trigger: feedback) { _, _ in haptics ? .success : nil }
    }

    @ViewBuilder private var questions: some View {
        Section {
            Text("Help shape LocSim before its App Store release: a few short questions, about two minutes. Every question is optional.")
        } footer: {
            Text("Only when you tap Send, your answers go to locsim.rockykln.com without your name, together with the app version, iPhone model, iOS version and language. They are kept 90 days at most.")
        }
        Section {
            ForEach(SurveyQuestions.uses) { option in
                choice(option.title, selected: answers.uses.contains(option.key)) {
                    if let index = answers.uses.firstIndex(of: option.key) {
                        answers.uses.remove(at: index)
                    } else {
                        answers.uses.append(option.key)
                    }
                }
            }
        } header: {
            Text("What do you use LocSim for?")
        } footer: {
            Text("Choose all that apply.")
        }
        single("How did the setup go?", SurveyQuestions.setup, $answers.setup)
        single("What was the hardest part of the setup?", SurveyQuestions.hardest, $answers.hardest)
        Section {
            ForEach(SurveyQuestions.rated) { item in
                Picker(selection: rating(item.key)) {
                    Text(verbatim: "–").tag(String?.none)
                    ForEach(SurveyQuestions.ratings) { option in
                        Text(option.title).tag(Optional(option.key))
                    }
                } label: {
                    Text(item.title)
                }
                .pickerStyle(.menu)
            }
        } header: {
            Text("How well does it work for you?")
        }
        single("Would you pay for LocSim in the App Store?", SurveyQuestions.price, $answers.price)
        single("What would you like most?", SurveyQuestions.wish, $answers.wish)
        Section {
            TextField("Feedback, problems, ideas", text: $answers.feedback, axis: .vertical)
                .lineLimit(3...10)
                .onChange(of: answers.feedback) { _, text in
                    if text.count > SurveyAnswers.feedbackLimit {
                        answers.feedback = String(text.prefix(SurveyAnswers.feedbackLimit))
                    }
                }
        } header: {
            Text("Anything else?")
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                Text("Please don't enter personal data.")
                Spacer()
                Text(verbatim: "\(answers.feedback.count)/\(SurveyAnswers.feedbackLimit)")
                    .monospacedDigit()
            }
        }
        Section {
            Button {
                Task { await send() }
            } label: {
                HStack {
                    Text("Send")
                    if sending {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(answers.isEmpty || sending)
        } footer: {
            if let problem {
                Text(problem)
            }
        }
    }

    private func single(_ title: LocalizedStringKey, _ options: [SurveyQuestions.Option], _ value: Binding<String?>) -> some View {
        Section {
            ForEach(options) { option in
                // A second tap takes the answer back.
                choice(option.title, selected: value.wrappedValue == option.key) {
                    value.wrappedValue = value.wrappedValue == option.key ? nil : option.key
                }
            }
        } header: {
            Text(title)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func rating(_ key: String) -> Binding<String?> {
        Binding {
            answers.ratings[key]
        } set: { value in
            answers.ratings[key] = value
        }
    }

    private func send() async {
        sending = true
        problem = nil
        let outcome = await Survey.send(answers)
        sending = false
        switch outcome {
        case .sent:
            sent = true
            feedback += 1
            AccessibilityNotification.Announcement(String(localized: "Sent")).post()
        case .closed:
            problem = "The survey has ended. Thank you for your interest."
        case .failed:
            problem = "Could not send. Check the internet connection and try again."
        }
    }
}

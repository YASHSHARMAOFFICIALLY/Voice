import SwiftUI
import VoiceCore

/// The onboarding window: one screen per `OnboardingStep`.
struct OnboardingWindow: View {
    @ObservedObject var model: OnboardingModel
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            stepContent
            Spacer(minLength: 0)
            footer
        }
        .padding(28)
        .frame(width: 520, height: 340)
        .onAppear(perform: model.startPolling)
        .onDisappear(perform: model.stopPolling)
    }

    @ViewBuilder private var stepContent: some View {
        switch model.flow.step {
        case .welcome:
            textStep(
                title: "Welcome to Voice",
                text: "Voice takes meeting notes and types what you say. Everything is processed on "
                    + "this Mac. The next steps ask for the permissions it needs and explain each one."
            )
        case .microphone:
            PermissionStepView(permission: .microphone, model: model)
        case .screenRecording:
            PermissionStepView(permission: .screenRecording, model: model)
        case .accessibility:
            PermissionStepView(permission: .accessibility, model: model)
        case .model:
            ModelDownloadStep(model: model)
        case .notesModel:
            NotesModelDownloadStep(model: model)
        case .done:
            textStep(
                title: "You're set",
                text: "Voice lives in the menu bar. Reopen this window any time from Permissions… "
                    + "in the menu."
            )
        }
    }

    private func textStep(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title.bold())
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            if model.flow.step.isSkippable {
                Button("Skip") {
                    model.skip()
                }
            }
            if model.flow.isDone {
                Button("Close") {
                    dismissWindow(id: WindowID.onboarding)
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Continue") {
                    model.next()
                }
                .disabled(!model.canAdvance)
            }
        }
    }
}

import SwiftUI
import VoiceCore

/// The onboarding screen that downloads the default Whisper model.
struct ModelDownloadStep: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Speech model", systemImage: "arrow.down.circle")
                .font(.title2.bold())
            Text(
                "Voice transcribes on this Mac, so it needs a speech model: \(variant.displayName), "
                    + "\(variant.formattedSize). This is the only download needed for dictation and "
                    + "transcription. Nothing you say is sent anywhere."
            )
            .fixedSize(horizontal: false, vertical: true)
            ModelDownloadControls(
                state: model.download,
                size: variant.formattedSize,
                start: model.startModelDownload,
                cancel: model.cancelModelDownload
            )
        }
    }

    private var variant: WhisperVariant {
        model.models.selectedVariant
    }

}

/// The optional onboarding screen that downloads the local notes model.
struct NotesModelDownloadStep: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        let variant = model.models.selectedLLMVariant
        VStack(alignment: .leading, spacing: 16) {
            Label("Download notes model (~\(variant.formattedSize))", systemImage: "text.badge.star")
                .font(.title2.bold())
            Text(
                "To write meeting summaries on this Mac, Voice needs a language model: "
                    + "\(variant.displayName). You can skip this and download it later in Settings; "
                    + "meetings are still recorded and transcribed without it."
            )
            .fixedSize(horizontal: false, vertical: true)
            ModelDownloadControls(
                state: model.notesDownload,
                size: variant.formattedSize,
                start: model.startNotesModelDownload,
                cancel: model.cancelNotesModelDownload
            )
        }
    }
}

/// Download button, progress bar, and resume/finished states shared by both model steps.
struct ModelDownloadControls: View {
    let state: ModelDownloadState
    let size: String
    let start: () -> Void
    let cancel: () -> Void

    var body: some View {
        switch state {
        case .idle:
            Button("Download \(size)", action: start)
            .keyboardShortcut(.defaultAction)
        case .downloading(let fraction):
            ProgressView(value: fraction) {
                Text("Downloading… \(Int((fraction * 100).rounded())) %")
                    .monospacedDigit()
            }
            Button("Cancel", action: cancel)
        case .cancelled:
            retry(message: "Download cancelled. What was already downloaded is kept.")
        case .failed(let reason):
            retry(message: "Download failed: \(reason)")
        case .finished:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                Text("Model downloaded")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func retry(message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Resume download", action: start)
            .keyboardShortcut(.defaultAction)
        }
    }
}

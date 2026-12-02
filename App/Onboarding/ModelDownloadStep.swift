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
            content
        }
    }

    private var variant: WhisperVariant {
        model.models.selectedVariant
    }

    @ViewBuilder private var content: some View {
        switch model.download {
        case .idle:
            Button("Download \(variant.formattedSize)") {
                model.startModelDownload()
            }
            .keyboardShortcut(.defaultAction)
        case .downloading(let fraction):
            ProgressView(value: fraction) {
                Text("Downloading… \(Int((fraction * 100).rounded())) %")
                    .monospacedDigit()
            }
            Button("Cancel") {
                model.cancelModelDownload()
            }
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
            Button("Resume download") {
                model.startModelDownload()
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}

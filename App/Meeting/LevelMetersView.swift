import SwiftUI
import VoiceCore

/// Two small meters that show the microphone and system audio are both being captured.
struct LevelMetersView: View {
    let levels: RecordingLevels
    let hasSystemTrack: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LevelMeterRow(label: "Mic", symbol: "mic.fill", level: levels.mic)
            if hasSystemTrack {
                LevelMeterRow(label: "System", symbol: "speaker.wave.2.fill", level: levels.system)
            } else {
                Label("System audio is not being recorded", systemImage: "speaker.slash.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct LevelMeterRow: View {
    let label: String
    let symbol: String
    let level: Float

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(.green)
                        .frame(width: proxy.size.width * RecordingLevels.meterFraction(level))
                }
            }
            .frame(height: 6)
            .animation(.linear(duration: 0.1), value: level)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) level")
        .accessibilityValue("\(Int(RecordingLevels.meterFraction(level) * 100)) percent")
    }
}

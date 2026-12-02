import SwiftUI
import VoiceCore

/// The transcript as speaker-coloured rows with timestamps. Rows are created lazily, so a long
/// meeting scrolls without building every row up front.
struct TranscriptTab: View {
    let segments: [TranscriptSegment]
    var scrollToMs: Int?
    @ObservedObject var playback: PlaybackController
    var names: [String: String] = [:]
    var rename: (String, String) -> Void = { _, _ in }
    @State private var renaming: String?
    @State private var newName = ""

    var body: some View {
        if segments.isEmpty {
            Text("No transcript yet.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
            if playback.hasAudio {
                PlaybackBar(playback: playback)
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                            TranscriptRow(
                                segment: segment,
                                color: Self.color(for: segment.speaker, in: speakers),
                                name: names[segment.speaker] ?? segment.speaker,
                                isHit: index == hitIndex,
                                rename: {
                                    newName = names[segment.speaker] ?? ""
                                    renaming = segment.speaker
                                },
                                play: playback.hasAudio ? { playback.play(fromMs: segment.startMs) } : nil
                            )
                            .id(index)
                        }
                    }
                    .padding(16)
                }
                .onAppear { scrollToHit(proxy) }
                .onChange(of: segments.count) { scrollToHit(proxy) }
            }
            }
            .alert(
                "Rename “\(renaming ?? "")”",
                isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
            ) {
                TextField("Name", text: $newName)
                Button("Rename") {
                    if let renaming {
                        rename(renaming, newName)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The name is used for this speaker everywhere in this meeting, including exports.")
            }
        }
    }

    private var hitIndex: Int? {
        scrollToMs.flatMap { target in segments.firstIndex { $0.startMs == target } }
    }

    private func scrollToHit(_ proxy: ScrollViewProxy) {
        if let hitIndex {
            proxy.scrollTo(hitIndex, anchor: .center)
        }
    }

    private var speakers: [String] {
        var seen: [String] = []
        for segment in segments where !seen.contains(segment.speaker) {
            seen.append(segment.speaker)
        }
        return seen
    }

    private static let palette: [Color] = [.blue, .purple, .teal, .orange, .pink, .indigo, .brown]

    static func color(for speaker: String, in speakers: [String]) -> Color {
        if speaker == TranscriptSegment.you {
            return .green
        }
        let others = speakers.filter { $0 != TranscriptSegment.you }
        let index = others.firstIndex(of: speaker) ?? 0
        return palette[index % palette.count]
    }
}

struct TranscriptRow: View {
    let segment: TranscriptSegment
    let color: Color
    var name: String?
    var isHit = false
    var rename: () -> Void = {}
    var play: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(TranscriptChunker.timestamp(ms: segment.startMs)) {
                play?()
            }
            .buttonStyle(.plain)
            .disabled(play == nil)
            .font(.caption.monospacedDigit())
            .foregroundStyle(play == nil ? Color.secondary : Color.accentColor)
            .frame(width: 52, alignment: .trailing)
            .help(play == nil ? "No audio for this meeting" : "Play from here")
            VStack(alignment: .leading, spacing: 2) {
                Button(name ?? segment.speaker, action: rename)
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .help("Rename this speaker")
                Text(segment.text)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
        .background(isHit ? Color.yellow.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// Play/pause and the current position.
struct PlaybackBar: View {
    @ObservedObject var playback: PlaybackController

    var body: some View {
        HStack(spacing: 10) {
            Button {
                playback.togglePlayPause()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            Text(TranscriptChunker.timestamp(ms: playback.positionMs))
                .monospacedDigit()
            ProgressView(value: Double(playback.positionMs), total: Double(max(1, playback.durationMs)))
            Text(TranscriptChunker.timestamp(ms: playback.durationMs))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

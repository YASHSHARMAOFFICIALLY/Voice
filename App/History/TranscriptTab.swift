import SwiftUI
import VoiceCore

/// The transcript as speaker-coloured rows with timestamps. Rows are created lazily, so a long
/// meeting scrolls without building every row up front.
struct TranscriptTab: View {
    let segments: [TranscriptSegment]
    var scrollToMs: Int?

    var body: some View {
        if segments.isEmpty {
            Text("No transcript yet.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                            TranscriptRow(
                                segment: segment,
                                color: Self.color(for: segment.speaker, in: speakers),
                                isHit: index == hitIndex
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
    var isHit = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(TranscriptChunker.timestamp(ms: segment.startMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(segment.speaker)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                Text(segment.text)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
        .background(isHit ? Color.yellow.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

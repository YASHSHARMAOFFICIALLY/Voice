import SwiftUI
import VoiceCore

/// Enhanced notes (AI-added lines in grey), then the summary, decisions and action items.
struct NotesTab: View {
    let meeting: Meeting
    @ObservedObject var model: MeetingDetailModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !model.noteLines.isEmpty {
                    section("Notes") {
                        ForEach(Array(model.noteLines.enumerated()), id: \.offset) { _, line in
                            Text(line.text)
                                .foregroundStyle(line.isAIAdded ? .secondary : .primary)
                                .textSelection(.enabled)
                        }
                    }
                }
                if let notes = model.notes {
                    bullets("Summary", notes.summary)
                    bullets("Decisions", notes.decisions)
                }
                if !model.actionItems.isEmpty {
                    section("Action items") {
                        ForEach(model.actionItems) { item in
                            Toggle(isOn: Binding(
                                get: { item.done },
                                set: { model.setDone($0, item: item) }
                            )) {
                                Text(Self.label(for: item))
                                    .strikethrough(item.done)
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                footer
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var footer: some View {
        if MeetingBadge(meeting.status) == .processing || model.isGenerating {
            ProgressView(meeting.status == .transcribing ? "Transcribing…" : "Writing notes…")
                .controlSize(.small)
        } else if meeting.status == .ready {
            HStack(spacing: 12) {
                Button(meeting.hasNotes ? "Regenerate notes" : "Generate notes") {
                    model.generateNotes(for: meeting)
                }
                if let disclosure = LLMProvider.disclosure(forStored: meeting.llmProvider), meeting.hasNotes {
                    Text(disclosure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let message = model.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if meeting.status == .failed {
            Text(meeting.errorMessage ?? "This meeting could not be processed.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func bullets(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            section(title) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    Text("• \(item)")
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    static func label(for item: ActionItemRecord) -> String {
        var text = item.text
        let details = [item.owner, item.due].compactMap { $0 }.filter { !$0.isEmpty }
        if !details.isEmpty {
            text += " (\(details.joined(separator: ", ")))"
        }
        return text
    }
}

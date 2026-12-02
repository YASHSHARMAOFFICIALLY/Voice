import SwiftUI
import VoiceCore

/// The history sidebar: meetings grouped into Today, Yesterday, Previous 7 days and Earlier.
struct MeetingListView: View {
    @ObservedObject var model: HistoryViewModel
    @State private var pendingDelete: Meeting?

    var body: some View {
        List(selection: $model.selection) {
            if let results = model.results {
                ForEach(results) { result in
                    if let meeting = model.meeting(result.meetingID) {
                        SearchResultRow(meeting: meeting, result: result)
                            .tag(meeting.id)
                            .contextMenu { deleteButton(meeting) }
                    }
                }
            } else {
                ForEach(model.sections) { section in
                    Section(section.group.title) {
                        ForEach(section.meetings) { meeting in
                            MeetingRow(meeting: meeting) {
                                model.retry(meeting)
                            }
                            .tag(meeting.id)
                            .contextMenu { deleteButton(meeting) }
                        }
                    }
                }
            }
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: "Search meetings")
        .onDeleteCommand {
            pendingDelete = model.selectedMeeting
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.title ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { meeting in
            Button("Delete", role: .destructive) {
                model.delete(meeting)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The notes, transcript and audio are removed from this Mac. This cannot be undone.")
        }
        .overlay {
            if let results = model.results, results.isEmpty {
                Text("No meetings match.")
                    .foregroundStyle(.secondary)
            } else if model.meetings.isEmpty {
                Text("Your meetings will appear here.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension MeetingListView {
    private func deleteButton(_ meeting: Meeting) -> some View {
        Button("Delete…", role: .destructive) {
            pendingDelete = meeting
        }
        .disabled(!model.canDelete(meeting))
    }
}

struct SearchResultRow: View {
    let meeting: Meeting
    let result: SearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(meeting.title)
                .lineLimit(1)
            Text(Self.highlighted(result.snippet))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    /// Turns the snippet's highlight markers into bold, primary-coloured text.
    static func highlighted(_ snippet: String) -> AttributedString {
        var output = AttributedString()
        var rest = Substring(snippet)
        while let start = rest.range(of: SearchService.highlightStart) {
            output += AttributedString(String(rest[..<start.lowerBound]))
            rest = rest[start.upperBound...]
            guard let end = rest.range(of: SearchService.highlightEnd) else {
                break
            }
            var hit = AttributedString(String(rest[..<end.lowerBound]))
            hit.font = .caption.bold()
            hit.foregroundColor = .primary
            output += hit
            rest = rest[end.upperBound...]
        }
        return output + AttributedString(String(rest))
    }
}

struct MeetingRow: View {
    let meeting: Meeting
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(meeting.title)
                .lineLimit(1)
            HStack(spacing: 6) {
                Text(meeting.startedAt, format: .dateTime.hour().minute())
                    .foregroundStyle(.secondary)
                StatusBadge(badge: MeetingBadge(meeting.status))
                if meeting.status == .failed {
                    Button("Retry", action: retry)
                        .buttonStyle(.link)
                        .help(meeting.errorMessage ?? "Process this meeting again")
                }
            }
            .font(.caption)
        }
        .padding(.vertical, 2)
    }
}

/// Text plus a symbol, so the status never depends on colour alone.
struct StatusBadge: View {
    let badge: MeetingBadge

    var body: some View {
        if badge != .ready {
            Label(badge.title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(color)
        }
    }

    private var symbol: String {
        switch badge {
        case .recording:
            return "record.circle"
        case .processing:
            return "hourglass"
        case .failed:
            return "exclamationmark.triangle"
        case .ready:
            return "checkmark.circle"
        }
    }

    private var color: Color {
        switch badge {
        case .recording, .failed:
            return .red
        case .processing:
            return .orange
        case .ready:
            return .secondary
        }
    }
}

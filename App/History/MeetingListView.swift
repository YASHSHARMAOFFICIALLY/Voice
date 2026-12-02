import SwiftUI
import VoiceCore

/// The history sidebar: meetings grouped into Today, Yesterday, Previous 7 days and Earlier.
struct MeetingListView: View {
    @ObservedObject var model: HistoryViewModel

    var body: some View {
        List(selection: $model.selection) {
            ForEach(model.sections) { section in
                Section(section.group.title) {
                    ForEach(section.meetings) { meeting in
                        MeetingRow(meeting: meeting) {
                            model.retry(meeting)
                        }
                        .tag(meeting.id)
                    }
                }
            }
        }
        .overlay {
            if model.meetings.isEmpty {
                Text("Your meetings will appear here.")
                    .foregroundStyle(.secondary)
            }
        }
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

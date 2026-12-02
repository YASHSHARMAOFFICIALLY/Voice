import Foundation

/// The sidebar sections of the history list.
public enum MeetingGroup: String, CaseIterable, Sendable {
    case today
    case yesterday
    case previous7Days
    case earlier

    public var title: String {
        switch self {
        case .today:
            return "Today"
        case .yesterday:
            return "Yesterday"
        case .previous7Days:
            return "Previous 7 days"
        case .earlier:
            return "Earlier"
        }
    }

    /// The section for a meeting that started on `date`, by calendar days before `now`.
    public static func group(for date: Date, now: Date, calendar: Calendar = .current) -> MeetingGroup {
        let from = calendar.startOfDay(for: date)
        let to = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        switch days {
        case ...0:
            return .today
        case 1:
            return .yesterday
        case 2...7:
            return .previous7Days
        default:
            return .earlier
        }
    }
}

public struct MeetingSection: Equatable, Identifiable, Sendable {
    public let group: MeetingGroup
    public let meetings: [Meeting]

    public var id: String { group.rawValue }
}

/// The badge shown next to a meeting in the list.
public enum MeetingBadge: String, Sendable {
    case recording
    case processing
    case failed
    case ready

    public init(_ status: MeetingStatus) {
        switch status {
        case .recording:
            self = .recording
        case .interrupted, .transcribing, .summarizing:
            self = .processing
        case .failed:
            self = .failed
        case .ready:
            self = .ready
        }
    }

    public var title: String {
        switch self {
        case .recording:
            return "Recording"
        case .processing:
            return "Processing"
        case .failed:
            return "Failed"
        case .ready:
            return "Ready"
        }
    }
}

extension MeetingStore {
    /// Splits meetings into the sidebar sections, newest first, leaving out empty sections.
    public static func sections(
        _ meetings: [Meeting],
        now: Date,
        calendar: Calendar = .current
    ) -> [MeetingSection] {
        let sorted = meetings.sorted { $0.startedAt > $1.startedAt }
        let grouped = Dictionary(grouping: sorted) {
            MeetingGroup.group(for: $0.startedAt, now: now, calendar: calendar)
        }
        return MeetingGroup.allCases.compactMap { group in
            grouped[group].map { MeetingSection(group: group, meetings: $0) }
        }
    }
}

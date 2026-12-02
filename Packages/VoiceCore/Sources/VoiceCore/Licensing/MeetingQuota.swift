import Foundation

/// Counts the meetings started in the current calendar month, in the user's time zone.
public struct MeetingQuota: Sendable {
    private let calendar: Calendar
    private let now: @Sendable () -> Date

    public init(calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.calendar = calendar
        self.now = now
    }

    /// The first instant of the current month.
    public var monthStart: Date {
        let date = now()
        return calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    public func used(startDates: [Date]) -> Int {
        guard let month = calendar.dateInterval(of: .month, for: now()) else {
            return 0
        }
        // `DateInterval.contains` includes the end, which is the first instant of next month.
        return startDates.filter { $0 >= month.start && $0 < month.end }.count
    }

    /// Meetings in the store that started this month. Deleted meetings no longer count.
    public func used(in store: MeetingStore) throws -> Int {
        try used(startDates: store.list().map(\.startedAt))
    }

    public func remaining(used: Int) -> Int {
        max(0, FeatureGate.freeMeetingsPerMonth - used)
    }
}

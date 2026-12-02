import XCTest
@testable import VoiceCore

final class MeetingQuotaTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = kolkata
        return calendar
    }

    private let kolkata = TimeZone(identifier: "Asia/Kolkata") ?? .gmt

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso) ?? .distantPast
    }

    private func quota(now: Locked<Date>) -> MeetingQuota {
        MeetingQuota(calendar: calendar, now: { now.withLock { $0 } })
    }

    func testCountsOnlyThisMonth() {
        let now = Locked(date("2026-03-15T10:00:00+05:30"))
        let dates = [
            date("2026-02-28T23:00:00+05:30"),
            date("2026-03-01T00:00:00+05:30"),
            date("2026-03-14T09:00:00+05:30"),
            date("2026-04-01T00:00:00+05:30")
        ]
        XCTAssertEqual(quota(now: now).used(startDates: dates), 2)
    }

    func testMonthBoundaryUsesTheLocalTimeZone() {
        // 20:00 UTC on 31 March is already 1 April in Kolkata.
        let lateUTC = date("2026-03-31T20:00:00Z")
        let april = Locked(date("2026-04-02T10:00:00+05:30"))
        XCTAssertEqual(quota(now: april).used(startDates: [lateUTC]), 1)
        let march = Locked(date("2026-03-31T10:00:00+05:30"))
        XCTAssertEqual(quota(now: march).used(startDates: [lateUTC]), 0)
    }

    func testRolloverResetsTheCountWithAFakeClock() {
        let now = Locked(date("2026-01-31T23:59:00+05:30"))
        let quota = quota(now: now)
        let dates = (1...5).map { date("2026-01-0\($0)T10:00:00+05:30") }
        XCTAssertEqual(quota.used(startDates: dates), 5)
        XCTAssertFalse(FeatureGate.allows(
            .meetingRecording,
            tier: .free,
            usage: Usage(meetingsThisMonth: quota.used(startDates: dates))
        ))

        now.withLock { $0 = self.date("2026-02-01T00:00:01+05:30") }
        XCTAssertEqual(quota.used(startDates: dates), 0)
        XCTAssertEqual(quota.remaining(used: 0), 5)
        XCTAssertTrue(FeatureGate.allows(
            .meetingRecording,
            tier: .free,
            usage: Usage(meetingsThisMonth: quota.used(startDates: dates))
        ))
    }

    func testFifthAllowedSixthBlockedFromTheStore() throws {
        let store = MeetingStore(database: try AppDatabase.inMemory())
        let now = Locked(date("2026-03-15T10:00:00+05:30"))
        let quota = quota(now: now)
        try store.create(Meeting(id: "old", title: "Old", startedAt: date("2026-02-10T10:00:00+05:30")))
        for index in 1...4 {
            let start = date("2026-03-0\(index)T10:00:00+05:30")
            try store.create(Meeting(id: "m\(index)", title: "M", startedAt: start))
        }
        var usage = Usage(meetingsThisMonth: try quota.used(in: store))
        XCTAssertEqual(usage.meetingsThisMonth, 4)
        XCTAssertTrue(FeatureGate.allows(.meetingRecording, tier: .free, usage: usage))

        try store.create(Meeting(id: "m5", title: "M", startedAt: date("2026-03-15T09:00:00+05:30")))
        usage.meetingsThisMonth = try quota.used(in: store)
        XCTAssertEqual(quota.remaining(used: usage.meetingsThisMonth), 0)
        XCTAssertFalse(FeatureGate.allows(.meetingRecording, tier: .free, usage: usage))
    }
}

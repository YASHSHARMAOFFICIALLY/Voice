import XCTest
@testable import VoiceCore

final class MeetingGroupingTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .gmt
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12, minute: Int = 0) -> Date {
        let parts = DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)
        return calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0)
    }

    private var now: Date { date(20, 15) }

    private func meeting(_ id: String, _ start: Date, status: MeetingStatus = .ready) -> Meeting {
        Meeting(id: id, title: id, startedAt: start, status: status)
    }

    func testGroupsByCalendarDay() {
        let group = { MeetingGroup.group(for: $0, now: self.now, calendar: self.calendar) }
        XCTAssertEqual(group(date(20, 0, minute: 1)), .today)
        XCTAssertEqual(group(date(20, 23)), .today)
        XCTAssertEqual(group(date(19, 23, minute: 59)), .yesterday)
        XCTAssertEqual(group(date(19, 0)), .yesterday)
        XCTAssertEqual(group(date(18, 23)), .previous7Days)
        XCTAssertEqual(group(date(13, 0)), .previous7Days)
        XCTAssertEqual(group(date(12, 23)), .earlier)
        XCTAssertEqual(group(date(1)), .earlier)
        // A clock that moved backwards must not hide the meeting.
        XCTAssertEqual(group(date(21, 9)), .today)
    }

    func testSectionsAreOrderedNewestFirstAndEmptyOnesAreLeftOut() {
        let meetings = [
            meeting("old", date(2)),
            meeting("morning", date(20, 9)),
            meeting("week", date(15)),
            meeting("afternoon", date(20, 14))
        ]
        let sections = MeetingStore.sections(meetings, now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.group), [.today, .previous7Days, .earlier])
        XCTAssertEqual(sections.map { $0.meetings.map(\.id) }, [["afternoon", "morning"], ["week"], ["old"]])
        XCTAssertEqual(sections.map(\.group.title), ["Today", "Previous 7 days", "Earlier"])
        XCTAssertTrue(MeetingStore.sections([], now: now, calendar: calendar).isEmpty)
    }

    func testBadges() {
        XCTAssertEqual(MeetingBadge(.recording), .recording)
        XCTAssertEqual(MeetingBadge(.interrupted), .processing)
        XCTAssertEqual(MeetingBadge(.transcribing), .processing)
        XCTAssertEqual(MeetingBadge(.summarizing), .processing)
        XCTAssertEqual(MeetingBadge(.failed), .failed)
        XCTAssertEqual(MeetingBadge(.ready), .ready)
    }

    func testRetryMovesOnlyAFailedMeetingBackToTranscribing() throws {
        let store = MeetingStore(database: try AppDatabase.inMemory())
        try store.create(meeting("bad", now, status: .failed))
        try store.updateStatus("bad", to: .failed, errorMessage: "The model ran out of memory.")
        try store.create(meeting("good", now))
        XCTAssertTrue(try store.retry("bad"))
        XCTAssertEqual(try store.fetch("bad")?.status, .transcribing)
        XCTAssertNil(try store.fetch("bad")?.errorMessage)
        XCTAssertFalse(try store.retry("good"))
        XCTAssertEqual(try store.fetch("good")?.status, .ready)
        XCTAssertThrowsError(try store.retry("missing"))
    }

    func testObservationDeliversTheListAndLaterChanges() throws {
        let store = MeetingStore(database: try AppDatabase.inMemory())
        try store.create(meeting("first", date(19)))
        let initial = expectation(description: "initial list")
        let updated = expectation(description: "list after a change")
        let cancellable = store.observeList { meetings in
            if meetings.map(\.id) == ["first"] {
                initial.fulfill()
            } else if meetings.map(\.id) == ["second", "first"], meetings.first?.status == .transcribing {
                updated.fulfill()
            }
        }
        wait(for: [initial], timeout: 5)
        try store.create(meeting("second", date(20), status: .transcribing))
        wait(for: [updated], timeout: 5)
        cancellable.cancel()
    }
}

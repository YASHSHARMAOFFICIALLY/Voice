import XCTest
@testable import VoiceCore

final class ModifierHoldLogicTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)

    private func time(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    func testALoneHoldTriggersAndReleaseEnds() {
        var logic = ModifierHoldLogic()
        XCTAssertEqual(logic.handle(.modifierDown(at: start)), [.startTimer(0.15)])
        XCTAssertFalse(logic.isActive)
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.15))), [.begin])
        XCTAssertTrue(logic.isActive)
        XCTAssertEqual(logic.handle(.modifierUp(at: time(2))), [.end])
        XCTAssertFalse(logic.isActive)
    }

    func testOptionPlusLetterDoesNotTrigger() {
        var logic = ModifierHoldLogic()
        _ = logic.handle(.modifierDown(at: start))
        XCTAssertEqual(logic.handle(.otherKeyDown), [.cancelTimer])
        // Even a long hold after the letter must not start dictation.
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.15))), [])
        XCTAssertEqual(logic.handle(.otherKeyDown), [])
        XCTAssertEqual(logic.handle(.modifierUp(at: time(3))), [])
        XCTAssertFalse(logic.isActive)
        // The next lone hold works again.
        XCTAssertEqual(logic.handle(.modifierDown(at: time(4))), [.startTimer(0.15)])
        XCTAssertEqual(logic.handle(.timerFired(at: time(4.15))), [.begin])
    }

    func testATapUnder150msDoesNotTrigger() {
        var logic = ModifierHoldLogic()
        _ = logic.handle(.modifierDown(at: start))
        XCTAssertEqual(logic.handle(.modifierUp(at: time(0.149))), [.cancelTimer])
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.15))), [])
        XCTAssertFalse(logic.isActive)
    }

    func testAStaleTimerFromAnEarlierTapIsIgnored() {
        var logic = ModifierHoldLogic()
        _ = logic.handle(.modifierDown(at: start))
        _ = logic.handle(.modifierUp(at: time(0.05)))
        _ = logic.handle(.modifierDown(at: time(0.1)))
        // The first tap's timer fires 50 ms into the second hold.
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.15))), [])
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.25))), [.begin])
    }

    func testAnotherKeyDuringDictationCancelsIt() {
        var logic = ModifierHoldLogic()
        _ = logic.handle(.modifierDown(at: start))
        _ = logic.handle(.timerFired(at: time(0.15)))
        XCTAssertEqual(logic.handle(.otherKeyDown), [.cancel])
        XCTAssertFalse(logic.isActive)
        XCTAssertEqual(logic.handle(.modifierUp(at: time(1))), [])
    }

    func testEventsWhileIdleAreIgnored() {
        var logic = ModifierHoldLogic()
        XCTAssertEqual(logic.handle(.otherKeyDown), [])
        XCTAssertEqual(logic.handle(.modifierUp(at: start)), [])
        XCTAssertEqual(logic.handle(.timerFired(at: start)), [])
        XCTAssertEqual(logic, ModifierHoldLogic())
    }

    func testCustomDelay() {
        var logic = ModifierHoldLogic(holdDelay: 0.5)
        XCTAssertEqual(logic.handle(.modifierDown(at: start)), [.startTimer(0.5)])
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.2))), [])
        XCTAssertEqual(logic.handle(.timerFired(at: time(0.5))), [.begin])
    }
}

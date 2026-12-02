import XCTest
@testable import VoiceCore

final class DictationStateMachineTests: XCTestCase {
    private typealias Machine = DictationStateMachine
    private let start = Date(timeIntervalSince1970: 1000)

    private func time(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    /// A machine that is recording since `start`.
    private func recording(_ trigger: DictationTrigger = .hold) -> Machine {
        var machine = Machine(trigger: trigger)
        XCTAssertEqual(machine.handle(.keyDown(at: start)), [.startRecording])
        return machine
    }

    private func transcribing() -> Machine {
        var machine = recording()
        XCTAssertEqual(machine.handle(.keyUp(at: time(2))), [.stopAndTranscribe])
        return machine
    }

    func testHoldModeFullCycle() {
        var machine = Machine()
        XCTAssertEqual(machine.state, .idle)
        XCTAssertEqual(machine.handle(.keyDown(at: start)), [.startRecording])
        XCTAssertEqual(machine.state, .recording(since: start))
        XCTAssertTrue(machine.isRecording)
        XCTAssertEqual(machine.handle(.keyUp(at: time(2))), [.stopAndTranscribe])
        XCTAssertEqual(machine.state, .transcribing)
        XCTAssertEqual(machine.handle(.transcribed("hello there")), [.insert("hello there")])
        XCTAssertEqual(machine.state, .inserting)
        XCTAssertEqual(machine.handle(.inserted), [])
        XCTAssertEqual(machine.state, .idle)
    }

    func testRecordingsShorterThan300msAreDiscarded() {
        var machine = recording()
        XCTAssertEqual(machine.handle(.keyUp(at: time(0.299))), [.discardRecording])
        XCTAssertEqual(machine.state, .idle)

        machine = recording()
        XCTAssertEqual(machine.handle(.keyUp(at: time(0.301))), [.stopAndTranscribe])
        XCTAssertEqual(machine.state, .transcribing)
    }

    func testEscapeDuringRecordingCancels() {
        var machine = recording()
        XCTAssertEqual(machine.handle(.escape), [.discardRecording])
        XCTAssertEqual(machine.state, .idle)
        // The key is still held; releasing it does nothing.
        XCTAssertEqual(machine.handle(.keyUp(at: time(3))), [])
        XCTAssertEqual(machine.state, .idle)
    }

    func testEscapeDuringTranscribingCancelsAndALateResultIsIgnored() {
        var machine = transcribing()
        XCTAssertEqual(machine.handle(.escape), [.cancelTranscription])
        XCTAssertEqual(machine.state, .idle)
        XCTAssertEqual(machine.handle(.transcribed("late")), [])
        XCTAssertEqual(machine.state, .idle)
    }

    func testToggleMode() {
        var machine = recording(.toggle)
        XCTAssertEqual(machine.handle(.keyUp(at: time(0.1))), [])
        XCTAssertTrue(machine.isRecording)
        XCTAssertEqual(machine.handle(.keyDown(at: time(4))), [.stopAndTranscribe])
        XCTAssertEqual(machine.state, .transcribing)
        XCTAssertEqual(machine.handle(.keyUp(at: time(4.1))), [])
        XCTAssertEqual(machine.state, .transcribing)
    }

    func testToggleModeDiscardsAQuickDoublePress() {
        var machine = recording(.toggle)
        XCTAssertEqual(machine.handle(.keyDown(at: time(0.2))), [.discardRecording])
        XCTAssertEqual(machine.state, .idle)
    }

    func testHoldModeIgnoresARepeatedKeyDown() {
        var machine = recording()
        XCTAssertEqual(machine.handle(.keyDown(at: time(1))), [])
        XCTAssertEqual(machine.state, .recording(since: start))
    }

    func testRecordingStopsAfterFiveMinutes() {
        for trigger in DictationTrigger.allCases {
            var machine = recording(trigger)
            XCTAssertEqual(machine.handle(.tick(at: time(299.9))), [])
            XCTAssertTrue(machine.isRecording)
            XCTAssertEqual(machine.handle(.tick(at: time(300))), [.stopAndTranscribe])
            XCTAssertEqual(machine.state, .transcribing)
            // The key release that follows must not start anything.
            XCTAssertEqual(machine.handle(.keyUp(at: time(301))), [])
            XCTAssertEqual(machine.state, .transcribing)
        }
    }

    func testKeyPressesWhileTranscribingAndInsertingAreIgnored() {
        var machine = transcribing()
        XCTAssertEqual(machine.handle(.keyDown(at: time(3))), [])
        XCTAssertEqual(machine.handle(.keyUp(at: time(4))), [])
        XCTAssertEqual(machine.state, .transcribing)
        XCTAssertEqual(machine.handle(.transcribed("text")), [.insert("text")])
        XCTAssertEqual(machine.handle(.keyDown(at: time(5))), [])
        XCTAssertEqual(machine.handle(.escape), [])
        XCTAssertEqual(machine.state, .inserting)
    }

    func testEmptyTranscriptionGoesBackToIdle() {
        var machine = transcribing()
        XCTAssertEqual(machine.handle(.transcribed("  \n")), [])
        XCTAssertEqual(machine.state, .idle)
    }

    func testFailuresEnterTheErrorState() {
        var machine = recording()
        let effects = machine.handle(.failed("No microphone"))
        XCTAssertEqual(effects, [.discardRecording, .showError("No microphone")])
        XCTAssertEqual(machine.state, .error("No microphone"))

        machine = transcribing()
        XCTAssertEqual(machine.handle(.failed("Model missing")), [.showError("Model missing")])
        XCTAssertEqual(machine.state, .error("Model missing"))

        machine = transcribing()
        _ = machine.handle(.transcribed("text"))
        XCTAssertEqual(machine.handle(.failed("Secure field")), [.showError("Secure field")])
        XCTAssertEqual(machine.state, .error("Secure field"))
    }

    func testErrorIsLeftByEscapeOrANewRecording() {
        var machine = transcribing()
        _ = machine.handle(.failed("Model missing"))
        XCTAssertEqual(machine.handle(.escape), [])
        XCTAssertEqual(machine.state, .idle)

        machine = transcribing()
        _ = machine.handle(.failed("Model missing"))
        XCTAssertEqual(machine.handle(.keyDown(at: time(9))), [.startRecording])
        XCTAssertEqual(machine.state, .recording(since: time(9)))
    }

    func testIdleIgnoresEverythingButKeyDown() {
        var machine = Machine()
        let events: [Machine.Event] = [
            .keyUp(at: start), .escape, .tick(at: start), .transcribed("x"), .inserted, .failed("x")
        ]
        for event in events {
            XCTAssertEqual(machine.handle(event), [])
            XCTAssertEqual(machine.state, .idle)
        }
    }
}

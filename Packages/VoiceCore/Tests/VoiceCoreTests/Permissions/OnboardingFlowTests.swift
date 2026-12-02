import XCTest
@testable import VoiceCore

final class OnboardingFlowTests: XCTestCase {
    private let none: OnboardingFlow.Statuses = [
        .microphone: .notDetermined, .screenRecording: .notDetermined, .accessibility: .notDetermined
    ]
    private let all: OnboardingFlow.Statuses = [
        .microphone: .granted, .screenRecording: .granted, .accessibility: .granted
    ]

    func testAllGrantedGoesStraightToDone() {
        var flow = OnboardingFlow()
        XCTAssertEqual(flow.step, .welcome)
        flow.next(statuses: all)
        XCTAssertEqual(flow.step, .done)
        XCTAssertTrue(flow.isDone)
    }

    func testNoneGrantedVisitsEveryStepInOrder() {
        var flow = OnboardingFlow()
        var statuses = none
        flow.next(statuses: statuses)
        XCTAssertEqual(flow.step, .microphone)
        statuses[.microphone] = .granted
        flow.next(statuses: statuses)
        XCTAssertEqual(flow.step, .screenRecording)
        statuses[.screenRecording] = .granted
        flow.next(statuses: statuses)
        XCTAssertEqual(flow.step, .accessibility)
        statuses[.accessibility] = .granted
        flow.next(statuses: statuses)
        XCTAssertEqual(flow.step, .done)
    }

    func testMicrophoneIsRequired() {
        var flow = OnboardingFlow(step: .microphone)
        XCTAssertFalse(flow.canAdvance(statuses: none))
        flow.next(statuses: none)
        XCTAssertEqual(flow.step, .microphone)
        flow.skip(statuses: none)
        XCTAssertEqual(flow.step, .microphone)
        var denied = none
        denied[.microphone] = .denied
        flow.next(statuses: denied)
        XCTAssertEqual(flow.step, .microphone)
    }

    func testSkipPaths() {
        var statuses = none
        statuses[.microphone] = .granted
        var flow = OnboardingFlow(step: .screenRecording)
        flow.skip(statuses: statuses)
        XCTAssertEqual(flow.step, .accessibility)
        flow.skip(statuses: statuses)
        XCTAssertEqual(flow.step, .done)
    }

    func testNextOnSkippableStepAdvancesWithoutGrant() {
        var statuses = none
        statuses[.microphone] = .granted
        var flow = OnboardingFlow(step: .screenRecording)
        flow.next(statuses: statuses)
        XCTAssertEqual(flow.step, .accessibility)
    }

    func testAlreadyGrantedStepsAreSkipped() {
        var statuses = none
        statuses[.screenRecording] = .granted
        var flow = OnboardingFlow(step: .microphone)
        statuses[.microphone] = .granted
        flow.next(statuses: statuses)
        XCTAssertEqual(flow.step, .accessibility)
    }

    func testDoneStateIsTerminal() {
        var flow = OnboardingFlow(step: .done)
        XCTAssertFalse(flow.canAdvance(statuses: all))
        flow.next(statuses: none)
        flow.skip(statuses: none)
        XCTAssertEqual(flow.step, .done)
    }

    func testResumingStartsAtFirstPendingStep() {
        var statuses = none
        statuses[.microphone] = .granted
        statuses[.screenRecording] = .granted
        XCTAssertEqual(OnboardingFlow.resuming(statuses: statuses).step, .accessibility)
        XCTAssertEqual(OnboardingFlow.resuming(statuses: none).step, .microphone)
        XCTAssertEqual(OnboardingFlow.resuming(statuses: all).step, .done)
    }

    func testModelStepComesLastAndBlocksUntilTheModelIsReady() {
        var flow = OnboardingFlow()
        flow.next(statuses: all, modelReady: false)
        XCTAssertEqual(flow.step, .model)
        XCTAssertFalse(flow.step.isSkippable)
        XCTAssertFalse(flow.canAdvance(statuses: all, modelReady: false))
        flow.next(statuses: all, modelReady: false)
        XCTAssertEqual(flow.step, .model)
        flow.skip(statuses: all, modelReady: false)
        XCTAssertEqual(flow.step, .model)
        XCTAssertTrue(flow.canAdvance(statuses: all, modelReady: true))
        flow.next(statuses: all, modelReady: true)
        XCTAssertEqual(flow.step, .done)
    }

    func testModelStepFollowsSkippedPermissions() {
        var statuses = none
        statuses[.microphone] = .granted
        var flow = OnboardingFlow(step: .microphone)
        flow.next(statuses: statuses, modelReady: false)
        XCTAssertEqual(flow.step, .screenRecording)
        flow.skip(statuses: statuses, modelReady: false)
        XCTAssertEqual(flow.step, .accessibility)
        flow.skip(statuses: statuses, modelReady: false)
        XCTAssertEqual(flow.step, .model)
    }

    func testModelStepIsSkippedWhenAlreadyDownloaded() {
        var flow = OnboardingFlow(step: .accessibility)
        flow.skip(statuses: none, modelReady: true)
        XCTAssertEqual(flow.step, .done)
    }

    func testResumingLandsOnTheModelStepWhenOnlyTheModelIsMissing() {
        XCTAssertEqual(OnboardingFlow.resuming(statuses: all, modelReady: false).step, .model)
        XCTAssertEqual(OnboardingFlow.resuming(statuses: all, modelReady: true).step, .done)
    }

    func testNotesModelStepIsOptionalAndFollowsTheSpeechModel() {
        var flow = OnboardingFlow(step: .model)
        flow.next(statuses: all, modelReady: true, notesModelReady: false)
        XCTAssertEqual(flow.step, .notesModel)
        XCTAssertTrue(flow.step.isSkippable)
        XCTAssertTrue(flow.canAdvance(statuses: all))
        flow.skip(statuses: all, modelReady: true, notesModelReady: false)
        XCTAssertEqual(flow.step, .done)
    }

    func testNotesModelStepIsLeftOutWhenAlreadyDownloaded() {
        var flow = OnboardingFlow(step: .model)
        flow.next(statuses: all, modelReady: true, notesModelReady: true)
        XCTAssertEqual(flow.step, .done)
        XCTAssertEqual(
            OnboardingFlow.resuming(statuses: all, modelReady: true, notesModelReady: false).step,
            .notesModel
        )
    }
}

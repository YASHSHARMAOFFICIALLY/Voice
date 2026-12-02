import XCTest
@testable import VoiceCore

final class CallPromptPolicyTests: XCTestCase {
    private let zoom = KnownApp(bundleID: "us.zoom.xos", displayName: "Zoom")
    private let slack = KnownApp(bundleID: "com.tinyspeck.slackmacgap", displayName: "Slack")

    private func action(
        _ event: CallEvent,
        recording: Bool = false,
        active: [KnownApp] = [],
        prompted: KnownApp? = nil,
        settings: CallPromptSettings = CallPromptSettings()
    ) -> CallPromptAction {
        CallPromptPolicy.action(
            for: event,
            isRecording: recording,
            activeCalls: active,
            promptedApp: prompted,
            settings: settings
        )
    }

    func testCallStartOnlyEverPrompts() {
        XCTAssertEqual(action(.callStarted(zoom), active: [zoom]), .prompt(zoom))
        XCTAssertEqual(action(.callStarted(zoom), recording: true, active: [zoom]), .none)
        XCTAssertEqual(action(.callStarted(slack), active: [zoom, slack], prompted: zoom), .none)
        let off = CallPromptSettings(promptOnCall: false)
        XCTAssertEqual(action(.callStarted(zoom), active: [zoom], settings: off), .none)
    }

    func testCallEndStopsARecordingWhenNoCallIsLeft() {
        XCTAssertEqual(action(.callEnded(zoom), recording: true), .stopRecording)
        XCTAssertEqual(action(.callEnded(zoom), recording: true, active: [slack]), .none)
        let off = CallPromptSettings(autoStop: false)
        XCTAssertEqual(action(.callEnded(zoom), recording: true, settings: off), .none)
    }

    func testCallEndWhileIdleRemovesItsPrompt() {
        XCTAssertEqual(action(.callEnded(zoom), prompted: zoom), .dismissPrompt)
        XCTAssertEqual(action(.callEnded(zoom), prompted: slack), .none)
        XCTAssertEqual(action(.callEnded(zoom)), .none)
    }

    func testSettingsDefaultToOn() {
        let name = "voice-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        let allOn = CallPromptSettings(promptOnCall: true, autoStop: true)
        XCTAssertEqual(CallPromptSettings(defaults: defaults), allOn)
        defaults.set(false, forKey: "promptOnCallDetected")
        defaults.set(false, forKey: "autoStopWhenCallEnds")
        let allOff = CallPromptSettings(promptOnCall: false, autoStop: false)
        XCTAssertEqual(CallPromptSettings(defaults: defaults), allOff)
        defaults.removePersistentDomain(forName: name)
    }

    func testADisabledAppIsNeverPrompted() throws {
        let noZoom = CallPromptSettings(disabledApps: [zoom.bundleID])
        XCTAssertEqual(action(.callStarted(zoom), active: [zoom], settings: noZoom), .none)
        XCTAssertEqual(action(.callStarted(slack), active: [slack], settings: noZoom), .prompt(slack))
        // Auto-stop still works for a recording the user started by hand during a Zoom call.
        XCTAssertEqual(action(.callEnded(zoom), recording: true, settings: noZoom), .stopRecording)

        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(CallPromptSettings(defaults: defaults).disabledApps, [])
        defaults.set([zoom.bundleID], forKey: SettingsKeys.disabledCallApps)
        XCTAssertEqual(CallPromptSettings(defaults: defaults).disabledApps, [zoom.bundleID])
    }

    func testEveryBrowserIncludingWebKitHelpersCanBeDisabled() {
        let browsers = Set(KnownApps.all.filter(\.isBrowser).map(\.bundleID))
        let webKit = KnownApps.app(for: "com.apple.WebKit.GPU")
        XCTAssertNotNil(webKit)
        XCTAssertTrue(browsers.contains(webKit?.bundleID ?? ""))
    }
}

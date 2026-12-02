import XCTest
@testable import VoiceCore

final class FakeProbe: PermissionsProbe, @unchecked Sendable {
    var mic: MicrophoneAuthorization = .notDetermined
    var screen = false
    var accessibility = false
    var micAfterRequest: MicrophoneAuthorization = .authorized
    var requests: [Permission] = []

    func microphoneAuthorization() -> MicrophoneAuthorization { mic }
    func screenCapturePreflight() -> Bool { screen }
    func accessibilityTrusted() -> Bool { accessibility }

    func requestMicrophone() async -> Bool {
        requests.append(.microphone)
        mic = micAfterRequest
        return mic == .authorized
    }

    func requestScreenCapture() -> Bool {
        requests.append(.screenRecording)
        return screen
    }

    func requestAccessibility() -> Bool {
        requests.append(.accessibility)
        return accessibility
    }
}

final class RequestedLog: @unchecked Sendable {
    var requested: Set<Permission> = []
}

final class PermissionsServiceTests: XCTestCase {
    private var probe = FakeProbe()
    private var log = RequestedLog()

    override func setUp() {
        probe = FakeProbe()
        log = RequestedLog()
    }

    private func makeService() -> PermissionsService {
        let log = self.log
        return PermissionsService(
            probe: probe,
            hasRequested: { log.requested.contains($0) },
            markRequested: { log.requested.insert($0) }
        )
    }

    func testMicrophoneMapping() {
        let service = makeService()
        let cases: [(MicrophoneAuthorization, PermissionStatus)] = [
            (.authorized, .granted),
            (.denied, .denied),
            (.restricted, .denied),
            (.notDetermined, .notDetermined)
        ]
        for (raw, expected) in cases {
            probe.mic = raw
            XCTAssertEqual(service.status(.microphone), expected)
        }
    }

    func testScreenRecordingMapping() {
        let service = makeService()
        XCTAssertEqual(service.status(.screenRecording), .notDetermined)
        log.requested.insert(.screenRecording)
        XCTAssertEqual(service.status(.screenRecording), .denied)
        probe.screen = true
        XCTAssertEqual(service.status(.screenRecording), .granted)
    }

    func testAccessibilityMapping() {
        let service = makeService()
        XCTAssertEqual(service.status(.accessibility), .notDetermined)
        log.requested.insert(.accessibility)
        XCTAssertEqual(service.status(.accessibility), .denied)
        probe.accessibility = true
        XCTAssertEqual(service.status(.accessibility), .granted)
    }

    func testRequestCallsProbeAndReturnsNewStatus() async {
        let service = makeService()
        let mic = await service.request(.microphone)
        XCTAssertEqual(mic, .granted)
        let screen = await service.request(.screenRecording)
        XCTAssertEqual(screen, .denied)
        let accessibility = await service.request(.accessibility)
        XCTAssertEqual(accessibility, .denied)
        XCTAssertEqual(probe.requests, [.microphone, .screenRecording, .accessibility])
    }

    func testStatusesCoversEveryPermission() {
        probe.mic = .authorized
        let statuses = makeService().statuses()
        XCTAssertEqual(statuses.count, Permission.allCases.count)
        XCTAssertEqual(statuses[.microphone], .granted)
    }

    func testSettingsURLs() {
        let service = makeService()
        let base = "x-apple.systempreferences:com.apple.preference.security?"
        XCTAssertEqual(service.settingsURL(.microphone).absoluteString, base + "Privacy_Microphone")
        XCTAssertEqual(service.settingsURL(.screenRecording).absoluteString, base + "Privacy_ScreenCapture")
        XCTAssertEqual(service.settingsURL(.accessibility).absoluteString, base + "Privacy_Accessibility")
    }
}

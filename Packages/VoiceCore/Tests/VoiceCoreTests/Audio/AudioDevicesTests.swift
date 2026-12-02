import XCTest
@testable import VoiceCore

final class AudioDevicesTests: XCTestCase {
    private let devices = [
        AudioInputDevice(deviceID: 10, uid: "builtin", name: "MacBook Microphone"),
        AudioInputDevice(deviceID: 20, uid: "usb", name: "USB Mic")
    ]

    func testNoChoiceMeansTheSystemDefault() {
        XCTAssertNil(AudioDevices.selected(uid: nil, among: devices))
        XCTAssertNil(AudioDevices.selected(uid: "", among: devices))
    }

    func testTheChosenDeviceIsFoundByUID() {
        XCTAssertEqual(AudioDevices.selected(uid: "usb", among: devices)?.deviceID, 20)
    }

    func testAnUnpluggedChoiceFallsBackToTheDefault() {
        XCTAssertNil(AudioDevices.selected(uid: "gone", among: devices))
    }

    func testListingDevicesDoesNotCrashAndHasUniqueIDs() {
        // CI machines may have no input device at all.
        let found = AudioDevices.inputDevices()
        XCTAssertEqual(Set(found.map(\.uid)).count, found.count)
        XCTAssertTrue(found.allSatisfy { !$0.name.isEmpty })
    }
}

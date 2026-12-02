import XCTest
@testable import VoiceCore

final class PowerPolicyTests: XCTestCase {
    private let thermalStates: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]

    /// The expected decision, written out independently of the implementation's order of checks.
    private func expected(
        battery: Bool,
        lowPower: Bool,
        thermal: ProcessInfo.ThermalState,
        liveOnBattery: Bool
    ) -> LiveTranscriptionDecision {
        let isHot = thermal == .serious || thermal == .critical
        let batteryBlocks = battery && !liveOnBattery
        return isHot || lowPower || batteryBlocks ? .deferUntilMeetingEnds : .runNow
    }

    func testEveryCombination() {
        var checked = 0
        for battery in [false, true] {
            for lowPower in [false, true] {
                for thermal in thermalStates {
                    for liveOnBattery in [false, true] {
                        let state = PowerState(
                            isOnBattery: battery,
                            isLowPowerMode: lowPower,
                            thermalState: thermal
                        )
                        XCTAssertEqual(
                            PowerPolicy.liveTranscription(state, liveOnBattery: liveOnBattery),
                            expected(
                                battery: battery,
                                lowPower: lowPower,
                                thermal: thermal,
                                liveOnBattery: liveOnBattery
                            ),
                            "battery \(battery) lowPower \(lowPower) thermal \(thermal.rawValue) "
                                + "setting \(liveOnBattery)"
                        )
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, 32)
    }

    func testSeriousAndCriticalThermalStatesAlwaysDefer() {
        for thermal in [ProcessInfo.ThermalState.serious, .critical] {
            for battery in [false, true] {
                for lowPower in [false, true] {
                    for liveOnBattery in [false, true] {
                        let state = PowerState(
                            isOnBattery: battery,
                            isLowPowerMode: lowPower,
                            thermalState: thermal
                        )
                        XCTAssertEqual(
                            PowerPolicy.liveTranscription(state, liveOnBattery: liveOnBattery),
                            .deferUntilMeetingEnds
                        )
                    }
                }
            }
        }
    }

    func testTheNamedCases() {
        let onAC = PowerState(isOnBattery: false)
        let onBattery = PowerState(isOnBattery: true)
        XCTAssertEqual(PowerPolicy.liveTranscription(onAC, liveOnBattery: true), .runNow)
        XCTAssertEqual(PowerPolicy.liveTranscription(onAC, liveOnBattery: false), .runNow)
        XCTAssertEqual(PowerPolicy.liveTranscription(onBattery, liveOnBattery: true), .runNow)
        let batteryOff = PowerPolicy.liveTranscription(onBattery, liveOnBattery: false)
        XCTAssertEqual(batteryOff, .deferUntilMeetingEnds)

        let lowPowerOnAC = PowerState(isOnBattery: false, isLowPowerMode: true)
        let lowPower = PowerPolicy.liveTranscription(lowPowerOnAC, liveOnBattery: true)
        XCTAssertEqual(lowPower, .deferUntilMeetingEnds)

        let warm = PowerState(isOnBattery: true, thermalState: .fair)
        XCTAssertEqual(PowerPolicy.liveTranscription(warm, liveOnBattery: true), .runNow)
    }

    func testTheSettingDefaultsToOn() throws {
        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        // Whatever this machine's power state, reading it and deciding must not crash.
        _ = PowerPolicy.liveTranscriptionNow(defaults)
        _ = PowerState.current
        XCTAssertNil(defaults.object(forKey: SettingsKeys.transcribeLiveOnBattery))
    }
}

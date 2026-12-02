import Foundation
import IOKit.ps

/// Time that tests can control.
public protocol SleepClock: Sendable {
    /// Returns after `seconds`, or throws `CancellationError` when the task is cancelled first.
    func sleep(seconds: TimeInterval) async throws
}

public struct SystemClock: SleepClock {
    public init() {}

    public func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(max(0, seconds)))
    }
}

public enum PowerSource {
    /// True on AC power, and on a Mac with no battery.
    public static var isOnACPower: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
            return true
        }
        return (type as String) != kIOPMBatteryPowerKey
    }
}

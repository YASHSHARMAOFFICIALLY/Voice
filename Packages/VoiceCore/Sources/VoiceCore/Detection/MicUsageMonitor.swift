import AppKit
import CoreAudio
import Foundation

/// Tells which apps are using an audio input right now.
public protocol MicUsageSource: Sendable {
    /// Bundle IDs of the processes currently reading audio input.
    func bundleIDsUsingInput() -> Set<String>
}

/// Reads microphone use from CoreAudio's process list. Only bundle IDs are read; no audio.
public struct CoreAudioMicUsageSource: MicUsageSource {
    private let frontmostBundleID: @Sendable () -> String?

    /// `frontmostBundleID` is only used when CoreAudio cannot list processes.
    public init(
        frontmostBundleID: @escaping @Sendable () -> String? = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
    ) {
        self.frontmostBundleID = frontmostBundleID
    }

    public func bundleIDsUsingInput() -> Set<String> {
        guard let processes = Self.processObjects() else {
            return fallback()
        }
        var bundleIDs: Set<String> = []
        for process in processes where Self.isRunningInput(process) {
            if let bundleID = Self.bundleID(of: process), !bundleID.isEmpty {
                bundleIDs.insert(bundleID)
            }
        }
        return bundleIDs
    }

    /// Without a process list the best guess is: the default input is in use, so the frontmost app
    /// is probably the one using it.
    private func fallback() -> Set<String> {
        guard Self.isDefaultInputRunning(), let bundleID = frontmostBundleID() else {
            return []
        }
        return [bundleID]
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    /// Nil when this macOS version does not expose the process list.
    static func processObjects() -> [AudioObjectID]? {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectHasProperty(system, &address) else {
            return nil
        }
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else {
            return nil
        }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !objects.isEmpty else {
            return []
        }
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else {
            return nil
        }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func isRunningInput(_ process: AudioObjectID) -> Bool {
        var address = address(kAudioProcessPropertyIsRunningInput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value)
        return status == noErr && value != 0
    }

    static func bundleID(of process: AudioObjectID) -> String? {
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(process, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else {
            return nil
        }
        return value.takeRetainedValue() as String
    }

    static func isDefaultInputRunning() -> Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var deviceAddress = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard
            AudioObjectGetPropertyData(system, &deviceAddress, 0, nil, &size, &device) == noErr,
            device != kAudioObjectUnknown
        else {
            return false
        }
        var runningAddress = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &runningAddress, 0, nil, &size, &running)
        return status == noErr && running != 0
    }
}

/// Polls a `MicUsageSource` and reports the set of other apps using the microphone.
public final class MicUsageMonitor: @unchecked Sendable {
    public static let defaultInterval: TimeInterval = 2

    private let source: MicUsageSource
    private let ownBundleID: String?
    private let interval: TimeInterval
    private let queue = DispatchQueue(label: "voice.mic-usage-monitor", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var last: Set<String> = []
    private var handler: (@Sendable (Set<String>, Date) -> Void)?

    public init(
        source: MicUsageSource = CoreAudioMicUsageSource(),
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        interval: TimeInterval = MicUsageMonitor.defaultInterval
    ) {
        self.source = source
        self.ownBundleID = ownBundleID
        self.interval = interval
    }

    /// Bundle IDs using the microphone now, without this app.
    public func current() -> Set<String> {
        var bundleIDs = source.bundleIDsUsingInput()
        if let ownBundleID {
            bundleIDs.remove(ownBundleID)
        }
        return bundleIDs
    }

    /// Calls `onSample` on every poll, on a background queue, with the current set and the time.
    /// A call detector needs every sample, not only the changes, to measure how long use lasts.
    public func start(onSample: @escaping @Sendable (Set<String>, Date) -> Void) {
        queue.async {
            self.timer?.cancel()
            self.handler = onSample
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: self.interval, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in
                self?.poll()
            }
            self.timer = timer
            timer.resume()
        }
    }

    public func stop() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.handler = nil
            self.last = []
        }
    }

    /// One poll. Logs when the set changes. Internal so tests can drive it without a timer.
    func poll(now: Date = Date()) {
        let bundleIDs = current()
        if bundleIDs != last {
            last = bundleIDs
            let list = bundleIDs.sorted().joined(separator: ", ")
            Log.app.notice("Mic in use by: \(list.isEmpty ? "nobody" : list, privacy: .public)")
        }
        handler?(bundleIDs, now)
    }
}

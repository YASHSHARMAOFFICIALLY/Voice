import AVFoundation
import CoreAudio

public struct AudioInputDevice: Equatable, Hashable, Identifiable, Sendable {
    public let deviceID: AudioDeviceID
    public let uid: String
    public let name: String

    public var id: String { uid }

    public init(deviceID: AudioDeviceID, uid: String, name: String) {
        self.deviceID = deviceID
        self.uid = uid
        self.name = name
    }
}

/// The Mac's microphones, and the user's choice among them.
public enum AudioDevices {
    /// Every device with at least one input channel.
    public static func inputDevices() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids.compactMap { id in
            guard inputChannelCount(id) > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else {
                return nil
            }
            return AudioInputDevice(deviceID: id, uid: uid, name: name)
        }
    }

    /// The device the user picked, when it is connected. Nil means the system default.
    public static func selected(
        uid: String? = UserDefaults.standard.string(forKey: SettingsKeys.inputDeviceUID),
        among devices: [AudioInputDevice] = inputDevices()
    ) -> AudioInputDevice? {
        guard let uid, !uid.isEmpty else {
            return nil
        }
        return devices.first { $0.uid == uid }
    }

    /// Points the engine's input node at the user's device. With no choice, or when that device is
    /// unplugged, the engine keeps the system default. Call before reading the input format.
    @discardableResult
    public static func applySelection(to engine: AVAudioEngine) -> Bool {
        guard let device = selected(), let unit = engine.inputNode.audioUnit else {
            return false
        }
        var deviceID = device.deviceID
        let status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        if status != noErr {
            Log.audio.error("Could not select the input device: \(status)")
        }
        return status == noErr
    }

    private static func inputChannelCount(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else {
            return nil
        }
        return value?.takeRetainedValue() as String?
    }
}

import AVFoundation
import ApplicationServices
import CoreGraphics
import Foundation

public enum Permission: String, CaseIterable, Sendable {
    case microphone
    case screenRecording
    case accessibility
}

public enum PermissionStatus: String, Sendable {
    case granted
    case denied
    case notDetermined
}

/// The raw microphone authorization states, mirrored so tests do not need AVFoundation.
public enum MicrophoneAuthorization: Sendable {
    case authorized
    case denied
    case restricted
    case notDetermined
}

/// The system calls behind `PermissionsService`, so the mapping logic can be tested with a fake.
public protocol PermissionsProbe: Sendable {
    func microphoneAuthorization() -> MicrophoneAuthorization
    func screenCapturePreflight() -> Bool
    func accessibilityTrusted() -> Bool
    func requestMicrophone() async -> Bool
    func requestScreenCapture() -> Bool
    func requestAccessibility() -> Bool
}

public struct PermissionsService: Sendable {
    private let probe: PermissionsProbe
    private let hasRequested: @Sendable (Permission) -> Bool
    private let markRequested: @Sendable (Permission) -> Void

    /// `hasRequested` and `markRequested` remember which prompts were shown. macOS cannot tell
    /// "never asked" from "denied" for screen recording and accessibility, so we track it ourselves.
    public init(
        probe: PermissionsProbe = SystemPermissionsProbe(),
        hasRequested: @escaping @Sendable (Permission) -> Bool = PermissionsService.defaultsHasRequested,
        markRequested: @escaping @Sendable (Permission) -> Void = PermissionsService.defaultsMarkRequested
    ) {
        self.probe = probe
        self.hasRequested = hasRequested
        self.markRequested = markRequested
    }

    public func status(_ permission: Permission) -> PermissionStatus {
        switch permission {
        case .microphone:
            return microphoneStatus()
        case .screenRecording:
            return booleanStatus(granted: probe.screenCapturePreflight(), permission: permission)
        case .accessibility:
            return booleanStatus(granted: probe.accessibilityTrusted(), permission: permission)
        }
    }

    public func statuses() -> [Permission: PermissionStatus] {
        var result: [Permission: PermissionStatus] = [:]
        for permission in Permission.allCases {
            result[permission] = status(permission)
        }
        return result
    }

    /// Shows the system prompt where one exists and returns the status afterwards.
    @discardableResult
    public func request(_ permission: Permission) async -> PermissionStatus {
        markRequested(permission)
        switch permission {
        case .microphone:
            _ = await probe.requestMicrophone()
        case .screenRecording:
            _ = probe.requestScreenCapture()
        case .accessibility:
            _ = probe.requestAccessibility()
        }
        return status(permission)
    }

    public func settingsURL(_ permission: Permission) -> URL {
        let base = "x-apple.systempreferences:com.apple.preference.security?"
        guard let url = URL(string: base + Self.settingsAnchor(permission)) else {
            preconditionFailure("Invalid settings URL for \(permission)")
        }
        return url
    }

    static func settingsAnchor(_ permission: Permission) -> String {
        switch permission {
        case .microphone:
            return "Privacy_Microphone"
        case .screenRecording:
            return "Privacy_ScreenCapture"
        case .accessibility:
            return "Privacy_Accessibility"
        }
    }

    private func microphoneStatus() -> PermissionStatus {
        switch probe.microphoneAuthorization() {
        case .authorized:
            return .granted
        case .denied, .restricted:
            return .denied
        case .notDetermined:
            return .notDetermined
        }
    }

    private func booleanStatus(granted: Bool, permission: Permission) -> PermissionStatus {
        if granted {
            return .granted
        }
        return hasRequested(permission) ? .denied : .notDetermined
    }
}

extension PermissionsService {
    static func requestedKey(_ permission: Permission) -> String {
        "permissionRequested.\(permission.rawValue)"
    }

    public static let defaultsHasRequested: @Sendable (Permission) -> Bool = { permission in
        UserDefaults.standard.bool(forKey: requestedKey(permission))
    }

    public static let defaultsMarkRequested: @Sendable (Permission) -> Void = { permission in
        UserDefaults.standard.set(true, forKey: requestedKey(permission))
    }
}

public struct SystemPermissionsProbe: PermissionsProbe {
    public init() {}

    public func microphoneAuthorization() -> MicrophoneAuthorization {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    public func screenCapturePreflight() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public func accessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    public func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func requestScreenCapture() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func requestAccessibility() -> Bool {
        let promptKey = "AXTrustedCheckOptionPrompt"
        return AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
    }
}

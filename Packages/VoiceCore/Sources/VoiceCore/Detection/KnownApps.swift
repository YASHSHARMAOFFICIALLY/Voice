import Foundation

/// An app that is known to hold calls.
public struct KnownApp: Equatable, Hashable, Sendable {
    public var bundleID: String
    /// What the user sees, for example "Zoom" or "Browser call".
    public var displayName: String
    public var isBrowser: Bool

    public init(bundleID: String, displayName: String, isBrowser: Bool = false) {
        self.bundleID = bundleID
        self.displayName = displayName
        self.isBrowser = isBrowser
    }
}

public enum KnownApps {
    public static let browserDisplayName = "Browser call"

    private static let callApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams": "Microsoft Teams",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.cisco.webexmeetingsapp": "Webex",
        "Cisco-Systems.Spark": "Webex",
        "com.webex.meetingmanager": "Webex",
        "com.apple.FaceTime": "FaceTime",
        "com.hnc.Discord": "Discord"
    ]

    private static let browsers: Set<String> = [
        "com.google.Chrome",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "com.brave.Browser"
    ]

    /// Suffixes of the helper processes that hold the microphone for their parent app.
    private static let helperSuffixes = [
        ".helper.renderer", ".helper.plugin", ".helper.gpu", ".helper", ".WebKit.GPU", ".WebContent"
    ]

    public static var all: [KnownApp] {
        let apps = callApps.map { KnownApp(bundleID: $0.key, displayName: $0.value) }
        let browserApps = browsers.map {
            KnownApp(bundleID: $0, displayName: browserDisplayName, isBrowser: true)
        }
        return (apps + browserApps).sorted { $0.bundleID < $1.bundleID }
    }

    /// The known app for a bundle ID, or nil. Helper processes map to their parent app, for example
    /// `com.google.Chrome.helper` to Chrome. Safari captures through `com.apple.WebKit.GPU`.
    public static func app(for bundleID: String) -> KnownApp? {
        if bundleID.hasPrefix("com.apple.WebKit") {
            return KnownApp(bundleID: "com.apple.Safari", displayName: browserDisplayName, isBrowser: true)
        }
        var candidates = [bundleID]
        for suffix in helperSuffixes where bundleID.lowercased().hasSuffix(suffix.lowercased()) {
            candidates.append(String(bundleID.dropLast(suffix.count)))
        }
        for candidate in candidates {
            let callApp = callApps.first { $0.key.caseInsensitiveCompare(candidate) == .orderedSame }
            if let callApp {
                return KnownApp(bundleID: callApp.key, displayName: callApp.value)
            }
            if let browser = browsers.first(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
                return KnownApp(bundleID: browser, displayName: browserDisplayName, isBrowser: true)
            }
        }
        return nil
    }
}

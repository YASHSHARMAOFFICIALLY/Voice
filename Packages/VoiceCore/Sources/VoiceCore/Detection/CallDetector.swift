import Foundation

public enum CallEvent: Equatable, Sendable {
    case callStarted(KnownApp)
    case callEnded(KnownApp)
}

/// Decides when a call starts and ends from which apps are using the microphone.
///
/// A pure state machine: feed it timestamped samples and it returns events. A known app must use
/// the microphone continuously for `startDelay` before `callStarted`, and must be off it for
/// `endDelay` before `callEnded`, so brief uses and brief drops are ignored.
public struct CallDetector: Sendable {
    public static let defaultStartDelay: TimeInterval = 5
    public static let defaultEndDelay: TimeInterval = 15

    public let startDelay: TimeInterval
    public let endDelay: TimeInterval

    private struct Tracking: Sendable {
        var app: KnownApp
        /// When the current continuous use began. Nil while the app is off the microphone.
        var usingSince: Date?
        var lastSeen: Date
        var inCall = false
    }

    private var tracked: [String: Tracking] = [:]

    public init(
        startDelay: TimeInterval = CallDetector.defaultStartDelay,
        endDelay: TimeInterval = CallDetector.defaultEndDelay
    ) {
        self.startDelay = startDelay
        self.endDelay = endDelay
    }

    /// Apps currently in a call, by display order of bundle ID.
    public var activeCalls: [KnownApp] {
        tracked.values.filter(\.inCall).map(\.app).sorted { $0.bundleID < $1.bundleID }
    }

    /// Feed one sample: the bundle IDs using the microphone at `date`. Samples must come in time
    /// order. Returns the events this sample caused, starts before ends.
    public mutating func update(bundleIDs: Set<String>, at date: Date) -> [CallEvent] {
        let present = Set(bundleIDs.compactMap { KnownApps.app(for: $0) })
        var events: [CallEvent] = []

        for app in present.sorted(by: { $0.bundleID < $1.bundleID }) {
            var entry = tracked[app.bundleID] ?? Tracking(app: app, usingSince: date, lastSeen: date)
            if entry.usingSince == nil {
                entry.usingSince = date
            }
            entry.lastSeen = date
            if !entry.inCall, let since = entry.usingSince, date.timeIntervalSince(since) >= startDelay {
                entry.inCall = true
                events.append(.callStarted(app))
            }
            tracked[app.bundleID] = entry
        }

        for key in tracked.keys.sorted() where !present.contains(where: { $0.bundleID == key }) {
            guard var entry = tracked[key] else {
                continue
            }
            entry.usingSince = nil
            if !entry.inCall {
                tracked[key] = nil
            } else if date.timeIntervalSince(entry.lastSeen) >= endDelay {
                tracked[key] = nil
                events.append(.callEnded(entry.app))
            } else {
                tracked[key] = entry
            }
        }
        return events
    }
}

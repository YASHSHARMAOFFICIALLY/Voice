import Foundation

/// Decides when holding a modifier key alone (Right ⌥ by default) means "dictate".
///
/// The key must be held alone for `holdDelay` before dictation starts. Any other key during the
/// hold cancels it, so ⌥+letter typing keeps working. Pure: the caller supplies events and time.
public struct ModifierHoldLogic: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        case modifierDown(at: Date)
        case modifierUp(at: Date)
        /// Any other key, or another modifier, went down.
        case otherKeyDown
        /// The timer armed by `.startTimer` fired.
        case timerFired(at: Date)
    }

    public enum Action: Equatable, Sendable {
        /// Call back with `.timerFired` after this delay.
        case startTimer(TimeInterval)
        case cancelTimer
        /// The hold counts: same as a hotkey key-down.
        case begin
        /// The key was released after `begin`: same as a hotkey key-up.
        case end
        /// Another key was pressed after `begin`: throw the dictation away.
        case cancel
    }

    enum Phase: Equatable, Sendable {
        case idle
        case pending(since: Date)
        case active
        /// Another key was pressed during the hold; wait for the modifier to be released.
        case spoiled
    }

    public static let defaultHoldDelay: TimeInterval = 0.15

    public let holdDelay: TimeInterval
    private(set) var phase: Phase = .idle

    public init(holdDelay: TimeInterval = ModifierHoldLogic.defaultHoldDelay) {
        self.holdDelay = holdDelay
    }

    public var isActive: Bool {
        phase == .active
    }

    public mutating func handle(_ event: Event) -> [Action] {
        switch (phase, event) {
        case (.idle, .modifierDown(let time)):
            phase = .pending(since: time)
            return [.startTimer(holdDelay)]
        case (.pending(let since), .timerFired(let time)):
            // A timer that fires early (or one left over from an earlier hold) is ignored.
            guard time.timeIntervalSince(since) >= holdDelay - 0.001 else {
                return []
            }
            phase = .active
            return [.begin]
        case (.pending, .modifierUp):
            phase = .idle
            return [.cancelTimer]
        case (.pending, .otherKeyDown):
            phase = .spoiled
            return [.cancelTimer]
        case (.active, .modifierUp):
            phase = .idle
            return [.end]
        case (.active, .otherKeyDown):
            phase = .spoiled
            return [.cancel]
        case (.spoiled, .modifierUp):
            phase = .idle
            return []
        default:
            return []
        }
    }
}

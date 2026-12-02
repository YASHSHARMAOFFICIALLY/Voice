import Foundation

public enum OnboardingStep: String, CaseIterable, Sendable {
    case welcome
    case microphone
    case screenRecording
    case accessibility
    case done

    /// The permission this step asks for, if any.
    public var permission: Permission? {
        switch self {
        case .microphone:
            return .microphone
        case .screenRecording:
            return .screenRecording
        case .accessibility:
            return .accessibility
        case .welcome, .done:
            return nil
        }
    }

    /// Required steps cannot be skipped. Only the microphone is required.
    public var isSkippable: Bool {
        switch self {
        case .screenRecording, .accessibility:
            return true
        case .welcome, .microphone, .done:
            return false
        }
    }
}

/// A pure state machine for the onboarding window.
public struct OnboardingFlow: Equatable, Sendable {
    public typealias Statuses = [Permission: PermissionStatus]

    public private(set) var step: OnboardingStep

    public init(step: OnboardingStep = .welcome) {
        self.step = step
    }

    public var isDone: Bool {
        step == .done
    }

    /// Where onboarding should start (or resume after a relaunch): the first step still needing action.
    public static func resuming(statuses: Statuses) -> OnboardingFlow {
        OnboardingFlow(step: firstPending(after: .welcome, statuses: statuses))
    }

    /// Whether `next` would leave the current step.
    public func canAdvance(statuses: Statuses) -> Bool {
        guard let permission = step.permission, !step.isSkippable else {
            return step != .done
        }
        return statuses[permission] == .granted
    }

    /// Moves to the next step that still needs action. A required step that is not granted stays put.
    public mutating func next(statuses: Statuses) {
        guard canAdvance(statuses: statuses) else {
            return
        }
        step = Self.firstPending(after: step, statuses: statuses)
    }

    /// Leaves a skippable step without the permission. Does nothing on other steps.
    public mutating func skip(statuses: Statuses) {
        guard step.isSkippable else {
            return
        }
        step = Self.firstPending(after: step, statuses: statuses)
    }

    private static func firstPending(after step: OnboardingStep, statuses: Statuses) -> OnboardingStep {
        let all = OnboardingStep.allCases
        guard let index = all.firstIndex(of: step) else {
            return .done
        }
        for candidate in all[(index + 1)...] where needsAction(candidate, statuses: statuses) {
            return candidate
        }
        return .done
    }

    private static func needsAction(_ step: OnboardingStep, statuses: Statuses) -> Bool {
        guard let permission = step.permission else {
            return true
        }
        return statuses[permission] != .granted
    }
}

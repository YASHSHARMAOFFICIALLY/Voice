import Foundation

public enum OnboardingStep: String, CaseIterable, Sendable {
    case welcome
    case microphone
    case screenRecording
    case accessibility
    /// Downloads the speech model. Required: nothing can be transcribed without it.
    case model
    /// Downloads the local notes model. Optional: without it meetings still get a transcript.
    case notesModel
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
        case .welcome, .model, .notesModel, .done:
            return nil
        }
    }

    /// Required steps cannot be skipped: the microphone and the speech model.
    public var isSkippable: Bool {
        switch self {
        case .screenRecording, .accessibility, .notesModel:
            return true
        case .welcome, .microphone, .model, .done:
            return false
        }
    }
}

struct ModelReadiness {
    var speech: Bool
    var notes: Bool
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
    public static func resuming(
        statuses: Statuses,
        modelReady: Bool = true,
        notesModelReady: Bool = true
    ) -> OnboardingFlow {
        let ready = ModelReadiness(speech: modelReady, notes: notesModelReady)
        return OnboardingFlow(step: firstPending(after: .welcome, statuses: statuses, ready: ready))
    }

    /// Whether `next` would leave the current step.
    public func canAdvance(statuses: Statuses, modelReady: Bool = true) -> Bool {
        if step == .model {
            return modelReady
        }
        guard let permission = step.permission, !step.isSkippable else {
            return step != .done
        }
        return statuses[permission] == .granted
    }

    /// Moves to the next step that still needs action. A required step that is not granted, or a
    /// model step whose download has not finished, stays put.
    public mutating func next(statuses: Statuses, modelReady: Bool = true, notesModelReady: Bool = true) {
        guard canAdvance(statuses: statuses, modelReady: modelReady) else {
            return
        }
        let ready = ModelReadiness(speech: modelReady, notes: notesModelReady)
        step = Self.firstPending(after: step, statuses: statuses, ready: ready)
    }

    /// Leaves a skippable step without the permission. Does nothing on other steps.
    public mutating func skip(statuses: Statuses, modelReady: Bool = true, notesModelReady: Bool = true) {
        guard step.isSkippable else {
            return
        }
        let ready = ModelReadiness(speech: modelReady, notes: notesModelReady)
        step = Self.firstPending(after: step, statuses: statuses, ready: ready)
    }

    private static func firstPending(
        after step: OnboardingStep,
        statuses: Statuses,
        ready: ModelReadiness
    ) -> OnboardingStep {
        let all = OnboardingStep.allCases
        guard let index = all.firstIndex(of: step) else {
            return .done
        }
        let pending = all[(index + 1)...].first { candidate in
            needsAction(candidate, statuses: statuses, ready: ready)
        }
        return pending ?? .done
    }

    private static func needsAction(
        _ step: OnboardingStep,
        statuses: Statuses,
        ready: ModelReadiness
    ) -> Bool {
        if step == .model {
            return !ready.speech
        }
        if step == .notesModel {
            return !ready.notes
        }
        guard let permission = step.permission else {
            return true
        }
        return statuses[permission] != .granted
    }
}

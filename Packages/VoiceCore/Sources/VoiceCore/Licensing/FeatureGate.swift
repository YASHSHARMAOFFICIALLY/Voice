import Foundation

public enum Tier: String, CaseIterable, Sendable {
    case free
    case pro
}

/// The rows of the pricing table in PLAN.md (M11).
public enum GatedFeature: String, CaseIterable, Sendable {
    case cleanDictation
    case rewriteModes
    /// Starting one more meeting recording.
    case meetingRecording
    case localNotes
    case cloudAI
    /// Adding one more custom vocabulary term.
    case customVocabulary
    case exportAndSearch
}

/// What the user has used so far, for the features with a free allowance.
public struct Usage: Equatable, Sendable {
    public var meetingsThisMonth: Int
    public var vocabularyTerms: Int

    public init(meetingsThisMonth: Int = 0, vocabularyTerms: Int = 0) {
        self.meetingsThisMonth = meetingsThisMonth
        self.vocabularyTerms = vocabularyTerms
    }
}

/// Decides what each tier may do. It is asked only when something starts: a recording in progress
/// is never stopped, and nothing already saved is taken away.
public enum FeatureGate {
    public static let freeMeetingsPerMonth = 5
    public static let freeVocabularyTerms = 10

    public static func allows(_ feature: GatedFeature, tier: Tier, usage: Usage = Usage()) -> Bool {
        if tier == .pro {
            return true
        }
        switch feature {
        case .cleanDictation, .localNotes, .exportAndSearch:
            return true
        case .rewriteModes, .cloudAI:
            return false
        case .meetingRecording:
            return usage.meetingsThisMonth < freeMeetingsPerMonth
        case .customVocabulary:
            return usage.vocabularyTerms < freeVocabularyTerms
        }
    }

    /// The vocabulary terms a tier actually uses: the first ten on free, so a list that grew while
    /// on Pro is kept but only partly applied.
    public static func usableVocabulary(_ terms: [String], tier: Tier) -> [String] {
        tier == .pro ? terms : Array(terms.prefix(freeVocabularyTerms))
    }
}

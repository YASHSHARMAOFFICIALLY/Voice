import Foundation

/// How dictated text is prepared before it is inserted.
public enum DictationMode: String, CaseIterable, Sendable {
    /// Exactly what Whisper returned.
    case raw
    /// `TextCleaner` only. The default.
    case clean
    case email
    case bullets

    public static let defaultsKey = SettingsKeys.dictationMode

    public var title: String {
        switch self {
        case .raw: "Raw"
        case .clean: "Clean"
        case .email: "Email"
        case .bullets: "Bullets"
        }
    }

    public var usesLLM: Bool {
        self == .email || self == .bullets
    }

    /// The mode last picked in the menu bar.
    public static func load(_ defaults: UserDefaults = .standard) -> DictationMode {
        defaults.string(forKey: defaultsKey).flatMap(DictationMode.init(rawValue:)) ?? .clean
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

public struct RewriteResult: Equatable, Sendable {
    public let text: String
    /// True when an LLM mode was asked for but the cleaned text was used instead.
    public let rewriteSkipped: Bool
    /// The provider that rewrote the text, nil when no LLM was used.
    public let provider: String?

    public static let skippedNotice = "Rewrite skipped"

    public init(text: String, rewriteSkipped: Bool = false, provider: String? = nil) {
        self.text = text
        self.rewriteSkipped = rewriteSkipped
        self.provider = provider
    }
}

/// Turns a transcript into the text to insert, for the chosen mode.
public struct RewriteService: Sendable {
    public static let defaultTimeout: Duration = .seconds(8)

    private let cleaner: @Sendable () -> TextCleaner
    private let llm: @Sendable () -> NotesLLM?
    private let timeout: Duration
    private let tier: @Sendable () -> Tier

    public init(
        cleaner: @escaping @Sendable () -> TextCleaner = { TextCleaner() },
        timeout: Duration = RewriteService.defaultTimeout,
        tier: @escaping @Sendable () -> Tier = { .pro },
        llm: @escaping @Sendable () -> NotesLLM?
    ) {
        self.tier = tier
        self.cleaner = cleaner
        self.timeout = timeout
        self.llm = llm
    }

    public func rewrite(_ transcript: String, mode: DictationMode) async -> RewriteResult {
        if mode == .raw {
            return RewriteResult(text: transcript)
        }
        let cleaned = cleaner().clean(transcript)
        guard mode.usesLLM, !cleaned.isEmpty else {
            return RewriteResult(text: cleaned)
        }
        // Email and Bullets are Pro: on the free tier the text is cleaned and no LLM is asked.
        guard FeatureGate.allows(.rewriteModes, tier: tier()) else {
            return RewriteResult(text: cleaned)
        }
        guard let llm = llm() else {
            return RewriteResult(text: cleaned, rewriteSkipped: true)
        }
        let request = LLMRequest(
            system: Prompts.rewriteSystem(mode),
            user: Prompts.rewriteUser(cleaned),
            // Room for the same text again plus formatting.
            maxTokens: max(256, TranscriptChunker.estimatedTokens(cleaned) * 2)
        )
        do {
            let reply = try await Self.withTimeout(timeout) {
                try await llm.client.complete(request)
            }
            let text = Self.tidy(reply)
            guard !text.isEmpty else {
                return RewriteResult(text: cleaned, rewriteSkipped: true)
            }
            return RewriteResult(text: text, provider: llm.provider)
        } catch {
            // The reason only; never the text.
            Log.dictation.error("Rewrite failed: \(String(describing: type(of: error)), privacy: .public)")
            return RewriteResult(text: cleaned, rewriteSkipped: true)
        }
    }

    /// Models sometimes wrap the reply in a code fence or quotes.
    static func tidy(_ reply: String) -> String {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
                lines.removeLast()
            }
            text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let inner = text.dropFirst().dropLast()
        if text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\""), !inner.contains("\"") {
            text = String(inner)
        }
        return text
    }

    struct TimedOut: Error {}

    static func withTimeout<T: Sendable>(
        _ timeout: Duration,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(for: timeout)
                throw TimedOut()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw TimedOut()
            }
            return first
        }
    }
}

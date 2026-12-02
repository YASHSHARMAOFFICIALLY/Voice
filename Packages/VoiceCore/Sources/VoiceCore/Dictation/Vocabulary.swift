import Foundation

/// The user's custom vocabulary: terms that bias Whisper, and "heard → write" replacements that
/// `TextCleaner` applies afterwards.
public struct Vocabulary: Equatable, Sendable {
    /// About how many tokens of terms fit Whisper's prompt.
    public static let maxPromptTokens = 200

    /// Names and jargon, in the user's order.
    public var terms: [String]
    /// Heard → write. The written form is used exactly as typed.
    public var replacements: [String: String]

    public init(terms: [String] = [], replacements: [String: String] = [:]) {
        self.terms = terms
        self.replacements = replacements
    }

    public static func load(_ defaults: UserDefaults = .standard) -> Vocabulary {
        Vocabulary(
            terms: defaults.stringArray(forKey: SettingsKeys.vocabularyTerms) ?? [],
            replacements: defaults.dictionary(forKey: SettingsKeys.vocabularyReplacements)
                as? [String: String] ?? [:]
        )
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(terms, forKey: SettingsKeys.vocabularyTerms)
        defaults.set(replacements, forKey: SettingsKeys.vocabularyReplacements)
    }

    /// The terms passed to Whisper: trimmed, without duplicates, and cut off where the next term
    /// would go over `maxTokens`. Earlier terms win, so the user orders them by importance.
    public func promptTerms(maxTokens: Int = Vocabulary.maxPromptTokens) -> [String] {
        var seen = Set<String>()
        var kept: [String] = []
        var tokens = 0
        for term in terms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else {
                continue
            }
            // The terms are joined with ", ".
            let cost = Self.estimatedTokens(trimmed + ", ")
            guard tokens + cost <= maxTokens else {
                break
            }
            tokens += cost
            kept.append(trimmed)
        }
        return kept
    }

    /// One token per four characters, rounded up; the same estimate as `TranscriptChunker`.
    static func estimatedTokens(_ text: String) -> Int {
        (text.count + 3) / 4
    }

    public var cleaner: TextCleaner {
        TextCleaner(replacements: replacements)
    }

    /// The language and vocabulary for a transcription, from the user's settings.
    /// The free tier uses only its first ten terms.
    public static func transcriptionOptions(
        _ defaults: UserDefaults = .standard,
        tier: Tier = .pro
    ) -> TranscriptionOptions {
        let stored = defaults.string(forKey: SettingsKeys.transcriptionLanguage)
        var vocabulary = load(defaults)
        vocabulary.terms = FeatureGate.usableVocabulary(vocabulary.terms, tier: tier)
        return TranscriptionOptions(
            language: WhisperLanguage.code(forStored: stored),
            vocabulary: vocabulary.promptTerms()
        )
    }
}

/// The languages Whisper can transcribe.
public struct WhisperLanguage: Equatable, Identifiable, Sendable {
    public static let auto = "auto"

    public let code: String
    public let name: String

    public var id: String { code }

    /// Shown first in Settings, after Auto.
    public static let common = ["en", "hi"]

    /// The stored setting as a Whisper language code; nil means detect.
    public static func code(forStored value: String?) -> String? {
        guard let value, value != auto, all.contains(where: { $0.code == value }) else {
            return nil
        }
        return value
    }

    public static let all: [WhisperLanguage] = table.map { WhisperLanguage(code: $0.0, name: $0.1) }

    private static let table: [(String, String)] = [
        ("en", "English"), ("hi", "Hindi"), ("af", "Afrikaans"), ("sq", "Albanian"), ("am", "Amharic"),
        ("ar", "Arabic"), ("hy", "Armenian"), ("as", "Assamese"), ("az", "Azerbaijani"),
        ("ba", "Bashkir"), ("eu", "Basque"), ("be", "Belarusian"), ("bn", "Bengali"),
        ("bs", "Bosnian"), ("br", "Breton"), ("bg", "Bulgarian"), ("yue", "Cantonese"),
        ("ca", "Catalan"), ("zh", "Chinese"), ("hr", "Croatian"), ("cs", "Czech"), ("da", "Danish"),
        ("nl", "Dutch"), ("et", "Estonian"), ("fo", "Faroese"), ("fi", "Finnish"), ("fr", "French"),
        ("gl", "Galician"), ("ka", "Georgian"), ("de", "German"), ("el", "Greek"), ("gu", "Gujarati"),
        ("ht", "Haitian Creole"), ("ha", "Hausa"), ("haw", "Hawaiian"), ("he", "Hebrew"),
        ("hu", "Hungarian"), ("is", "Icelandic"), ("id", "Indonesian"), ("it", "Italian"),
        ("ja", "Japanese"), ("jw", "Javanese"), ("kn", "Kannada"), ("kk", "Kazakh"), ("km", "Khmer"),
        ("ko", "Korean"), ("lo", "Lao"), ("la", "Latin"), ("lv", "Latvian"), ("ln", "Lingala"),
        ("lt", "Lithuanian"), ("lb", "Luxembourgish"), ("mk", "Macedonian"), ("mg", "Malagasy"),
        ("ms", "Malay"), ("ml", "Malayalam"), ("mt", "Maltese"), ("mi", "Maori"), ("mr", "Marathi"),
        ("mn", "Mongolian"), ("my", "Myanmar"), ("ne", "Nepali"), ("no", "Norwegian"),
        ("nn", "Nynorsk"), ("oc", "Occitan"), ("ps", "Pashto"), ("fa", "Persian"), ("pl", "Polish"),
        ("pt", "Portuguese"), ("pa", "Punjabi"), ("ro", "Romanian"), ("ru", "Russian"),
        ("sa", "Sanskrit"), ("sr", "Serbian"), ("sn", "Shona"), ("sd", "Sindhi"), ("si", "Sinhala"),
        ("sk", "Slovak"), ("sl", "Slovenian"), ("so", "Somali"), ("es", "Spanish"),
        ("su", "Sundanese"), ("sw", "Swahili"), ("sv", "Swedish"), ("tl", "Tagalog"), ("tg", "Tajik"),
        ("ta", "Tamil"), ("tt", "Tatar"), ("te", "Telugu"), ("th", "Thai"), ("bo", "Tibetan"),
        ("tr", "Turkish"), ("tk", "Turkmen"), ("uk", "Ukrainian"), ("ur", "Urdu"), ("uz", "Uzbek"),
        ("vi", "Vietnamese"), ("cy", "Welsh"), ("yi", "Yiddish"), ("yo", "Yoruba")
    ]
}

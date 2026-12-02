import Foundation

/// Why the model's reply could not be used. `reason` is written so it can go back into the prompt.
public struct NotesParseError: Error, Equatable, LocalizedError {
    public let reason: String

    public init(_ reason: String) {
        self.reason = reason
    }

    public var errorDescription: String? { reason }
}

/// Turns an LLM reply into `MeetingNotes`.
public enum NotesParser {
    public static let maxItems = 20

    public static func parse(_ reply: String) throws -> MeetingNotes {
        guard let json = firstObject(in: stripFences(reply)) else {
            throw NotesParseError("The reply contained no JSON object.")
        }
        // Foundation's decoder accepts trailing commas on recent systems; strict JSON does not.
        guard !hasTrailingComma(json) else {
            throw NotesParseError("The JSON was invalid: it has a trailing comma before } or ].")
        }
        let notes: MeetingNotes
        do {
            notes = try JSONDecoder().decode(MeetingNotes.self, from: Data(json.utf8))
        } catch {
            throw NotesParseError("The JSON was invalid: \(describe(error))")
        }
        try validate(notes)
        return notes
    }

    /// Removes Markdown code-fence lines such as "```json" and "```".
    static func stripFences(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .joined(separator: "\n")
    }

    /// The first `{…}` whose braces balance, ignoring braces inside JSON strings.
    static func firstObject(in text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else {
            return nil
        }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...index])
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// True when a comma outside a string is followed only by whitespace and a closing bracket.
    static func hasTrailingComma(_ json: String) -> Bool {
        var inString = false
        var escaped = false
        var pendingComma = false
        for character in json {
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
                continue
            }
            if character == "}" || character == "]" {
                if pendingComma {
                    return true
                }
            } else if character == "," {
                pendingComma = true
                continue
            } else if character == "\"" {
                inString = true
            }
            if !character.isWhitespace {
                pendingComma = false
            }
        }
        return false
    }

    static func validate(_ notes: MeetingNotes) throws {
        guard !isBlank(notes.title) else {
            throw NotesParseError("\"title\" must not be empty.")
        }
        let lists: [(String, [String])] = [
            ("summary", notes.summary),
            ("decisions", notes.decisions),
            ("actionItems", notes.actionItems.map(\.text))
        ]
        for (name, items) in lists {
            guard items.count <= maxItems else {
                throw NotesParseError("\"\(name)\" has \(items.count) items; the limit is \(maxItems).")
            }
            guard !items.contains(where: isBlank) else {
                throw NotesParseError("\"\(name)\" contains an empty string.")
            }
        }
        let optionals = notes.actionItems.flatMap { [$0.owner, $0.due] }.compactMap { $0 }
        guard !optionals.contains(where: isBlank) else {
            throw NotesParseError("\"owner\" and \"due\" must be omitted or null, not empty strings.")
        }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func describe(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else {
            return error.localizedDescription
        }
        switch decoding {
        case .keyNotFound(let key, _):
            return "missing key \"\(key.stringValue)\"."
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return "wrong type at \"\(path)\"."
        case .dataCorrupted(let context):
            let underlying = context.underlyingError as NSError?
            let detail = underlying?.userInfo[NSDebugDescriptionErrorKey] as? String
            return "not valid JSON (\(detail ?? context.debugDescription))."
        @unknown default:
            return "could not be decoded."
        }
    }
}

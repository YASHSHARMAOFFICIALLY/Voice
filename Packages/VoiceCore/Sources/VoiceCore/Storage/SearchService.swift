import Foundation
import GRDB

/// One meeting found by a search.
public struct SearchResult: Equatable, Identifiable, Sendable {
    public enum Source: String, Sendable {
        case title
        case notes
        case transcript
    }

    public let meetingID: String
    /// The matching text, with the hit wrapped in `SearchService.highlightStart` and `highlightEnd`.
    public let snippet: String
    public let source: Source
    /// Where the first transcript hit starts, for scrolling; nil for title and notes hits.
    public let startMs: Int?

    public var id: String { meetingID }
}

/// Full-text search over meeting titles, notes and transcripts.
public struct SearchService: Sendable {
    public static let highlightStart = "⟦"
    public static let highlightEnd = "⟧"
    static let snippetTokens = 12

    let writer: any DatabaseWriter

    public init(database: AppDatabase) {
        writer = database.writer
    }

    /// Turns what the user typed into an FTS5 query of quoted prefix tokens, so `budg` matches
    /// `budget` and punctuation such as quotes or `-` can never be read as FTS5 syntax.
    /// Returns nil when there is nothing to search for.
    public static func ftsQuery(_ input: String) -> String? {
        let tokens = input
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else {
            return nil
        }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// At most one result per meeting: title hits first, then notes, then transcript, each by rank.
    public func search(_ query: String, limit: Int = 50) throws -> [SearchResult] {
        guard let pattern = Self.ftsQuery(query) else {
            return []
        }
        return try writer.read { db in
            var results: [SearchResult] = []
            var seen = Set<String>()
            let hits = try Self.meetingHits(db, pattern: pattern, limit: limit)
                + Self.transcriptHits(db, pattern: pattern, limit: limit * 20)
            for hit in hits where results.count < limit && seen.insert(hit.meetingID).inserted {
                results.append(hit)
            }
            return results
        }
    }

    private static var marks: [DatabaseValueConvertible] {
        [highlightStart, highlightEnd, snippetTokens]
    }

    private static func meetingHits(_ db: Database, pattern: String, limit: Int) throws -> [SearchResult] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT meetings.id AS id,
                   snippet(meetingsFts, 0, ?, ?, '…', ?) AS title,
                   snippet(meetingsFts, -1, ?, ?, '…', ?) AS anyColumn,
                   highlight(meetingsFts, 0, '⟦', '⟧') <> meetings.title AS inTitle
            FROM meetingsFts
            JOIN meetings ON meetings.rowid = meetingsFts.rowid
            WHERE meetingsFts MATCH ?
            ORDER BY inTitle DESC, rank
            LIMIT ?
            """, arguments: StatementArguments(marks + marks + [pattern, limit]))
        return rows.map { row in
            let inTitle: Bool = row["inTitle"]
            return SearchResult(
                meetingID: row["id"],
                snippet: inTitle ? row["title"] : row["anyColumn"],
                source: inTitle ? .title : .notes,
                startMs: nil
            )
        }
    }

    /// The best-ranked row decides the snippet; the earliest hit decides where to scroll.
    private static func transcriptHits(_ db: Database, pattern: String, limit: Int) throws -> [SearchResult] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT segments.meetingId AS id, segments.startMs AS startMs,
                   snippet(segmentsFts, 0, ?, ?, '…', ?) AS snippet
            FROM segmentsFts
            JOIN segments ON segments.id = segmentsFts.rowid
            WHERE segmentsFts MATCH ?
            ORDER BY rank, segments.startMs
            LIMIT ?
            """, arguments: StatementArguments(marks + [pattern, limit]))
        var firstHit: [String: Int] = [:]
        for row in rows {
            let id: String = row["id"]
            let start: Int = row["startMs"]
            firstHit[id] = min(firstHit[id] ?? start, start)
        }
        return rows.map { row in
            let id: String = row["id"]
            return SearchResult(
                meetingID: id,
                snippet: row["snippet"],
                source: .transcript,
                startMs: firstHit[id]
            )
        }
    }
}

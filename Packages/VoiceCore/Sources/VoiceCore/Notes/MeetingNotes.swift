import Foundation

/// The structured notes the LLM writes for a meeting.
public struct MeetingNotes: Codable, Equatable, Sendable {
    public struct ActionItem: Codable, Equatable, Sendable {
        public var text: String
        public var owner: String?
        public var due: String?

        public init(text: String, owner: String? = nil, due: String? = nil) {
            self.text = text
            self.owner = owner
            self.due = due
        }
    }

    public var title: String
    public var summary: [String]
    public var decisions: [String]
    public var actionItems: [ActionItem]

    public init(
        title: String,
        summary: [String] = [],
        decisions: [String] = [],
        actionItems: [ActionItem] = []
    ) {
        self.title = title
        self.summary = summary
        self.decisions = decisions
        self.actionItems = actionItems
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        summary = try container.decodeIfPresent([String].self, forKey: .summary) ?? []
        decisions = try container.decodeIfPresent([String].self, forKey: .decisions) ?? []
        actionItems = try container.decodeIfPresent([ActionItem].self, forKey: .actionItems) ?? []
    }
}

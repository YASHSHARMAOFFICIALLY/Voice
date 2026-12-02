import Foundation
import VoiceCore

/// Loads what the detail pane shows for one meeting and writes the user's edits back.
@MainActor
final class MeetingDetailModel: ObservableObject {
    @Published private(set) var notes: MeetingNotes?
    @Published private(set) var actionItems: [ActionItemRecord] = []
    @Published private(set) var segments: [TranscriptSegment] = []
    @Published private(set) var noteLines: [NoteDiff.Line] = []
    @Published private(set) var isGenerating = false
    @Published var message: String?

    private let services: AppServices
    private var loaded: Meeting?

    init(services: AppServices = .shared) {
        self.services = services
    }

    /// Reloads when the meeting row changed; called for every list update.
    func load(_ meeting: Meeting) {
        guard meeting != loaded, let database = services.database else {
            return
        }
        loaded = meeting
        let notesStore = NotesStore(database: database)
        notes = try? notesStore.notes(meetingID: meeting.id)
        actionItems = (try? notesStore.actionItems(meetingID: meeting.id)) ?? []
        segments = (try? TranscriptStore(database: database).segments(meetingID: meeting.id)) ?? []
        let shown = meeting.enhancedNotes ?? meeting.userNotes
        noteLines = NoteDiff.mark(output: shown, userNotes: meeting.userNotes)
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    func rename(_ meeting: Meeting, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != meeting.title else {
            return
        }
        try? services.meetings?.update(meeting.id) { $0.title = trimmed }
    }

    func setDone(_ done: Bool, item: ActionItemRecord) {
        guard let id = item.id, let database = services.database else {
            return
        }
        try? NotesStore(database: database).setDone(done, actionItemID: id)
        if let index = actionItems.firstIndex(where: { $0.id == id }) {
            actionItems[index].done = done
        }
    }

    /// "Generate notes" and "Regenerate notes": reruns the notes stage only.
    func generateNotes(for meeting: Meeting) {
        guard !isGenerating else {
            return
        }
        guard let processor = services.processor else {
            message = "Download the speech model first."
            return
        }
        guard services.router.notesLLM() != nil else {
            message = "Download the notes model to generate notes."
            return
        }
        isGenerating = true
        message = nil
        Task {
            _ = try? await processor.regenerateNotes(meeting.id)
            isGenerating = false
        }
    }
}

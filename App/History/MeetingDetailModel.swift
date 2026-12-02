import AppKit
import Foundation
import UniformTypeIdentifiers
import VoiceCore

/// Loads what the detail pane shows for one meeting and writes the user's edits back.
@MainActor
final class MeetingDetailModel: ObservableObject {
    @Published private(set) var notes: MeetingNotes?
    @Published private(set) var actionItems: [ActionItemRecord] = []
    @Published private(set) var segments: [TranscriptSegment] = []
    @Published private(set) var noteLines: [NoteDiff.Line] = []
    @Published private(set) var speakerNames: [String: String] = [:]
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
        speakerNames = (try? services.meetings?.speakerNames(meetingID: meeting.id)) ?? [:]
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

    /// Renames a speaker everywhere in this meeting: transcript rows, copies and exports.
    func renameSpeaker(_ speaker: String, to name: String, in meeting: Meeting) {
        guard let store = services.meetings else {
            return
        }
        try? store.setSpeakerName(name, for: speaker, meetingID: meeting.id)
        speakerNames = (try? store.speakerNames(meetingID: meeting.id)) ?? [:]
    }

    func displayName(_ speaker: String) -> String {
        speakerNames[speaker] ?? speaker
    }

    // MARK: Export

    func markdown(for meeting: Meeting, includeTranscript: Bool) -> String {
        MarkdownExporter.export(
            meeting: meeting,
            notes: notes,
            actionItems: actionItems,
            segments: segments,
            speakerNames: speakerNames,
            includeTranscript: includeTranscript
        )
    }

    func copyNotes(_ meeting: Meeting) {
        copy(markdown(for: meeting, includeTranscript: false))
    }

    func copyTranscript() {
        copy(MarkdownExporter.transcript(segments, speakerNames: speakerNames) ?? "")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Asks where to save, then writes the notes with the transcript.
    func exportMarkdown(_ meeting: Meeting) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = Self.fileName(for: meeting.title)
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        do {
            let text = markdown(for: meeting, includeTranscript: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            message = "Could not save the file: \(error.localizedDescription)"
        }
    }

    static func fileName(for title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return (cleaned.isEmpty ? "Meeting" : cleaned) + ".md"
    }

    func audioFolder(for meeting: Meeting) -> URL? {
        let folder = services.paths.recordingsDir(meeting.id)
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }

    func showAudioInFinder(_ meeting: Meeting) {
        guard let folder = audioFolder(for: meeting) else {
            return
        }
        let files = [meeting.micPath, meeting.systemPath].compactMap { $0 }.map(services.paths.absolute)
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        NSWorkspace.shared.activateFileViewerSelecting(files.isEmpty ? [folder] : files)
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

import SwiftUI
import VoiceCore

struct MeetingDetailView: View {
    let meeting: Meeting
    /// The first search hit in the transcript, when the meeting was opened from a search.
    var scrollToMs: Int?
    @StateObject private var model = MeetingDetailModel()
    @StateObject private var playback = PlaybackController()
    @State private var title = ""
    @State private var tab = Tab.notes

    enum Tab: String, CaseIterable, Identifiable {
        case notes = "Notes"
        case transcript = "Transcript"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], 16)
            Picker("View", selection: $tab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 260)
            .padding(16)
            Divider()
            switch tab {
            case .notes:
                NotesTab(meeting: meeting, model: model)
            case .transcript:
                TranscriptTab(
                    segments: model.segments,
                    scrollToMs: scrollToMs,
                    playback: playback,
                    names: model.speakerNames
                ) {
                    model.renameSpeaker($0, to: $1, in: meeting)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            sync()
            playback.load(meeting)
            if scrollToMs != nil {
                tab = .transcript
            }
        }
        .onChange(of: meeting) { sync() }
        .onDisappear { playback.stop() }
        .toolbar {
            ToolbarItemGroup {
                Button("Copy notes", systemImage: "doc.on.doc") {
                    model.copyNotes(meeting)
                }
                .help("Copy the notes as Markdown")
                Button("Copy transcript", systemImage: "text.quote") {
                    model.copyTranscript()
                }
                .disabled(model.segments.isEmpty)
                .help("Copy the transcript")
                Button("Export .md…", systemImage: "square.and.arrow.up") {
                    model.exportMarkdown(meeting)
                }
                .help("Save the notes and transcript as a Markdown file")
                Button("Show audio in Finder", systemImage: "folder") {
                    model.showAudioInFinder(meeting)
                }
                .disabled(model.audioFolder(for: meeting) == nil)
                .help("Show the recording files in Finder")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Title", text: $title)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .onSubmit { model.rename(meeting, to: title) }
            Text(Self.subtitle(for: meeting))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func sync() {
        title = meeting.title
        model.load(meeting)
    }

    /// "2 Dec 2026 at 3:00 PM · 31 min · Zoom"
    static func subtitle(for meeting: Meeting) -> String {
        var parts = [meeting.startedAt.formatted(date: .abbreviated, time: .shortened)]
        if let end = meeting.endedAt {
            let minutes = max(1, Int((end.timeIntervalSince(meeting.startedAt) / 60).rounded()))
            parts.append("\(minutes) min")
        }
        if let app = meeting.sourceApp, !app.isEmpty {
            parts.append(app)
        }
        return parts.joined(separator: " · ")
    }
}

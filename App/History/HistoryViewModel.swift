import Foundation
import GRDB
import VoiceCore

/// Feeds the history sidebar: every meeting, grouped by day, kept current by a database observation.
@MainActor
final class HistoryViewModel: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published var selection: String?
    @Published var query = "" {
        didSet { runSearch() }
    }
    /// Nil while the search field is empty, so the grouped list shows.
    @Published private(set) var results: [SearchResult]?

    private let services: AppServices
    private var observation: AnyDatabaseCancellable?

    init(services: AppServices = .shared) {
        self.services = services
    }

    var sections: [MeetingSection] {
        MeetingStore.sections(meetings, now: Date())
    }

    var selectedMeeting: Meeting? {
        meetings.first { $0.id == selection }
    }

    func start() {
        guard observation == nil, let store = services.meetings else {
            return
        }
        observation = store.observeList(
            onError: { error in
                Log.storage.error("Meeting list failed: \(error.localizedDescription, privacy: .public)")
            },
            onChange: { [weak self] meetings in
                Task { @MainActor in
                    self?.meetings = meetings
                }
            }
        )
    }

    private func runSearch() {
        guard SearchService.ftsQuery(query) != nil, let database = services.database else {
            results = nil
            return
        }
        results = (try? SearchService(database: database).search(query)) ?? []
    }

    func meeting(_ id: String) -> Meeting? {
        meetings.first { $0.id == id }
    }

    /// Where the transcript should scroll to for the selected meeting: its first search hit.
    var selectedHitMs: Int? {
        results?.first { $0.meetingID == selection }?.startMs
    }

    func stop() {
        observation = nil
    }

    /// A meeting that is still being recorded cannot be deleted.
    func canDelete(_ meeting: Meeting) -> Bool {
        meeting.status != .recording
    }

    /// Removes the meeting's rows, then its recording folder. Call after the user confirmed.
    func delete(_ meeting: Meeting) {
        guard canDelete(meeting), let store = services.meetings else {
            return
        }
        do {
            try store.delete(meeting.id, paths: services.paths)
        } catch {
            Log.storage.error("Delete failed: \(error.localizedDescription, privacy: .public)")
        }
        if selection == meeting.id {
            selection = nil
        }
        runSearch()
    }

    /// Sends a failed meeting through the pipeline again.
    func retry(_ meeting: Meeting) {
        guard let store = services.meetings, (try? store.retry(meeting.id)) == true else {
            return
        }
        MeetingController.shared.enqueueProcessing(meeting.id)
    }
}

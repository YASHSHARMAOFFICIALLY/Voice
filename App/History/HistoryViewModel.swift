import Foundation
import GRDB
import VoiceCore

/// Feeds the history sidebar: every meeting, grouped by day, kept current by a database observation.
@MainActor
final class HistoryViewModel: ObservableObject {
    @Published private(set) var meetings: [Meeting] = []
    @Published var selection: String?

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

    func stop() {
        observation = nil
    }

    /// Sends a failed meeting through the pipeline again.
    func retry(_ meeting: Meeting) {
        guard let store = services.meetings, (try? store.retry(meeting.id)) == true else {
            return
        }
        MeetingController.shared.enqueueProcessing(meeting.id)
    }
}

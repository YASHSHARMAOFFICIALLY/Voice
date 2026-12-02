import SwiftUI
import VoiceCore

struct MainWindowView: View {
    @StateObject private var history = HistoryViewModel()

    var body: some View {
        NavigationSplitView {
            MeetingListView(model: history)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if let meeting = history.selectedMeeting {
                Text(meeting.title)
                    .font(.title2)
            } else {
                Text("Select a meeting")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .onAppear {
            history.start()
            AppDelegate.mainWindowDidOpen()
        }
        .onDisappear {
            history.stop()
            AppDelegate.mainWindowDidClose()
        }
    }
}

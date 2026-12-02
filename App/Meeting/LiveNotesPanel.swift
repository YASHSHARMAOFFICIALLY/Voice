import AppKit
import SwiftUI
import VoiceCore

/// The content of the floating notes window shown during a recording.
struct LiveNotesView: View {
    @ObservedObject var meeting: MeetingController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Meeting title", text: $meeting.title)
                    .textFieldStyle(.plain)
                    .font(.headline)
                Spacer()
                if meeting.isRecording {
                    Label(meeting.elapsedText, systemImage: "record.circle.fill")
                        .foregroundStyle(.red)
                        .monospacedDigit()
                }
            }
            TextEditor(text: $meeting.notes)
                .font(.body)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if meeting.notes.isEmpty {
                        Text("Rough notes. They are saved as you type.")
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            Divider()
            if meeting.isRecording {
                LevelMetersView(levels: meeting.levels, hasSystemTrack: meeting.hasSystemTrack)
            } else {
                Text("Not recording")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(minWidth: 300, minHeight: 260)
        .disabled(!meeting.isRecording)
    }
}

/// Owns the floating panel. It stays above other windows without taking over the screen and
/// does not activate the app until the user types in it.
@MainActor
final class LiveNotesPanel: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = LiveNotesPanel()

    @Published private(set) var isVisible = false
    private var panel: NSPanel?

    func toggle(meeting: MeetingController) {
        if isVisible {
            hide()
        } else {
            show(meeting: meeting)
        }
    }

    func show(meeting: MeetingController) {
        let panel = self.panel ?? makePanel(meeting: meeting)
        self.panel = panel
        panel.orderFrontRegardless()
        isVisible = true
        meeting.isMeteringLevels = true
    }

    func hide() {
        panel?.orderOut(nil)
        didHide()
    }

    func windowWillClose(_ notification: Notification) {
        didHide()
    }

    private func didHide() {
        isVisible = false
        MeetingController.shared.isMeteringLevels = false
    }

    private func makePanel(meeting: MeetingController) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 320),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Live Notes"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: LiveNotesView(meeting: meeting))
        panel.delegate = self
        panel.setFrameAutosaveName("LiveNotesPanel")
        if panel.frame.origin == .zero, let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.maxX - 360, y: visible.maxY - 340))
        }
        return panel
    }
}

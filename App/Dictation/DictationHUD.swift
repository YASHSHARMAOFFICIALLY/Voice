import AppKit
import SwiftUI
import VoiceCore

/// What the HUD shows. Updated by `DictationController`.
@MainActor
final class DictationHUDModel: ObservableObject {
    enum Phase: Equatable {
        case listening
        case transcribing
        case message(String)
    }

    static let barCount = 24

    @Published var phase = Phase.listening
    @Published var mode = "Clean"
    /// The most recent levels (0…1), oldest first.
    @Published private(set) var levels = [Float](repeating: 0, count: DictationHUDModel.barCount)

    func push(level: Float) {
        levels.removeFirst()
        levels.append(min(1, max(0, level)))
    }

    func resetLevels() {
        levels = [Float](repeating: 0, count: Self.barCount)
    }
}

/// A small floating panel at the bottom centre of the screen that has the mouse. It never becomes
/// key or main, so the text cursor stays in the app being dictated into.
@MainActor
final class DictationHUD {
    static let shared = DictationHUD()
    static let fadeDuration: TimeInterval = 0.15
    static let soundsKey = SettingsKeys.dictationSounds

    let model = DictationHUDModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ phase: DictationHUDModel.Phase) {
        hideTask?.cancel()
        model.phase = phase
        let panel = panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    /// Fades out. `after` keeps an error or a notice readable first.
    func hide(after delay: TimeInterval = 0) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            guard !Task.isCancelled, let panel = self?.panel else {
                return
            }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.fadeDuration
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else {
                return
            }
            panel.orderOut(nil)
            self?.model.resetLevels()
        }
    }

    /// The optional start/stop sound, off unless the user turned it on.
    func playSound(start: Bool) {
        guard UserDefaults.standard.bool(forKey: Self.soundsKey) else {
            return
        }
        NSSound(named: start ? "Tink" : "Pop")?.play()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 64),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: DictationHUDView(model: model))
        return panel
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else {
            return
        }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 48))
    }
}

struct DictationHUDView: View {
    @ObservedObject var model: DictationHUDModel

    var body: some View {
        HStack(spacing: 12) {
            switch model.phase {
            case .listening:
                Waveform(levels: model.levels)
                    .frame(width: 96, height: 28)
            case .transcribing:
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28)
            case .message:
                Image(systemName: "exclamationmark.triangle")
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Text(model.mode)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(width: 280, height: 64)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var label: String {
        switch model.phase {
        case .listening:
            return "Listening"
        case .transcribing:
            return "Transcribing"
        case .message(let text):
            return text
        }
    }
}

/// Vertical bars, one per recent level.
struct Waveform: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Color.accentColor)
                    // Speech RMS is small; scale it so normal speech fills most of the height.
                    .frame(width: 2, height: max(2, CGFloat(min(1, level * 6)) * 28))
            }
        }
        .animation(.linear(duration: 0.05), value: levels)
    }
}

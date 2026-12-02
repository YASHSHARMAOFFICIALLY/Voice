import AppKit
import VoiceCore

/// Watches for Right ⌥ held alone and turns it into dictation key-down and key-up.
///
/// The global monitor sees events going to other apps and needs Accessibility; the local monitor
/// covers Voice's own windows. Events are only observed, never changed or stored.
@MainActor
final class ModifierHoldMonitor {
    static let shared = ModifierHoldMonitor()
    static let rightOptionKeyCode: UInt16 = 61
    static let escapeKeyCode: UInt16 = 53

    private var logic = ModifierHoldLogic()
    private var monitors: [Any] = []
    private var timer: Timer?
    private var isDown = false

    /// Off when the user chose "Shortcut only". The monitor keeps running for Escape.
    var rightOptionEnabled = true {
        didSet {
            timer?.invalidate()
            timer = nil
            logic = ModifierHoldLogic()
            isDown = false
        }
    }

    var isRunning: Bool {
        !monitors.isEmpty
    }

    func start() {
        guard monitors.isEmpty else {
            return
        }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        timer?.invalidate()
        timer = nil
        logic = ModifierHoldLogic()
        isDown = false
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if event.keyCode == Self.escapeKeyCode {
                DictationController.shared.cancel()
            }
            guard rightOptionEnabled else {
                return
            }
            apply(.otherKeyDown)
        case .flagsChanged where !rightOptionEnabled:
            break
        case .flagsChanged where event.keyCode == Self.rightOptionKeyCode:
            // Right ⌥ alone: option is the only modifier held.
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let optionOnly = flags.subtracting([.capsLock, .numericPad, .function]) == .option
            if optionOnly, !isDown {
                isDown = true
                apply(.modifierDown(at: Date()))
            } else if isDown, !flags.contains(.option) {
                isDown = false
                apply(.modifierUp(at: Date()))
            } else {
                apply(.otherKeyDown)
            }
        case .flagsChanged:
            // Another modifier changed during the hold.
            if isDown {
                apply(.otherKeyDown)
            }
        default:
            break
        }
    }

    private func apply(_ event: ModifierHoldLogic.Event) {
        for action in logic.handle(event) {
            switch action {
            case .startTimer(let delay):
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                    Task { @MainActor in self?.apply(.timerFired(at: Date())) }
                }
            case .cancelTimer:
                timer?.invalidate()
                timer = nil
            case .begin:
                DictationController.shared.keyDown()
            case .end:
                DictationController.shared.keyUp()
            case .cancel:
                DictationController.shared.cancel()
            }
        }
    }
}

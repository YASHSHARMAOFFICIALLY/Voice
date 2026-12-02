import AppKit
import Carbon.HIToolbox

public enum TextInsertionError: Error, Equatable, LocalizedError {
    case secureField

    public var errorDescription: String? {
        "Secure field"
    }
}

public enum TextInsertionResult: Equatable, Sendable {
    /// ⌘V was posted to the frontmost app.
    case pasted
    /// Accessibility is not granted: the text stays on the clipboard for the user to paste.
    case copiedOnly

    public var notice: String? {
        self == .copiedOnly ? "Copied — press ⌘V" : nil
    }
}

/// Puts dictated text into the frontmost app by pasting it, then gives the clipboard back.
///
/// The text is marked transient and concealed so that clipboard managers do not keep it.
@MainActor
public final class TextInserter {
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let restoreDelay: TimeInterval = 0.2
    static let vKeyCode: CGKeyCode = 9

    private let pasteboard: NSPasteboard
    private let isSecureInput: () -> Bool
    private let isAccessibilityGranted: () -> Bool
    private let postPaste: () -> Void
    private let restoreDelay: TimeInterval
    /// When ⌘V was last posted. The clipboard restore that follows is not part of the latency.
    public private(set) var lastPasteDate: Date?

    public init(
        pasteboard: NSPasteboard = .general,
        restoreDelay: TimeInterval = TextInserter.restoreDelay,
        isSecureInput: @escaping () -> Bool = { IsSecureEventInputEnabled() },
        isAccessibilityGranted: @escaping () -> Bool = { AXIsProcessTrusted() },
        postPaste: @escaping () -> Void = TextInserter.postCommandV
    ) {
        self.pasteboard = pasteboard
        self.restoreDelay = restoreDelay
        self.isSecureInput = isSecureInput
        self.isAccessibilityGranted = isAccessibilityGranted
        self.postPaste = postPaste
    }

    public func insert(_ text: String) async throws -> TextInsertionResult {
        guard !isSecureInput() else {
            throw TextInsertionError.secureField
        }
        guard isAccessibilityGranted() else {
            // The user pastes it themselves, so it must stay on the clipboard.
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return .copiedOnly
        }
        let snapshot = PasteboardSnapshot(of: pasteboard)
        let ourChange = write(text)
        postPaste()
        lastPasteDate = Date()
        try? await Task.sleep(for: .seconds(restoreDelay))
        // If something else was copied meanwhile, that newer content wins.
        if pasteboard.changeCount == ourChange {
            snapshot.restore(to: pasteboard)
        }
        return .pasted
    }

    /// Writes the text with the transient and concealed markers. Returns the new change count.
    @discardableResult
    func write(_ text: String) -> Int {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transientType)
        item.setData(Data(), forType: Self.concealedType)
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    public nonisolated static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}

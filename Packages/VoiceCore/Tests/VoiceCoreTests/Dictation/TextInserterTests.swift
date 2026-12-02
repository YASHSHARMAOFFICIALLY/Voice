import AppKit
import XCTest
@testable import VoiceCore

@MainActor
final class TextInserterTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private let rtf = NSPasteboard.PasteboardType.rtf
    private let custom = NSPasteboard.PasteboardType("com.example.voice.test-type")

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: .init("voice.test.\(UUID().uuidString)"))
        pasteboard.clearContents()
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    /// Two items: one with three types, one with a single string.
    private func fillWithSeveralTypes() {
        let first = NSPasteboardItem()
        first.setString("plain text", forType: .string)
        first.setData(Data("{\\rtf1 rich}".utf8), forType: rtf)
        first.setData(Data([0, 1, 2, 255]), forType: custom)
        let second = NSPasteboardItem()
        second.setString("second item", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])
    }

    private func makeInserter(
        secure: Bool = false,
        accessibility: Bool = true,
        postPaste: @escaping () -> Void = {}
    ) -> TextInserter {
        TextInserter(
            pasteboard: pasteboard,
            restoreDelay: 0.02,
            isSecureInput: { secure },
            isAccessibilityGranted: { accessibility },
            postPaste: postPaste
        )
    }

    func testSnapshotRestoreRoundTripsSeveralTypes() {
        fillWithSeveralTypes()
        let snapshot = PasteboardSnapshot(of: pasteboard)
        XCTAssertEqual(snapshot.items.count, 2)

        pasteboard.clearContents()
        pasteboard.setString("something else", forType: .string)
        snapshot.restore(to: pasteboard)

        XCTAssertEqual(PasteboardSnapshot(of: pasteboard), snapshot)
        let items = pasteboard.pasteboardItems ?? []
        XCTAssertEqual(items.first?.string(forType: .string), "plain text")
        XCTAssertEqual(items.first?.data(forType: rtf), Data("{\\rtf1 rich}".utf8))
        XCTAssertEqual(items.first?.data(forType: custom), Data([0, 1, 2, 255]))
        XCTAssertEqual(items.last?.string(forType: .string), "second item")
    }

    func testAnEmptyPasteboardIsRestoredAsEmpty() {
        let snapshot = PasteboardSnapshot(of: pasteboard)
        pasteboard.setString("x", forType: .string)
        snapshot.restore(to: pasteboard)
        XCTAssertTrue((pasteboard.pasteboardItems ?? []).isEmpty)
    }

    func testInsertPastesMarkedTextThenRestores() async throws {
        fillWithSeveralTypes()
        let before = PasteboardSnapshot(of: pasteboard)
        var seenAtPaste: [String: Data]?
        var pasteCount = 0
        let pasteboard = try XCTUnwrap(pasteboard)
        let inserter = makeInserter {
            pasteCount += 1
            seenAtPaste = PasteboardSnapshot(of: pasteboard).items.first
        }

        let result = try await inserter.insert("Hello world.")

        XCTAssertEqual(result, .pasted)
        XCTAssertNil(result.notice)
        XCTAssertEqual(pasteCount, 1)
        XCTAssertEqual(seenAtPaste?[NSPasteboard.PasteboardType.string.rawValue], Data("Hello world.".utf8))
        XCTAssertNotNil(seenAtPaste?[TextInserter.transientType.rawValue])
        XCTAssertNotNil(seenAtPaste?[TextInserter.concealedType.rawValue])
        XCTAssertEqual(PasteboardSnapshot(of: pasteboard), before)
    }

    func testNoRestoreWhenThePasteboardChangedMeanwhile() async throws {
        fillWithSeveralTypes()
        let pasteboard = try XCTUnwrap(pasteboard)
        let inserter = makeInserter {
            // The user (or another app) copies something during the 200 ms window.
            pasteboard.clearContents()
            pasteboard.setString("copied meanwhile", forType: .string)
        }

        _ = try await inserter.insert("Hello world.")

        XCTAssertEqual(pasteboard.string(forType: .string), "copied meanwhile")
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
    }

    func testSecureFieldIsRefusedAndThePasteboardIsUntouched() async {
        fillWithSeveralTypes()
        let before = PasteboardSnapshot(of: pasteboard)
        let changeCount = pasteboard.changeCount
        var pasted = false
        let inserter = makeInserter(secure: true) { pasted = true }

        do {
            _ = try await inserter.insert("secret")
            XCTFail("expected a secure-field error")
        } catch {
            XCTAssertEqual(error as? TextInsertionError, .secureField)
            XCTAssertEqual(error.localizedDescription, "Secure field")
        }
        XCTAssertFalse(pasted)
        XCTAssertEqual(pasteboard.changeCount, changeCount)
        XCTAssertEqual(PasteboardSnapshot(of: pasteboard), before)
    }

    func testWithoutAccessibilityTheTextStaysOnTheClipboard() async throws {
        fillWithSeveralTypes()
        var pasted = false
        let inserter = makeInserter(accessibility: false) { pasted = true }

        let result = try await inserter.insert("Hello world.")

        XCTAssertEqual(result, .copiedOnly)
        XCTAssertEqual(result.notice, "Copied — press ⌘V")
        XCTAssertFalse(pasted)
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello world.")
    }
}

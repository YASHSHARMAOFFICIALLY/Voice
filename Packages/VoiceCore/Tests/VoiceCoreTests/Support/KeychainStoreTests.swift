import XCTest
@testable import VoiceCore

final class KeychainStoreTests: XCTestCase {
    private var store: KeychainStore!
    private let keys = ["anthropic", "openai"]

    override func setUpWithError() throws {
        store = KeychainStore(service: "com.example.voice.tests.\(UUID().uuidString)")
        // A build machine without an unlocked login keychain cannot run these.
        do {
            try store.set("probe", for: "probe")
            try store.delete("probe")
        } catch {
            throw XCTSkip("No usable Keychain here: \(error)")
        }
    }

    override func tearDownWithError() throws {
        for key in keys + ["probe"] {
            try? store.delete(key)
        }
    }

    func testGetMissingReturnsNil() throws {
        XCTAssertNil(try store.get("anthropic"))
    }

    func testSetThenGet() throws {
        try store.set("sk-test-123", for: "anthropic")
        XCTAssertEqual(try store.get("anthropic"), "sk-test-123")
        XCTAssertNil(try store.get("openai"), "keys are separate")
    }

    func testOverwrite() throws {
        try store.set("first", for: "anthropic")
        try store.set("second", for: "anthropic")
        XCTAssertEqual(try store.get("anthropic"), "second")
    }

    func testDelete() throws {
        try store.set("value", for: "openai")
        try store.delete("openai")
        XCTAssertNil(try store.get("openai"))
        XCTAssertNoThrow(try store.delete("openai"), "deleting a missing key is fine")
    }

    func testServicesAreSeparate() throws {
        try store.set("value", for: "anthropic")
        let other = KeychainStore(service: store.service + ".other")
        XCTAssertNil(try other.get("anthropic"))
    }

    func testUnicodeValueRoundTrips() throws {
        try store.set("clé-🔑-कुंजी", for: "anthropic")
        XCTAssertEqual(try store.get("anthropic"), "clé-🔑-कुंजी")
    }
}

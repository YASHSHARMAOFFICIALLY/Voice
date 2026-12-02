import GRDB
import XCTest
@testable import VoiceCore

final class DictationStoreTests: XCTestCase {
    private func makeStore() throws -> DictationStore {
        DictationStore(database: try AppDatabase.inMemory())
    }

    private func dictation(_ number: Int) -> Dictation {
        Dictation(
            createdAt: Date(timeIntervalSince1970: Double(number)),
            rawText: "raw \(number)",
            finalText: "Final \(number).",
            mode: "clean",
            appBundleId: "com.apple.TextEdit",
            durationMs: 1000 + number,
            latencyMs: 400
        )
    }

    func testInsertAndReadBack() throws {
        let store = try makeStore()
        XCTAssertNil(try store.latest())
        let saved = try store.insert(dictation(1))
        XCTAssertNotNil(saved.id)
        XCTAssertEqual(try store.latest(), saved)
        XCTAssertEqual(saved.finalText, "Final 1.")
        XCTAssertEqual(saved.appBundleId, "com.apple.TextEdit")
        XCTAssertEqual(saved.durationMs, 1001)
        XCTAssertEqual(saved.latencyMs, 400)
    }

    func testPruningKeepsExactlyTheNewest200() throws {
        let store = try makeStore()
        for number in 1...250 {
            try store.insert(dictation(number))
            XCTAssertLessThanOrEqual(try store.count(), DictationStore.limit)
        }
        let kept = try store.all()
        XCTAssertEqual(kept.count, 200)
        XCTAssertEqual(kept.first?.rawText, "raw 250")
        XCTAssertEqual(kept.last?.rawText, "raw 51")
        XCTAssertEqual(try store.latest()?.rawText, "raw 250")
    }

    func testExactly200AreNotPruned() throws {
        let store = try makeStore()
        for number in 1...200 {
            try store.insert(dictation(number))
        }
        XCTAssertEqual(try store.count(), 200)
        XCTAssertEqual(try store.all().last?.rawText, "raw 1")
    }

    func testDeleteAll() throws {
        let store = try makeStore()
        try store.insert(dictation(1))
        try store.deleteAll()
        XCTAssertEqual(try store.count(), 0)
    }

    /// v6 shipped before v5: a database that already has v6 still gets the dictations table.
    func testV5AppliesOnTopOfADatabaseAlreadyAtV6() throws {
        let queue = try DatabaseQueue()
        var old = DatabaseMigrator()
        for name in ["v1", "v2", "v3", "v4", "v6"] {
            old.registerMigration(name) { _ in }
        }
        try old.migrate(queue)
        try queue.read { db in
            XCTAssertFalse(try db.tableExists("dictations"))
        }
        try AppDatabase.migrator.migrate(queue)
        try queue.read { db in
            XCTAssertTrue(try db.tableExists("dictations"))
            XCTAssertEqual(
                try AppDatabase.migrator.appliedIdentifiers(db),
                ["v1", "v2", "v3", "v4", "v5", "v6"]
            )
        }
    }

    func testLatencyStats() throws {
        let store = try makeStore()
        XCTAssertNil(try store.latencyStats())
        for latency in [100, 200, 300, 400, 500, 600, 700, 800, 900, 1000] {
            var item = dictation(latency)
            item.latencyMs = latency
            try store.insert(item)
        }
        var unmeasured = dictation(0)
        unmeasured.latencyMs = nil
        try store.insert(unmeasured)

        let stats = try XCTUnwrap(try store.latencyStats())
        XCTAssertEqual(stats, LatencyStats([1000, 900, 800, 700, 600, 500, 400, 300, 200, 100]))
        XCTAssertEqual(stats.count, 10)
        XCTAssertEqual(stats.p50Ms, 500)
        XCTAssertEqual(stats.p90Ms, 900)
        XCTAssertEqual(stats.summary, "10 dictations · p50 500 ms · p90 900 ms")
    }

    func testPercentilesOfSmallSamples() {
        XCTAssertNil(LatencyStats([]))
        XCTAssertEqual(LatencyStats([700])?.p50Ms, 700)
        XCTAssertEqual(LatencyStats([700])?.p90Ms, 700)
        XCTAssertEqual(LatencyStats([900, 100, 500])?.p50Ms, 500)
        XCTAssertEqual(LatencyStats([900, 100, 500])?.p90Ms, 900)
    }
}

import XCTest
@testable import VoiceCore

final class DataMoverTests: XCTestCase {
    private var base: URL!
    private var source: URL!
    private var destination: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUpWithError() throws {
        let temporary = FileManager.default.temporaryDirectory
        base = temporary.appendingPathComponent("voice-move-\(UUID().uuidString)")
        source = base.appendingPathComponent("old")
        destination = base.appendingPathComponent("new")
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("Recordings/m1"),
            withIntermediateDirectories: true
        )
        try Data("database".utf8).write(to: source.appendingPathComponent("voice.sqlite"))
        try Data(count: 5000).write(to: source.appendingPathComponent("Recordings/m1/mic.m4a"))
        try Data(count: 3000).write(to: source.appendingPathComponent("Recordings/m1/system.m4a"))
        suite = "voice.test.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        defaults.set(source.path, forKey: SettingsKeys.dataRootPath)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: base)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func testMoveCopiesVerifiesSwitchesAndDeletesTheOldCopy() throws {
        let reported = Locked<[Double]>([])
        let paths = try DataMover().move(from: source, to: destination, defaults: defaults) { value in
            reported.withLock { $0.append(value) }
        }

        XCTAssertEqual(paths.root.path, destination.resolvingSymlinksInPath().path)
        XCTAssertEqual(AppPaths.current(defaults: defaults).root.path, paths.root.path)
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("voice.sqlite")),
            Data("database".utf8)
        )
        XCTAssertEqual(DiskUsage.fileCount(at: destination), 3)
        XCTAssertEqual(DiskUsage.bytes(at: destination), 8008)
        XCTAssertFalse(exists(source))
        XCTAssertEqual(reported.withLock { $0 }.last, 1)
    }

    func testAnInterruptedMoveLeavesTheOldRootIntactAndActive() throws {
        struct Interrupted: Error {}
        let count = Locked(0)
        let mover = DataMover { from, target in
            let number = count.withLock { value -> Int in
                value += 1
                return value
            }
            if number == 2 {
                throw Interrupted()
            }
            try FileManager.default.copyItem(at: from, to: target)
        }

        XCTAssertThrowsError(try mover.move(from: source, to: destination, defaults: defaults)) { error in
            XCTAssertTrue(error is Interrupted)
        }

        XCTAssertEqual(defaults.string(forKey: SettingsKeys.dataRootPath), source.path)
        XCTAssertEqual(DiskUsage.fileCount(at: source), 3)
        XCTAssertEqual(DiskUsage.bytes(at: source), 8008)
        XCTAssertFalse(exists(destination), "the partial copy is removed")
    }

    func testAnIncompleteCopyFailsVerification() throws {
        // A copier that silently skips one file.
        let mover = DataMover { from, target in
            if from.lastPathComponent != "system.m4a" {
                try FileManager.default.copyItem(at: from, to: target)
            }
        }
        XCTAssertThrowsError(try mover.move(from: source, to: destination, defaults: defaults)) { error in
            XCTAssertEqual(error as? DataMoveError, .verificationFailed("2 of 3 files were copied"))
        }
        XCTAssertEqual(defaults.string(forKey: SettingsKeys.dataRootPath), source.path)
        XCTAssertEqual(DiskUsage.fileCount(at: source), 3)
    }

    func testATruncatedCopyFailsVerification() throws {
        let mover = DataMover { from, target in
            let data = try Data(contentsOf: from)
            try data.prefix(max(1, data.count / 2)).write(to: target)
        }
        XCTAssertThrowsError(try mover.move(from: source, to: destination, defaults: defaults)) { error in
            guard case .verificationFailed = error as? DataMoveError else {
                return XCTFail("unexpected error \(error)")
            }
        }
        XCTAssertTrue(exists(source.appendingPathComponent("voice.sqlite")))
    }

    func testInvalidDestinationsAreRefusedBeforeAnythingIsCopied() throws {
        let mover = DataMover()
        XCTAssertThrowsError(try mover.move(from: source, to: source, defaults: defaults)) { error in
            XCTAssertEqual(error as? DataMoveError, .sameFolder)
        }
        let inside = source.appendingPathComponent("inside")
        XCTAssertThrowsError(try mover.move(from: source, to: inside, defaults: defaults)) { error in
            XCTAssertEqual(error as? DataMoveError, .nestedFolders)
        }
        XCTAssertThrowsError(try mover.move(from: source, to: base, defaults: defaults)) { error in
            XCTAssertEqual(error as? DataMoveError, .nestedFolders)
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: destination.appendingPathComponent("other.txt"))
        XCTAssertThrowsError(try mover.move(from: source, to: destination, defaults: defaults)) { error in
            XCTAssertEqual(error as? DataMoveError, .destinationNotEmpty)
        }
        XCTAssertTrue(exists(destination.appendingPathComponent("other.txt")))
        XCTAssertEqual(DiskUsage.fileCount(at: source), 3)
    }

    func testAnExistingEmptyDestinationIsKeptWhenTheMoveFails() throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        struct Interrupted: Error {}
        let mover = DataMover { _, _ in throw Interrupted() }
        XCTAssertThrowsError(try mover.move(from: source, to: destination, defaults: defaults))
        XCTAssertTrue(exists(destination))
        XCTAssertEqual(DiskUsage.fileCount(at: destination), 0)
    }
}

/// A value guarded by a lock, for closures that must be `Sendable`.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

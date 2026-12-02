import XCTest
@testable import VoiceCore

/// Writes the files a real download leaves behind, without touching the network.
struct FakeDownloader: WhisperModelDownloading {
    var error: Error?
    var items = ModelManager.requiredItems

    func download(
        variant: String,
        downloadBase: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let folder = downloadBase
            .appendingPathComponent(ModelManager.repoPath)
            .appendingPathComponent(variant)
        for item in items {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(item),
                withIntermediateDirectories: true
            )
        }
        progress(0.5)
        if let error {
            throw error
        }
        progress(1)
        return folder
    }
}

final class ModelManagerTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/tmp")
    private var defaults = UserDefaults.standard
    private var suiteName = ""

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
        suiteName = "voice-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func makeManager(
        downloader: WhisperModelDownloading = FakeDownloader(),
        memoryGB: UInt64 = 8
    ) -> ModelManager {
        ModelManager(
            paths: AppPaths(root: root),
            defaults: defaults,
            downloader: downloader,
            physicalMemory: memoryGB * 1024 * 1024 * 1024
        )
    }

    func testDefaultVariantDependsOnMemory() {
        let gigabyte: UInt64 = 1024 * 1024 * 1024
        XCTAssertEqual(ModelManager.defaultVariant(physicalMemory: 8 * gigabyte), .small)
        XCTAssertEqual(ModelManager.defaultVariant(physicalMemory: 16 * gigabyte - 1), .small)
        XCTAssertEqual(ModelManager.defaultVariant(physicalMemory: 16 * gigabyte), .turbo)
        XCTAssertEqual(ModelManager.defaultVariant(physicalMemory: 64 * gigabyte), .turbo)
    }

    func testKnownVariantsHaveSizes() {
        let manager = makeManager()
        XCTAssertEqual(manager.knownVariants, [.turbo, .small])
        XCTAssertTrue(manager.knownVariants.allSatisfy { $0.sizeBytes > 50_000_000 })
        XCTAssertEqual(WhisperVariant.turbo.name, "openai_whisper-large-v3-v20240930_turbo_632MB")
        XCTAssertFalse(WhisperVariant.small.formattedSize.isEmpty)
    }

    func testNothingIsDownloadedInAnEmptyDirectory() {
        let manager = makeManager()
        XCTAssertFalse(manager.isDownloaded(.small))
        XCTAssertFalse(manager.isDownloaded(.turbo))
    }

    func testDownloadMarksOnlyThatVariantAsDownloaded() async throws {
        let manager = makeManager()
        let folder = try await manager.download(.small)
        XCTAssertEqual(folder, manager.modelFolder(.small))
        XCTAssertTrue(folder.path.hasPrefix(AppPaths(root: root).whisperModelsDir.path))
        XCTAssertTrue(manager.isDownloaded(.small))
        XCTAssertFalse(manager.isDownloaded(.turbo))
    }

    func testFailedOrPartialDownloadIsNotDownloaded() async throws {
        let failing = makeManager(downloader: FakeDownloader(error: URLError(.notConnectedToInternet)))
        do {
            try await failing.download(.small)
            XCTFail("download should throw")
        } catch {
            XCTAssertFalse(failing.isDownloaded(.small))
        }
        // The files are all there but the download never finished, so it does not count.
        XCTAssertTrue(FileManager.default.fileExists(atPath: failing.modelFolder(.small).path))

        try await makeManager().download(.small)
        XCTAssertTrue(failing.isDownloaded(.small))
        let encoder = failing.modelFolder(.small).appendingPathComponent("AudioEncoder.mlmodelc")
        try FileManager.default.removeItem(at: encoder)
        XCTAssertFalse(failing.isDownloaded(.small))
    }

    func testDownloadReportsProgress() async throws {
        let values = ProgressRecorder()
        try await makeManager().download(.small) { values.add($0) }
        XCTAssertEqual(values.all, [0.5, 1])
    }

    func testDeleteRemovesTheModel() async throws {
        let manager = makeManager()
        try await manager.download(.small)
        try manager.delete(.small)
        XCTAssertFalse(manager.isDownloaded(.small))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.modelFolder(.small).path))
        XCTAssertNoThrow(try manager.delete(.small))
    }

    func testSelectedVariantFallsBackToTheDefault() {
        let small = makeManager(memoryGB: 8)
        XCTAssertEqual(small.selectedVariant, .small)
        XCTAssertEqual(makeManager(memoryGB: 32).selectedVariant, .turbo)
        small.selectedVariant = .turbo
        XCTAssertEqual(makeManager(memoryGB: 8).selectedVariant, .turbo)
        defaults.set("not-a-model", forKey: ModelManager.selectedVariantKey)
        XCTAssertEqual(small.selectedVariant, .small)
    }
}

final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []

    func add(_ value: Double) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var all: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

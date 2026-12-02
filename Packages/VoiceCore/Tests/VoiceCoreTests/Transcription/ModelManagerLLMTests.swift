import XCTest
@testable import VoiceCore

/// Writes the files a finished MLX model download leaves behind.
struct FakeLLMDownloader: LLMModelDownloading {
    var error: Error?
    var files = ["config.json", "tokenizer.json", "model.safetensors"]

    func download(repo: String, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        for file in files {
            try Data().write(to: folder.appendingPathComponent(file))
        }
        progress(0.5)
        if let error {
            throw error
        }
        progress(1)
    }
}

final class ModelManagerLLMTests: XCTestCase {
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
        memoryGB: UInt64 = 8,
        llmDownloader: LLMModelDownloading? = FakeLLMDownloader()
    ) -> ModelManager {
        ModelManager(
            paths: AppPaths(root: root),
            defaults: defaults,
            physicalMemory: memoryGB * 1024 * 1024 * 1024,
            llmDownloader: llmDownloader
        )
    }

    func testDefaultLLMDependsOnMemory() {
        let gigabyte: UInt64 = 1024 * 1024 * 1024
        XCTAssertEqual(ModelManager.defaultLLMVariant(physicalMemory: 8 * gigabyte), .llama)
        XCTAssertEqual(ModelManager.defaultLLMVariant(physicalMemory: 16 * gigabyte), .qwen)
        XCTAssertEqual(LLMVariant.qwen.repo, "mlx-community/Qwen3-4B-Instruct-2507-4bit")
        XCTAssertEqual(LLMVariant.llama.repo, "mlx-community/Llama-3.2-3B-Instruct-4bit")
    }

    func testSelectedLLMFallsBackToTheDefault() {
        let manager = makeManager(memoryGB: 8)
        XCTAssertEqual(manager.selectedLLMVariant, .llama)
        manager.selectedLLMVariant = .qwen
        XCTAssertEqual(makeManager(memoryGB: 8).selectedLLMVariant, .qwen)
    }

    func testLLMFolderIsUnderModelsLLM() {
        XCTAssertEqual(
            makeManager().llmFolder(.llama).path,
            root.appendingPathComponent("Models/llm/mlx-community/Llama-3.2-3B-Instruct-4bit").path
        )
    }

    func testLLMDownloadMarksOnlyThatVariantAsDownloaded() async throws {
        let manager = makeManager()
        XCTAssertFalse(manager.isLLMDownloaded(.llama))
        let values = ProgressRecorder()
        try await manager.downloadLLM(.llama) { values.add($0) }
        XCTAssertTrue(manager.isLLMDownloaded(.llama))
        XCTAssertFalse(manager.isLLMDownloaded(.qwen))
        XCTAssertEqual(values.all, [0.5, 1])
    }

    func testFailedOrPartialLLMDownloadIsNotDownloaded() async throws {
        let offline = FakeLLMDownloader(error: URLError(.notConnectedToInternet))
        let failing = makeManager(llmDownloader: offline)
        do {
            try await failing.downloadLLM(.llama)
            XCTFail("Expected the download to throw")
        } catch {
            XCTAssertFalse(failing.isLLMDownloaded(.llama))
        }
        let partial = FakeLLMDownloader(files: ["config.json", "tokenizer.json"])
        let noWeights = makeManager(llmDownloader: partial)
        try await noWeights.downloadLLM(.qwen)
        XCTAssertFalse(noWeights.isLLMDownloaded(.qwen))
    }

    func testDeleteLLMRemovesTheModel() async throws {
        let manager = makeManager()
        try await manager.downloadLLM(.llama)
        try manager.deleteLLM(.llama)
        XCTAssertFalse(manager.isLLMDownloaded(.llama))
        try manager.deleteLLM(.llama)
    }

    func testLLMDownloadWithoutADownloaderThrows() async {
        let manager = makeManager(llmDownloader: nil)
        do {
            try await manager.downloadLLM(.llama)
            XCTFail("Expected the download to throw")
        } catch {
            XCTAssertEqual(error as? ModelManagerError, .noLLMDownloader)
        }
    }
}

import Foundation
import VoiceCore

/// The objects shared by the whole app: paths, the database and the transcription pipeline.
final class AppServices {
    static let shared = AppServices()

    let paths: AppPaths
    let permissions = PermissionsService()
    let models: ModelManager
    /// Nil only if the database could not be opened; the error is logged once here.
    let database: AppDatabase?
    let meetings: MeetingStore?
    private let lock = NSLock()
    private var cachedProcessor: (variant: WhisperVariant, processor: MeetingProcessor)?

    /// Rows still in `recording` are from a crash. This runs inside `init`, so it is over before
    /// anything can start a new recording.
    private static func recoverInterrupted(_ meetings: MeetingStore, paths: AppPaths) {
        do {
            let recovered = try meetings.recoverInterrupted(paths: paths)
            if !recovered.isEmpty {
                Log.app.notice("Recovered \(recovered.count) interrupted recording(s)")
            }
        } catch {
            Log.app.error("Crash recovery failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Opens the database and runs migrations on a background thread, then calls `body` on the main
    /// thread. Launch work goes through here so the menu bar icon never waits for the disk.
    static func whenReady(_ body: @escaping @MainActor (AppServices) -> Void) {
        let started = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let services = shared
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
            Log.app.notice("Services ready in \(elapsedMs) ms")
            DispatchQueue.main.async {
                MainActor.assumeIsolated { body(services) }
            }
        }
    }

    private init() {
        paths = AppPaths.current()
        models = ModelManager(paths: paths, llmDownloader: HubLLMDownloader())
        modelHost = ModelHost(
            source: { [models, paths] in
                let variant = models.selectedVariant
                guard models.isDownloaded(variant) else {
                    return nil
                }
                return (variant.name, WhisperKitTranscriber(models: models, variant: variant, paths: paths))
            },
            idleTimeout: { ModelHost.idleTimeoutSetting() }
        )
        do {
            let database = try AppDatabase(url: paths.databaseURL)
            self.database = database
            let meetings = MeetingStore(database: database)
            self.meetings = meetings
            Self.recoverInterrupted(meetings, paths: paths)
        } catch {
            Log.storage.error("Cannot open the database: \(error.localizedDescription, privacy: .public)")
            database = nil
            meetings = nil
        }
    }

    /// Picks the LLM for notes: the downloaded local model, or a cloud provider the user enabled.
    /// The API key is read from the Keychain, and only when cloud AI is on.
    private(set) lazy var router = LLMRouter(
        apiKey: { CloudKeys.key(for: $0) },
        localClient: { [models, localLLM] in
            let variant = models.selectedLLMVariant
            return models.isLLMDownloaded(variant) ? localLLM.client(for: models.llmFolder(variant)) : nil
        },
        tier: { Licensing.tier }
    )
    private let localLLM = LocalLLMCache()

    /// The one Whisper model in memory, shared by meetings and dictation.
    let modelHost: ModelHost
    private var memoryPressure: DispatchSourceMemoryPressure?

    /// Prewarms the model on AC power and frees it under memory pressure.
    func startModelHost() {
        memoryPressure = modelHost.monitorMemoryPressure()
        Task.detached(priority: .utility) { [modelHost] in
            await modelHost.prewarm()
        }
    }

    /// The transcriber for dictation, or nil while the selected model is not downloaded.
    var dictationTranscriber: Transcriber? {
        guard models.isDownloaded(models.selectedVariant) else {
            return nil
        }
        return QueuedTranscriber(modelHost, jobs: jobs, kind: .dictation)
    }

    /// Serializes transcription and summarization; dictation goes first.
    private(set) lazy var jobs = JobQueue(
        unloadWhisper: { [modelHost] in await modelHost.unload() },
        unloadLLM: { [localLLM] in await localLLM.unload() }
    )

    private(set) lazy var dictations = database.map(DictationStore.init(database:))
    private(set) lazy var rewriter = RewriteService(
        cleaner: { Vocabulary.load().cleaner },
        tier: { Licensing.tier },
        llm: { [router] in router.notesLLM(for: .dictation) }
    )

    /// The transcription pipeline for the selected model, or nil while that model is not downloaded.
    var processor: MeetingProcessor? {
        lock.lock()
        defer { lock.unlock() }
        let variant = models.selectedVariant
        if let cachedProcessor, cachedProcessor.variant == variant {
            return cachedProcessor.processor
        }
        guard let database, models.isDownloaded(variant) else {
            return nil
        }
        let processor = MeetingProcessor(
            paths: paths,
            database: database,
            transcriber: modelHost,
            archiveAudio: true,
            diarizer: FluidAudioDiarizer(paths: paths),
            options: { Vocabulary.transcriptionOptions(tier: Licensing.tier) },
            notesLLM: { [router] in router.notesLLM() },
            jobs: jobs
        )
        cachedProcessor = (variant, processor)
        return processor
    }
}

/// Keeps one `MLXLLMClient` per model folder, so the model is not reloaded for every meeting.
final class LocalLLMCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: (directory: URL, client: MLXLLMClient)?

    func client(for directory: URL) -> MLXLLMClient {
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.directory == directory {
            return cached.client
        }
        let client = MLXLLMClient(directory: directory)
        cached = (directory, client)
        return client
    }

    func unload() async {
        let client = lock.withLock { cached?.client }
        await client?.unload()
    }
}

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
    private var cachedTranscriber: (variant: WhisperVariant, transcriber: WhisperKitTranscriber)?

    private init() {
        paths = AppPaths.current()
        models = ModelManager(paths: paths, llmDownloader: HubLLMDownloader())
        do {
            let database = try AppDatabase(url: paths.databaseURL)
            self.database = database
            meetings = MeetingStore(database: database)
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
        }
    )
    private let localLLM = LocalLLMCache()

    /// One Whisper model in memory, shared by meetings and dictation. Call with `lock` held.
    private func sharedTranscriber(_ variant: WhisperVariant) -> WhisperKitTranscriber {
        if let cachedTranscriber, cachedTranscriber.variant == variant {
            return cachedTranscriber.transcriber
        }
        let transcriber = WhisperKitTranscriber(models: models, variant: variant, paths: paths)
        cachedTranscriber = (variant, transcriber)
        return transcriber
    }

    /// The transcriber for dictation, or nil while the selected model is not downloaded.
    var dictationTranscriber: Transcriber? {
        lock.lock()
        defer { lock.unlock() }
        let variant = models.selectedVariant
        return models.isDownloaded(variant) ? sharedTranscriber(variant) : nil
    }

    /// Frees the Whisper model's memory; it loads again on the next use.
    func unloadTranscriber() async {
        let transcriber = lock.withLock { cachedTranscriber?.transcriber }
        await transcriber?.unload()
    }

    private(set) lazy var dictations = database.map(DictationStore.init(database:))
    private(set) lazy var rewriter = RewriteService(
        cleaner: { Vocabulary.load().cleaner },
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
            transcriber: sharedTranscriber(variant),
            archiveAudio: true,
            diarizer: FluidAudioDiarizer(paths: paths),
            options: { Vocabulary.transcriptionOptions() },
            notesLLM: { [router] in router.notesLLM() }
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
}

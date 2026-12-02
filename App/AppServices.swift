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

    private init() {
        paths = AppPaths.current()
        models = ModelManager(paths: paths)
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
            transcriber: WhisperKitTranscriber(models: models, variant: variant, paths: paths),
            archiveAudio: true,
            diarizer: FluidAudioDiarizer(paths: paths)
        )
        cachedProcessor = (variant, processor)
        return processor
    }
}

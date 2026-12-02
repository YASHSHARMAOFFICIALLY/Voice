import Foundation

/// A transcriber whose model can be loaded ahead of use and freed again.
public protocol HostedModel: Transcriber {
    func load() async throws
    func unload() async
}

public enum ModelHostError: Error, Equatable {
    /// The selected model is not downloaded.
    case noModel
}

/// Owns the one Whisper model in memory. Meetings and dictation both transcribe through it.
///
/// The model loads on first use, is prewarmed shortly after launch on AC power, and is freed
/// after the idle timeout or on a memory-pressure warning. It is never freed while in use.
public actor ModelHost: Transcriber {
    public typealias Source = @Sendable () -> (key: String, model: any HostedModel)?

    public static let prewarmDelay: TimeInterval = 10

    private let source: Source
    private let idleTimeout: @Sendable () -> TimeInterval
    private let clock: SleepClock

    private var current: (key: String, model: any HostedModel)?
    private var loadTask: Task<Void, Error>?
    private var loadID = 0
    /// The unload still running, if any. A new load waits for it.
    private var unloading: Task<Void, Never>?
    private var inFlight = 0
    private var unloadWhenIdle = false
    private var idleTask: Task<Void, Never>?
    private var idleGeneration = 0

    /// How many times a model was loaded.
    public private(set) var loadCount = 0
    public private(set) var unloadCount = 0

    /// - Parameters:
    ///   - source: the selected model and a key naming it, or nil while it is not downloaded.
    ///   - idleTimeout: seconds without use after which the model is freed.
    public init(
        source: @escaping Source,
        idleTimeout: @escaping @Sendable () -> TimeInterval,
        clock: SleepClock = SystemClock()
    ) {
        self.source = source
        self.idleTimeout = idleTimeout
        self.clock = clock
    }

    /// The "keep dictation model warm" setting, in seconds.
    public static func idleTimeoutSetting(_ defaults: UserDefaults = .standard) -> TimeInterval {
        TimeInterval(max(1, defaults.integer(forKey: SettingsKeys.keepModelWarmMinutes)) * 60)
    }

    public var isLoaded: Bool {
        loadTask != nil
    }

    // MARK: Transcriber

    public func transcribe(fileURL: URL, options: TranscriptionOptions) async throws -> [RawSegment] {
        let model = try await acquire()
        defer { release() }
        return try await model.transcribe(fileURL: fileURL, options: options)
    }

    public func transcribe(samples: [Float], options: TranscriptionOptions) async throws -> [RawSegment] {
        let model = try await acquire()
        defer { release() }
        return try await model.transcribe(samples: samples, options: options)
    }

    // MARK: Lifecycle

    /// Loads the model `delay` seconds from now, when the Mac is on AC power then.
    public func prewarm(
        after delay: TimeInterval = ModelHost.prewarmDelay,
        isOnACPower: @Sendable () -> Bool = { PowerSource.isOnACPower }
    ) async {
        do {
            try await clock.sleep(seconds: delay)
        } catch {
            return
        }
        guard isOnACPower(), loadTask == nil else {
            return
        }
        if (try? await acquire()) != nil {
            release()
        }
    }

    /// Frees the model now, or as soon as the work using it is done.
    public func handleMemoryPressure() {
        guard loadTask != nil else {
            return
        }
        if inFlight == 0 {
            Log.transcription.notice("Speech model unloaded: memory pressure")
            unloadNow()
        } else {
            unloadWhenIdle = true
        }
    }

    /// Frees the model to make room for the LLM. It loads again on the next use.
    public func unload() {
        guard loadTask != nil else {
            return
        }
        if inFlight == 0 {
            unloadNow()
        } else {
            unloadWhenIdle = true
        }
    }

    /// Calls `handleMemoryPressure` on system warnings. Keep the returned source alive.
    public nonisolated func monitorMemoryPressure() -> DispatchSourceMemoryPressure {
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            Task { await self?.handleMemoryPressure() }
        }
        pressure.resume()
        return pressure
    }

    /// Waits for an unload in progress. For tests.
    func settle() async {
        await unloading?.value
    }

    // MARK: Internals

    /// Marks the model as in use and returns it loaded. Pair with `release()`.
    private func acquire() async throws -> any HostedModel {
        idleGeneration += 1
        idleTask?.cancel()
        idleTask = nil
        guard let wanted = source() else {
            throw ModelHostError.noModel
        }
        // The user chose another model: switch once nothing is using the old one.
        if let current, current.key != wanted.key, inFlight == 0 {
            unloadNow()
            self.current = nil
        }
        let model = current?.model ?? wanted.model
        if current == nil {
            current = wanted
        }
        inFlight += 1
        if loadTask == nil {
            let pending = unloading
            loadID += 1
            loadCount += 1
            loadTask = Task {
                await pending?.value
                try await model.load()
            }
        }
        let id = loadID
        do {
            try await loadTask?.value
        } catch {
            // Only the failed load is forgotten, not a newer one started meanwhile.
            if loadID == id {
                loadTask = nil
            }
            inFlight -= 1
            throw error
        }
        return model
    }

    private func release() {
        inFlight -= 1
        guard inFlight == 0 else {
            return
        }
        if unloadWhenIdle {
            unloadWhenIdle = false
            Log.transcription.notice("Speech model unloaded: memory pressure")
            unloadNow()
            return
        }
        idleGeneration += 1
        let generation = idleGeneration
        let timeout = idleTimeout()
        idleTask = Task { [clock] in
            do {
                try await clock.sleep(seconds: timeout)
            } catch {
                return
            }
            self.idleFired(generation)
        }
    }

    private func idleFired(_ generation: Int) {
        guard generation == idleGeneration, inFlight == 0, loadTask != nil else {
            return
        }
        Log.transcription.notice("Speech model unloaded: idle")
        unloadNow()
    }

    private func unloadNow() {
        guard inFlight == 0, loadTask != nil, let model = current?.model else {
            return
        }
        loadTask = nil
        unloadCount += 1
        let previous = unloading
        unloading = Task {
            await previous?.value
            await model.unload()
        }
    }
}

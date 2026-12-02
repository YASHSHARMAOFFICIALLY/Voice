import Foundation

/// Heavy work, most urgent first.
public enum JobKind: Int, Comparable, CaseIterable, Sendable {
    case dictation
    case liveChunk
    case postMeeting
    case summarization

    public static func < (lhs: JobKind, rhs: JobKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Runs heavy jobs one at a time, so Whisper and the LLM never compete for the CPU, GPU and
/// memory. A waiting dictation always goes before queued meeting work; a running job is never
/// interrupted.
///
/// On a Mac with 8 GB of RAM or less the two models do not fit in memory together: Whisper is
/// unloaded before a summarization and the LLM right after it.
public actor JobQueue {
    public static let lowMemoryLimit: UInt64 = 8 * 1024 * 1024 * 1024

    private struct Waiter {
        let kind: JobKind
        let order: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private let isLowMemory: Bool
    private let unloadWhisper: @Sendable () async -> Void
    private let unloadLLM: @Sendable () async -> Void
    private var isBusy = false
    private var waiters: [Waiter] = []
    private var nextOrder = 0

    public init(
        physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory,
        unloadWhisper: @escaping @Sendable () async -> Void = {},
        unloadLLM: @escaping @Sendable () async -> Void = {}
    ) {
        isLowMemory = physicalMemory <= Self.lowMemoryLimit
        self.unloadWhisper = unloadWhisper
        self.unloadLLM = unloadLLM
    }

    /// The number of jobs waiting for their turn.
    public var waitingCount: Int {
        waiters.count
    }

    /// Runs `work` when its turn comes and returns its result.
    public func run<T: Sendable>(
        _ kind: JobKind,
        _ work: @Sendable () async throws -> T
    ) async rethrows -> T {
        await waitForTurn(kind)
        defer { finish() }
        let unloadsModels = isLowMemory && kind == .summarization
        if unloadsModels {
            await unloadWhisper()
        }
        do {
            let result = try await work()
            if unloadsModels {
                await unloadLLM()
            }
            return result
        } catch {
            if unloadsModels {
                await unloadLLM()
            }
            throw error
        }
    }

    private func waitForTurn(_ kind: JobKind) async {
        guard isBusy else {
            isBusy = true
            return
        }
        nextOrder += 1
        let order = nextOrder
        await withCheckedContinuation { continuation in
            waiters.append(Waiter(kind: kind, order: order, continuation: continuation))
        }
    }

    /// Hands the queue to the most urgent waiter; among equals, the one that came first.
    private func finish() {
        let next = waiters.indices.min { lhs, rhs in
            (waiters[lhs].kind, waiters[lhs].order) < (waiters[rhs].kind, waiters[rhs].order)
        }
        guard let next else {
            isBusy = false
            return
        }
        waiters.remove(at: next).continuation.resume()
    }
}

extension Optional where Wrapped == JobQueue {
    /// Runs `work` through the queue when there is one, and directly otherwise.
    func runQueued<T: Sendable>(
        _ kind: JobKind,
        _ work: @Sendable () async throws -> T
    ) async throws -> T {
        guard let self else {
            return try await work()
        }
        return try await self.run(kind, work)
    }
}

/// A transcriber whose every call waits its turn in the job queue.
public struct QueuedTranscriber: Transcriber {
    private let transcriber: Transcriber
    private let jobs: JobQueue
    private let kind: JobKind

    public init(_ transcriber: Transcriber, jobs: JobQueue, kind: JobKind) {
        self.transcriber = transcriber
        self.jobs = jobs
        self.kind = kind
    }

    public func transcribe(fileURL: URL, options: TranscriptionOptions) async throws -> [RawSegment] {
        try await jobs.run(kind) { try await transcriber.transcribe(fileURL: fileURL, options: options) }
    }

    public func transcribe(samples: [Float], options: TranscriptionOptions) async throws -> [RawSegment] {
        try await jobs.run(kind) { try await transcriber.transcribe(samples: samples, options: options) }
    }
}

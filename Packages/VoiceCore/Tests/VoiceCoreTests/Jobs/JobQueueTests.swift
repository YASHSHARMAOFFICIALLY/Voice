import XCTest
@testable import VoiceCore

final class JobQueueTests: XCTestCase {
    private let log = Locked<[String]>([])
    private let eightGB: UInt64 = 8 * 1024 * 1024 * 1024

    private func record(_ entry: String) {
        log.withLock { $0.append(entry) }
    }

    private func entries() -> [String] {
        log.withLock { $0 }
    }

    /// A job that holds the queue until `release()`.
    private final class Gate: @unchecked Sendable {
        private let state = Locked<(isOpen: Bool, waiter: CheckedContinuation<Void, Never>?)>((false, nil))
        let started = Locked(false)

        func wait() async {
            started.withLock { $0 = true }
            await withCheckedContinuation { continuation in
                let isOpen = state.withLock { value -> Bool in
                    if !value.isOpen {
                        value.waiter = continuation
                    }
                    return value.isOpen
                }
                if isOpen {
                    continuation.resume()
                }
            }
        }

        func release() {
            let waiter = state.withLock { value -> CheckedContinuation<Void, Never>? in
                value.isOpen = true
                defer { value.waiter = nil }
                return value.waiter
            }
            waiter?.resume()
        }
    }

    private func waitFor(_ what: String, _ condition: () async -> Bool) async {
        for _ in 0..<400 {
            if await condition() {
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("timed out waiting for \(what)")
    }

    /// Starts a blocking job, queues `kinds` behind it in that order, then lets everything run.
    private func runQueued(_ kinds: [(JobKind, String)], on queue: JobQueue) async {
        let gate = Gate()
        let first = Task {
            await queue.run(.postMeeting) {
                await gate.wait()
                self.record("running")
            }
        }
        await waitFor("the first job") { gate.started.withLock { $0 } }
        var tasks: [Task<Void, Never>] = []
        for (index, (kind, name)) in kinds.enumerated() {
            tasks.append(Task {
                await queue.run(kind) { self.record(name) }
            })
            // Enqueue in a known order.
            await waitFor("job \(name) to queue") { await queue.waitingCount == index + 1 }
        }
        gate.release()
        await first.value
        for task in tasks {
            await task.value
        }
    }

    func testJobsRunOneAtATime() async {
        let queue = JobQueue()
        let active = Locked(0)
        let maxActive = Locked(0)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<10 {
                group.addTask {
                    await queue.run(.liveChunk) {
                        let now = active.withLock { value -> Int in
                            value += 1
                            return value
                        }
                        maxActive.withLock { $0 = max($0, now) }
                        try? await Task.sleep(nanoseconds: 2_000_000)
                        active.withLock { $0 -= 1 }
                    }
                }
            }
        }
        XCTAssertEqual(maxActive.withLock { $0 }, 1)
    }

    func testQueuedJobsRunInPriorityOrder() async {
        await runQueued(
            [
                (.summarization, "summarize"),
                (.postMeeting, "post"),
                (.liveChunk, "live"),
                (.dictation, "dictate")
            ],
            on: JobQueue()
        )
        XCTAssertEqual(entries(), ["running", "dictate", "live", "post", "summarize"])
    }

    func testDictationJumpsAheadOfQueuedSummarization() async {
        await runQueued(
            [(.summarization, "summarize 1"), (.summarization, "summarize 2"), (.dictation, "dictate")],
            on: JobQueue()
        )
        XCTAssertEqual(entries(), ["running", "dictate", "summarize 1", "summarize 2"])
    }

    func testEqualPrioritiesRunInArrivalOrder() async {
        await runQueued(
            [(.liveChunk, "a"), (.liveChunk, "b"), (.liveChunk, "c")],
            on: JobQueue()
        )
        XCTAssertEqual(entries(), ["running", "a", "b", "c"])
    }

    func testARunningJobIsNotInterrupted() async {
        // "running" is recorded only after the gate opens, yet it still comes before the dictation.
        await runQueued([(.dictation, "dictate")], on: JobQueue())
        XCTAssertEqual(entries(), ["running", "dictate"])
    }

    func testResultsAndErrorsPassThroughAndTheQueueKeepsGoing() async throws {
        struct Failure: Error {}
        let queue = JobQueue()
        let value = await queue.run(.dictation) { 42 }
        XCTAssertEqual(value, 42)
        do {
            try await queue.run(.dictation) { throw Failure() }
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error is Failure)
        }
        let after = await queue.run(.dictation) { "still works" }
        XCTAssertEqual(after, "still works")
    }

    private func makeQueue(memory: UInt64) -> JobQueue {
        JobQueue(
            physicalMemory: memory,
            unloadWhisper: { self.record("unload whisper") },
            unloadLLM: { self.record("unload llm") }
        )
    }

    func testOn8GBWhisperIsUnloadedBeforeSummarizingAndTheLLMAfter() async {
        let queue = makeQueue(memory: eightGB)
        await queue.run(.summarization) { self.record("summarize") }
        XCTAssertEqual(entries(), ["unload whisper", "summarize", "unload llm"])
    }

    func testOn8GBOtherJobsUnloadNothing() async {
        let queue = makeQueue(memory: eightGB)
        await queue.run(.dictation) { self.record("dictate") }
        await queue.run(.liveChunk) { self.record("live") }
        await queue.run(.postMeeting) { self.record("post") }
        XCTAssertEqual(entries(), ["dictate", "live", "post"])
    }

    func testOn8GBTheLLMIsUnloadedEvenWhenSummarizingFails() async {
        struct Failure: Error {}
        let queue = makeQueue(memory: eightGB)
        try? await queue.run(.summarization) {
            self.record("summarize")
            throw Failure()
        }
        XCTAssertEqual(entries(), ["unload whisper", "summarize", "unload llm"])
    }

    func testWithMoreMemoryNothingIsUnloaded() async {
        let queue = makeQueue(memory: 16 * 1024 * 1024 * 1024)
        await queue.run(.summarization) { self.record("summarize") }
        XCTAssertEqual(entries(), ["summarize"])
    }

    func testOn8GBADictationWaitingBehindASummarizationRunsAfterTheLLMIsUnloaded() async {
        let queue = makeQueue(memory: eightGB)
        let gate = Gate()
        let summary = Task {
            await queue.run(.summarization) {
                await gate.wait()
                self.record("summarize")
            }
        }
        await waitFor("the summarization") { gate.started.withLock { $0 } }
        let dictation = Task { await queue.run(.dictation) { self.record("dictate") } }
        await waitFor("the dictation to queue") { await queue.waitingCount == 1 }
        gate.release()
        await summary.value
        await dictation.value
        XCTAssertEqual(entries(), ["unload whisper", "summarize", "unload llm", "dictate"])
    }

    func testQueuedTranscriberGoesThroughTheQueue() async throws {
        let queue = makeQueue(memory: eightGB)
        let model = FakeHostedModel(name: "whisper", events: log)
        let transcriber = QueuedTranscriber(model, jobs: queue, kind: .dictation)
        let gate = Gate()
        let summary = Task {
            await queue.run(.summarization) {
                await gate.wait()
                self.record("summarize")
            }
        }
        await waitFor("the summarization") { gate.started.withLock { $0 } }
        let dictation = Task { try await transcriber.transcribe(samples: [0], options: .init()) }
        await waitFor("the dictation to queue") { await queue.waitingCount == 1 }
        gate.release()
        await summary.value
        let segments = try await dictation.value
        XCTAssertEqual(segments.map(\.text), ["whisper"])
        XCTAssertEqual(entries(), ["unload whisper", "summarize", "unload llm", "transcribe whisper"])
    }
}

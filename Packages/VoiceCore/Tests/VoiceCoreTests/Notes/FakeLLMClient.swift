import Foundation
@testable import VoiceCore

/// Returns canned replies in order and records every request.
final class FakeLLMClient: LLMClient, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<String, Error>]
    private var recorded: [LLMRequest] = []
    private let delay: Duration?

    init(_ replies: [String], delay: Duration? = nil) {
        self.replies = replies.map { .success($0) }
        self.delay = delay
    }

    init(results: [Result<String, Error>]) {
        replies = results
        delay = nil
    }

    var requests: [LLMRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func complete(_ request: LLMRequest) async throws -> String {
        if let delay {
            try await Task.sleep(for: delay)
        }
        let reply: Result<String, Error> = lock.withLock {
            recorded.append(request)
            let exhausted = LLMError.badResponse("no more fake replies")
            return replies.isEmpty ? .failure(exhausted) : replies.removeFirst()
        }
        return try reply.get()
    }
}

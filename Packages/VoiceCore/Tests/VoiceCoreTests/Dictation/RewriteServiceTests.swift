import XCTest
@testable import VoiceCore

final class RewriteServiceTests: XCTestCase {
    private func service(_ client: FakeLLMClient?, timeout: Duration = .seconds(8)) -> RewriteService {
        RewriteService(timeout: timeout) {
            client.map { NotesLLM(client: $0, provider: "local", maxChunkTokens: 2500) }
        }
    }

    func testRawBypassesEverything() async {
        let client = FakeLLMClient(["should not be used"])
        let input = "  um so this is  raw new line text "
        let result = await service(client).rewrite(input, mode: .raw)
        XCTAssertEqual(result, RewriteResult(text: input))
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testCleanUsesOnlyTheCleaner() async {
        let client = FakeLLMClient(["should not be used"])
        let result = await service(client).rewrite("um so this is a test", mode: .clean)
        XCTAssertEqual(result, RewriteResult(text: "So this is a test."))
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testEmailUsesTheEmailPromptOnTheCleanedText() async {
        let client = FakeLLMClient(["Hi Asha,\n\nThe report is ready."])
        let result = await service(client).rewrite("um hi asha the report is ready", mode: .email)

        XCTAssertEqual(result.text, "Hi Asha,\n\nThe report is ready.")
        XCTAssertFalse(result.rewriteSkipped)
        XCTAssertEqual(result.provider, "local")
        XCTAssertEqual(client.requests.count, 1)
        let request = client.requests[0]
        XCTAssertEqual(request.system, Prompts.rewriteSystem(.email))
        XCTAssertTrue(request.system.contains("email"))
        XCTAssertEqual(request.user, Prompts.rewriteUser("Hi asha the report is ready."))
        XCTAssertFalse(request.wantsJSON)
    }

    func testBulletsUsesTheBulletsPrompt() async {
        let client = FakeLLMClient(["```\n- Milk\n- Eggs\n```"])
        let result = await service(client).rewrite("buy milk and eggs", mode: .bullets)
        XCTAssertEqual(result.text, "- Milk\n- Eggs")
        XCTAssertEqual(client.requests.first?.system, Prompts.rewriteSystem(.bullets))
        XCTAssertNotEqual(Prompts.rewriteSystem(.bullets), Prompts.rewriteSystem(.email))
    }

    func testTimeoutFallsBackToTheCleanedText() async {
        let client = FakeLLMClient(["too late"], delay: .seconds(5))
        let started = Date()
        let result = await service(client, timeout: .milliseconds(50))
            .rewrite("um please send the file", mode: .email)

        XCTAssertEqual(result, RewriteResult(text: "Please send the file.", rewriteSkipped: true))
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testAnLLMErrorFallsBackToTheCleanedText() async {
        let client = FakeLLMClient(results: [.failure(LLMError.rateLimited)])
        let result = await service(client).rewrite("send the file", mode: .bullets)
        XCTAssertEqual(result, RewriteResult(text: "Send the file.", rewriteSkipped: true))
    }

    func testAnEmptyReplyFallsBackToTheCleanedText() async {
        let result = await service(FakeLLMClient(["  \n"])).rewrite("send the file", mode: .email)
        XCTAssertEqual(result, RewriteResult(text: "Send the file.", rewriteSkipped: true))
    }

    func testNoLLMFallsBackToTheCleanedText() async {
        let result = await service(nil).rewrite("send the file", mode: .email)
        XCTAssertEqual(result, RewriteResult(text: "Send the file.", rewriteSkipped: true))
    }

    func testNothingSaidNeedsNoLLM() async {
        let client = FakeLLMClient(["unused"])
        let result = await service(client).rewrite("um", mode: .email)
        XCTAssertEqual(result, RewriteResult(text: ""))
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testCustomReplacementsReachTheCleaner() async {
        let cleaner = TextCleaner(replacements: ["voice app": "Voice"])
        let service = RewriteService(cleaner: { cleaner }, llm: { nil })
        let result = await service.rewrite("open the voice app", mode: .clean)
        XCTAssertEqual(result.text, "Open the Voice.")
    }

    func testFreeTierFallsBackToCleanWithoutAskingTheLLM() async {
        let client = FakeLLMClient(["Hi Asha,\n\nThe report is ready."])
        let service = RewriteService(
            tier: { .free },
            llm: { NotesLLM(client: client, provider: "local", maxChunkTokens: 2500) }
        )
        for mode in [DictationMode.email, .bullets] {
            let result = await service.rewrite("um hi asha the report is ready", mode: mode)
            XCTAssertEqual(result.text, "Hi asha the report is ready.")
            XCTAssertFalse(result.rewriteSkipped)
            XCTAssertNil(result.provider)
        }
        XCTAssertTrue(client.requests.isEmpty)
    }

    func testFreeTierKeepsRawAndClean() async {
        let service = RewriteService(tier: { .free }, llm: { nil })
        let raw = await service.rewrite(" um raw ", mode: .raw)
        XCTAssertEqual(raw.text, " um raw ")
        let clean = await service.rewrite("um this is clean", mode: .clean)
        XCTAssertEqual(clean.text, "This is clean.")
    }

    func testTheModeIsSticky() throws {
        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(DictationMode.load(defaults), .clean)
        DictationMode.bullets.save(defaults)
        XCTAssertEqual(DictationMode.load(defaults), .bullets)
        defaults.set("nonsense", forKey: DictationMode.defaultsKey)
        XCTAssertEqual(DictationMode.load(defaults), .clean)
    }

    func testTidy() {
        XCTAssertEqual(RewriteService.tidy("\"Hello there.\""), "Hello there.")
        XCTAssertEqual(RewriteService.tidy("She said \"hi\" and \"bye\""), "She said \"hi\" and \"bye\"")
        XCTAssertEqual(RewriteService.tidy("```markdown\n- a\n```\n"), "- a")
    }
}

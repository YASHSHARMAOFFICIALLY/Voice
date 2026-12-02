import XCTest
@testable import VoiceCore

private final class MemorySecrets: SecretStore, @unchecked Sendable {
    private let values = Locked<[String: String]>([:])

    func set(_ value: String, for key: String) throws {
        values.withLock { $0[key] = value }
    }

    func get(_ key: String) throws -> String? {
        values.withLock { $0[key] }
    }

    func delete(_ key: String) throws {
        values.withLock { $0[key] = nil }
    }

    var isEmpty: Bool {
        values.withLock { $0.isEmpty }
    }
}

final class LicenseServiceTests: XCTestCase {
    private let config = LicenseConfig(
        host: LicenseConfig.testHost,
        businessID: "bus_1",
        productIDs: ["pdt_month", "pdt_year", "pdt_life"]
    )
    private let day: TimeInterval = 24 * 60 * 60
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults!
    private var suite = ""
    private var secrets = MemorySecrets()
    private var clock = Locked(Date(timeIntervalSince1970: 1_800_000_000))

    override func setUp() {
        suite = "license-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        secrets = MemorySecrets()
        clock = Locked(start)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func service(_ session: URLSession, secrets: SecretStore? = nil) -> LicenseService {
        let clock = clock
        return LicenseService(
            config: config,
            secrets: secrets ?? self.secrets,
            defaults: defaults,
            session: session,
            deviceModel: "Mac16,1",
            now: { clock.withLock { $0 } }
        )
    }

    private func advance(days: Double) {
        clock.withLock { $0 = $0.addingTimeInterval(days * 24 * 60 * 60) }
    }

    private func activationJSON(business: String = "bus_1", product: String = "pdt_year") -> String {
        #"{"id":"lki_123","business_id":"\#(business)","license_key_id":"lic_1","name":"x","#
            + #""product":{"product_id":"\#(product)","name":"Voice Pro"}}"#
    }

    private func path(_ request: URLRequest) -> String {
        request.url?.path ?? ""
    }

    /// Activation succeeds, then every later request gets `later`.
    private func activated(
        then later: @escaping (URLRequest) -> StubURLProtocol.Stub
    ) async throws -> LicenseService {
        let json = activationJSON()
        let service = service(StubURLProtocol.session { request in
            request.url?.path == "/licenses/activate"
                ? StubURLProtocol.Stub(status: 201, body: Data(json.utf8))
                : later(request)
        })
        try await service.activate("KEY-1234")
        return service
    }

    private func assertActivateThrows(
        _ expected: LicenseError,
        _ service: LicenseService,
        line: UInt = #line
    ) async {
        do {
            try await service.activate("KEY-1234")
            XCTFail("expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? LicenseError, expected, line: line)
        }
    }

    func testStartsFree() {
        let service = service(StubURLProtocol.respond(json: "{}"))
        XCTAssertEqual(service.status, .notActivated)
        XCTAssertEqual(service.tier, .free)
        XCTAssertNil(service.maskedKey)
    }

    func testActivateSuccess() async throws {
        let service = service(StubURLProtocol.respond(status: 201, json: activationJSON()))
        try await service.activate("  KEY-1234 \n")

        XCTAssertEqual(service.tier, .pro)
        XCTAssertEqual(service.status, .active(lastValidated: start))
        XCTAssertEqual(service.maskedKey, "••••1234")
        XCTAssertEqual(try secrets.get(LicenseService.keyAccount), "KEY-1234")
        XCTAssertEqual(try secrets.get(LicenseService.instanceAccount), "lki_123")
        // The key is never written to UserDefaults.
        let stored = defaults.persistentDomain(forName: suite) ?? [:]
        XCTAssertFalse(stored.values.contains { ($0 as? String)?.contains("KEY-1234") == true })

        let sent = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(sent.url?.absoluteString, "https://test.dodopayments.com/licenses/activate")
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertNil(sent.value(forHTTPHeaderField: "Authorization"))
        let body = StubURLProtocol.body(of: sent)
        XCTAssertEqual(body["license_key"] as? String, "KEY-1234")
        let name = try XCTUnwrap(body["name"] as? String)
        XCTAssertTrue(name.hasPrefix("Mac16,1 "))
        XCTAssertEqual(Set(body.keys), ["license_key", "name"])
    }

    func testWrongProductIsRejectedAndTheSeatIsReturned() async throws {
        let json = activationJSON(product: "pdt_other")
        let service = service(StubURLProtocol.respond(status: 201, json: json))
        await assertActivateThrows(.wrongProduct, service)

        XCTAssertEqual(service.tier, .free)
        XCTAssertTrue(secrets.isEmpty)
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests.map(path), ["/licenses/activate", "/licenses/deactivate"])
        let body = StubURLProtocol.body(of: requests[1])
        XCTAssertEqual(body["license_key_instance_id"] as? String, "lki_123")
    }

    func testWrongBusinessIsRejected() async {
        let json = activationJSON(business: "bus_evil")
        let service = service(StubURLProtocol.respond(status: 201, json: json))
        await assertActivateThrows(.wrongProduct, service)
        XCTAssertEqual(service.tier, .free)
    }

    func testActivationErrorsAreMapped() async {
        let cases: [(Int, LicenseError)] = [
            (403, .inactive), (404, .notFound), (422, .activationLimitReached), (500, .badResponse)
        ]
        for (status, expected) in cases {
            await assertActivateThrows(expected, service(StubURLProtocol.respond(status: status, json: "{}")))
        }
        let offline = StubURLProtocol.session { _ in
            StubURLProtocol.Stub(error: URLError(.notConnectedToInternet))
        }
        await assertActivateThrows(.network, service(offline))
        await assertActivateThrows(.badResponse, service(StubURLProtocol.respond(status: 201, json: "{}")))
        XCTAssertTrue(secrets.isEmpty)
    }

    func testUnconfiguredBuildCannotActivate() async {
        let service = LicenseService(
            config: LicenseConfig(businessID: "", productIDs: []),
            secrets: secrets,
            defaults: defaults,
            session: StubURLProtocol.respond(json: "{}")
        )
        XCTAssertFalse(service.isConfigured)
        await assertActivateThrows(.notConfigured, service)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testRevalidatesOnlyAfterSevenDays() async throws {
        let service = try await activated { _ in
            StubURLProtocol.Stub(body: Data(#"{"valid":true}"#.utf8))
        }
        advance(days: 6)
        await service.refresh()
        XCTAssertEqual(StubURLProtocol.requests.count, 1)

        advance(days: 1)
        await service.refresh()
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests.map(path), ["/licenses/activate", "/licenses/validate"])
        let body = StubURLProtocol.body(of: requests[1])
        XCTAssertEqual(body["license_key"] as? String, "KEY-1234")
        XCTAssertEqual(body["license_key_instance_id"] as? String, "lki_123")
        XCTAssertEqual(service.status, .active(lastValidated: start.addingTimeInterval(7 * day)))
    }

    func testExpiredOrDisabledKeyGivesFree() async throws {
        let service = try await activated { _ in
            StubURLProtocol.Stub(body: Data(#"{"valid":false}"#.utf8))
        }
        advance(days: 7)
        let status = await service.refresh()
        XCTAssertEqual(status, .rejected)
        XCTAssertEqual(service.tier, .free)
    }

    func testRejectedKeyComesBackWhenValidAgain() async throws {
        let valid = Locked(false)
        let service = try await activated { _ in
            let body = valid.withLock { $0 } ? #"{"valid":true}"# : #"{"valid":false}"#
            return StubURLProtocol.Stub(body: Data(body.utf8))
        }
        advance(days: 7)
        await service.refresh()
        XCTAssertEqual(service.tier, .free)

        // The subscription was renewed: the next check, even the same day, restores Pro.
        valid.withLock { $0 = true }
        await service.refresh()
        XCTAssertEqual(service.tier, .pro)
    }

    func testOfflineOnDay29StaysPro() async throws {
        let service = try await activated { _ in
            StubURLProtocol.Stub(error: URLError(.notConnectedToInternet))
        }
        advance(days: 29)
        let status = await service.refresh()
        XCTAssertEqual(status, .active(lastValidated: start))
        XCTAssertEqual(service.tier, .pro)
        XCTAssertEqual(StubURLProtocol.requests.count, 2)
    }

    func testOfflineOnDay31GivesFree() async throws {
        let service = try await activated { _ in
            StubURLProtocol.Stub(error: URLError(.notConnectedToInternet))
        }
        advance(days: 31)
        let status = await service.refresh()
        XCTAssertEqual(status, .graceExpired)
        XCTAssertEqual(service.tier, .free)
        // The key is kept, so Pro returns as soon as a check succeeds.
        XCTAssertNotNil(service.maskedKey)
    }

    func testServerErrorDoesNotDowngrade() async throws {
        let service = try await activated { _ in StubURLProtocol.Stub(status: 500) }
        advance(days: 10)
        await service.refresh()
        XCTAssertEqual(service.tier, .pro)
    }

    func testDeactivateClearsTheSecretsAndCallsDodo() async throws {
        let service = try await activated { _ in StubURLProtocol.Stub(status: 200) }
        try await service.deactivate()

        XCTAssertTrue(secrets.isEmpty)
        XCTAssertEqual(service.status, .notActivated)
        XCTAssertEqual(service.tier, .free)
        XCTAssertNil(defaults.object(forKey: SettingsKeys.licenseLastValidated))
        let last = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(path(last), "/licenses/deactivate")
        XCTAssertEqual(StubURLProtocol.body(of: last)["license_key_instance_id"] as? String, "lki_123")
    }

    func testDeactivateOfflineKeepsTheLicense() async throws {
        let service = try await activated { _ in
            StubURLProtocol.Stub(error: URLError(.notConnectedToInternet))
        }
        do {
            try await service.deactivate()
            XCTFail("expected a network error")
        } catch {
            XCTAssertEqual(error as? LicenseError, .network)
        }
        XCTAssertEqual(service.tier, .pro)
    }

    func testDeactivateClearsTheRealKeychain() async throws {
        let keychain = KeychainStore(service: "com.example.voice.tests.\(UUID().uuidString)")
        do {
            try keychain.set("probe", for: "probe")
            try keychain.delete("probe")
        } catch {
            throw XCTSkip("No usable Keychain here: \(error)")
        }
        let json = activationJSON()
        let service = service(
            StubURLProtocol.session { request in
                request.url?.path == "/licenses/activate"
                    ? StubURLProtocol.Stub(status: 201, body: Data(json.utf8))
                    : StubURLProtocol.Stub(status: 200)
            },
            secrets: keychain
        )
        try await service.activate("KEY-1234")
        XCTAssertEqual(try keychain.get(LicenseService.keyAccount), "KEY-1234")

        try await service.deactivate()
        XCTAssertNil(try keychain.get(LicenseService.keyAccount))
        XCTAssertNil(try keychain.get(LicenseService.instanceAccount))
    }
}

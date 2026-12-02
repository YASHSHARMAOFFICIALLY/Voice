import Foundation

/// Where and what to check a license against. The values come from the xcconfig (M11.6).
public struct LicenseConfig: Equatable, Sendable {
    public static let liveHost = "https://live.dodopayments.com"
    public static let testHost = "https://test.dodopayments.com"

    public var host: String
    public var businessID: String
    /// Dodo Payments has no variants: monthly, yearly and lifetime are separate products.
    public var productIDs: [String]

    public init(host: String = LicenseConfig.liveHost, businessID: String, productIDs: [String]) {
        self.host = host
        self.businessID = businessID
        self.productIDs = productIDs
    }

    /// False for builds without the Dodo Payments IDs; such builds cannot activate a key.
    public var isComplete: Bool {
        !businessID.isEmpty && !productIDs.isEmpty && URL(string: host)?.scheme == "https"
    }
}

public enum LicenseError: Error, Equatable, Sendable {
    /// This build has no Dodo Payments IDs.
    case notConfigured
    /// 403: the key is disabled, expired or refunded.
    case inactive
    /// 404: no such key.
    case notFound
    /// 422: the key is already active on its maximum number of Macs.
    case activationLimitReached
    /// The key is real but belongs to another product or seller.
    case wrongProduct
    case network
    case badResponse
    case keychain

    public var message: String {
        switch self {
        case .notConfigured:
            return "This build cannot activate licenses."
        case .inactive:
            return "This license key is no longer active."
        case .notFound:
            return "That license key was not found. Check it and try again."
        case .activationLimitReached:
            return "This key is already active on its maximum number of Macs. Deactivate one first."
        case .wrongProduct:
            return "That key is for a different product."
        case .network:
            return "Could not reach the license server. Check your connection and try again."
        case .badResponse:
            return "The license server gave an unexpected answer. Try again later."
        case .keychain:
            return "Could not save the license in the Keychain."
        }
    }
}

public enum LicenseStatus: Equatable, Sendable {
    case notActivated
    /// Pro. `lastValidated` is when Dodo Payments last confirmed the key.
    case active(lastValidated: Date)
    /// The key was rejected at the last check: expired, disabled or refunded.
    case rejected
    /// Activated, but not confirmed for more than 30 days.
    case graceExpired

    public var tier: Tier {
        if case .active = self {
            return .pro
        }
        return .free
    }
}

/// Activates, checks and deactivates a license key with Dodo Payments' public license endpoints,
/// which need no API key. The only data sent is the license key, the instance ID and an
/// activation name (Mac model plus a random install ID).
///
/// The key and instance ID live in the Keychain. Pro lasts 30 days from the last successful
/// check, so being offline never downgrades a user inside that period.
public final class LicenseService: @unchecked Sendable {
    public static let revalidateInterval: TimeInterval = 7 * 24 * 60 * 60
    public static let offlineGrace: TimeInterval = 30 * 24 * 60 * 60
    public static let keyAccount = "license.key"
    public static let instanceAccount = "license.instanceID"

    private let config: LicenseConfig
    private let secrets: SecretStore
    private let defaults: UserDefaults
    private let session: URLSession
    private let now: @Sendable () -> Date
    private let deviceModel: String

    public init(
        config: LicenseConfig,
        secrets: SecretStore,
        defaults: UserDefaults = .standard,
        session: URLSession = LicenseService.makeSession(),
        deviceModel: String = LicenseService.macModel(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.config = config
        self.secrets = secrets
        self.defaults = defaults
        self.session = session
        self.deviceModel = deviceModel
        self.now = now
    }

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }

    public static func macModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else {
            return "Mac"
        }
        var bytes = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        return String(cString: bytes)
    }

    public var isConfigured: Bool {
        config.isComplete
    }

    // MARK: State

    private struct Stored {
        var key: String
        var instanceID: String
    }

    /// The Keychain is read once; `tier` is asked for often.
    private let cache = Locked<Stored??>(nil)

    private var stored: Stored? {
        cache.withLock { cached in
            if let cached {
                return cached
            }
            var loaded: Stored?
            if let key = try? secrets.get(Self.keyAccount),
               let instanceID = try? secrets.get(Self.instanceAccount) {
                loaded = Stored(key: key, instanceID: instanceID)
            }
            cached = .some(loaded)
            return loaded
        }
    }

    public var status: LicenseStatus {
        guard stored != nil else {
            return .notActivated
        }
        if defaults.bool(forKey: SettingsKeys.licenseRejected) {
            return .rejected
        }
        let seconds = defaults.double(forKey: SettingsKeys.licenseLastValidated)
        guard seconds > 0 else {
            return .graceExpired
        }
        let lastValidated = Date(timeIntervalSince1970: seconds)
        guard now().timeIntervalSince(lastValidated) <= Self.offlineGrace else {
            return .graceExpired
        }
        return .active(lastValidated: lastValidated)
    }

    public var tier: Tier {
        status.tier
    }

    /// The last characters of the stored key, for the status line. Never the whole key.
    public var maskedKey: String? {
        stored.map { "••••" + $0.key.suffix(4) }
    }

    private func markValidated() {
        defaults.set(now().timeIntervalSince1970, forKey: SettingsKeys.licenseLastValidated)
        defaults.set(false, forKey: SettingsKeys.licenseRejected)
    }

    private func clear() throws {
        cache.withLock { $0 = nil }
        do {
            try secrets.delete(Self.keyAccount)
            try secrets.delete(Self.instanceAccount)
        } catch {
            throw LicenseError.keychain
        }
        defaults.removeObject(forKey: SettingsKeys.licenseLastValidated)
        defaults.removeObject(forKey: SettingsKeys.licenseRejected)
    }

    private var activationName: String {
        var installID = defaults.string(forKey: SettingsKeys.licenseInstallID) ?? ""
        if installID.isEmpty {
            installID = String(UUID().uuidString.prefix(8))
            defaults.set(installID, forKey: SettingsKeys.licenseInstallID)
        }
        return "\(deviceModel) \(installID)"
    }

    // MARK: Dodo Payments

    /// Activates `key` on this Mac and stores it. Throws a `LicenseError`.
    public func activate(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard config.isComplete else {
            throw LicenseError.notConfigured
        }
        guard !key.isEmpty else {
            throw LicenseError.notFound
        }
        let body = ["license_key": key, "name": activationName]
        let (status, data) = try await post("/licenses/activate", body)
        switch status {
        case 200, 201:
            break
        case 403:
            throw LicenseError.inactive
        case 404:
            throw LicenseError.notFound
        case 422:
            throw LicenseError.activationLimitReached
        default:
            throw LicenseError.badResponse
        }
        guard let activation = try? JSONDecoder().decode(DodoActivation.self, from: data) else {
            throw LicenseError.badResponse
        }
        guard activation.business_id == config.businessID,
              config.productIDs.contains(activation.product.product_id) else {
            // Give the seat back: the key is someone else's product.
            _ = try? await post(
                "/licenses/deactivate",
                ["license_key": key, "license_key_instance_id": activation.id]
            )
            throw LicenseError.wrongProduct
        }
        cache.withLock { $0 = nil }
        do {
            try secrets.set(key, for: Self.keyAccount)
            try secrets.set(activation.id, for: Self.instanceAccount)
        } catch {
            throw LicenseError.keychain
        }
        markValidated()
        Log.licensing.notice("License activated")
    }

    /// Checks the stored license again when the last check is at least 7 days old, or `force` is
    /// set. A network failure changes nothing: the grace period decides.
    @discardableResult
    public func refresh(force: Bool = false) async -> LicenseStatus {
        guard let stored, config.isComplete else {
            return status
        }
        let last = Date(timeIntervalSince1970: defaults.double(forKey: SettingsKeys.licenseLastValidated))
        let isDue = now().timeIntervalSince(last) >= Self.revalidateInterval
            || defaults.bool(forKey: SettingsKeys.licenseRejected)
        guard force || isDue else {
            return status
        }
        do {
            let (code, data) = try await post(
                "/licenses/validate",
                ["license_key": stored.key, "license_key_instance_id": stored.instanceID]
            )
            if code == 200, let validation = try? JSONDecoder().decode(DodoValidation.self, from: data) {
                if validation.valid {
                    markValidated()
                } else {
                    defaults.set(true, forKey: SettingsKeys.licenseRejected)
                    Log.licensing.notice("License is no longer valid")
                }
            } else if code == 403 || code == 404 {
                defaults.set(true, forKey: SettingsKeys.licenseRejected)
                Log.licensing.notice("License is no longer valid")
            } else {
                Log.licensing.error("License check: unexpected status \(code, privacy: .public)")
            }
        } catch {
            Log.licensing.notice("License check skipped: server unreachable")
        }
        return status
    }

    /// Frees this Mac's seat and forgets the key. When the server cannot be reached the key is
    /// kept, so the seat is not lost silently.
    public func deactivate() async throws {
        guard let stored else {
            return
        }
        let (code, _) = try await post(
            "/licenses/deactivate",
            ["license_key": stored.key, "license_key_instance_id": stored.instanceID]
        )
        // 403/404: the key or instance is already gone on the server.
        guard (200..<300).contains(code) || code == 403 || code == 404 else {
            throw LicenseError.badResponse
        }
        try clear()
        Log.licensing.notice("License deactivated")
    }

    private func post(_ path: String, _ body: [String: String]) async throws -> (Int, Data) {
        guard let url = URL(string: config.host + path) else {
            throw LicenseError.notConfigured
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw LicenseError.badResponse
            }
            return (http.statusCode, data)
        } catch let error as LicenseError {
            throw error
        } catch {
            throw LicenseError.network
        }
    }
}

// The parts of Dodo Payments' replies that are used. The names match the JSON.
// swiftlint:disable identifier_name
private struct DodoProduct: Decodable {
    let product_id: String
}

private struct DodoActivation: Decodable {
    let id: String
    let business_id: String
    let product: DodoProduct
}

// swiftlint:enable identifier_name

private struct DodoValidation: Decodable {
    let valid: Bool
}

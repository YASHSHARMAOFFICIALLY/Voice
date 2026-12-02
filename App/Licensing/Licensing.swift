import AppKit
import VoiceCore

/// The license state for the UI and the gates.
@MainActor
final class Licensing: ObservableObject {
    static let shared = Licensing()

    /// Usable from any thread: the gates in `AppServices` run off the main actor.
    nonisolated static let service = LicenseService(config: config, secrets: KeychainStore.standard)

    nonisolated static var config: LicenseConfig {
        let ids = info("VoiceDodoProductIDs")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let host = info("VoiceDodoHost")
        return LicenseConfig(
            host: host.isEmpty ? LicenseConfig.liveHost : host,
            businessID: info("VoiceDodoBusinessID"),
            productIDs: ids
        )
    }

    private nonisolated static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }

    /// What the gates use.
    nonisolated static var tier: Tier {
        #if DEBUG
            if UserDefaults.standard.bool(forKey: debugForceProKey) {
                return .pro
            }
        #endif
        return service.tier
    }

    private nonisolated static let debugForceProKey = "debugForcePro"

    @Published private(set) var status: LicenseStatus
    @Published private(set) var isBusy = false

    private init() {
        status = Self.service.status
    }

    var tier: Tier {
        // Reading `status` keeps SwiftUI views that show the tier up to date.
        _ = status
        return Self.tier
    }

    var isConfigured: Bool {
        Self.service.isConfigured
    }

    var maskedKey: String? {
        Self.service.maskedKey
    }

    var checkoutURL: URL? {
        URL(string: Self.info("VoiceCheckoutURL"))
    }

    var debugForcePro: Bool {
        get { UserDefaults.standard.bool(forKey: Self.debugForceProKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.debugForceProKey)
            objectWillChange.send()
        }
    }

    /// Returns the message to show when it fails.
    func activate(_ key: String) async -> String? {
        isBusy = true
        defer {
            isBusy = false
            status = Self.service.status
        }
        do {
            try await Self.service.activate(key)
            return nil
        } catch {
            return (error as? LicenseError)?.message ?? LicenseError.badResponse.message
        }
    }

    func deactivate() async -> String? {
        isBusy = true
        defer {
            isBusy = false
            status = Self.service.status
        }
        do {
            try await Self.service.deactivate()
            return nil
        } catch {
            return (error as? LicenseError)?.message ?? LicenseError.badResponse.message
        }
    }

    /// The weekly check. Call at launch and once a day; it does nothing when no check is due.
    func refresh(force: Bool = false) async {
        _ = await Self.service.refresh(force: force)
        status = Self.service.status
    }

    private var timer: Timer?

    /// Checks at launch and then daily; the service only calls Dodo Payments when a check is due.
    func startRefreshing() {
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { _ in
            Task { @MainActor in await Licensing.shared.refresh() }
        }
    }

    func buy() {
        if let checkoutURL {
            NSWorkspace.shared.open(checkoutURL)
        }
    }

    var statusLine: String {
        switch status {
        case .notActivated:
            return "Free plan"
        case .active(let lastValidated):
            let date = lastValidated.formatted(date: .abbreviated, time: .omitted)
            return "Pro · key \(maskedKey ?? "") · last checked \(date)"
        case .rejected:
            return "Free plan · the key \(maskedKey ?? "") is no longer active "
                + "(expired, cancelled or refunded)"
        case .graceExpired:
            return "Free plan · the key could not be checked for 30 days. "
                + "Connect to the internet and check again."
        }
    }
}

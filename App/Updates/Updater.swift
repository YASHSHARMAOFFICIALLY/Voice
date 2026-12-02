import Combine
import Sparkle
import VoiceCore

/// Sparkle's updater. The feed URL and the EdDSA public key come from Info.plist (`SUFeedURL`,
/// `SUPublicEDKey`), which the build fills from `Config/*.xcconfig`.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    /// Nil when the build has no public key: Sparkle refuses unsigned feeds, so updates are off.
    private let controller: SPUStandardUpdaterController?
    private var observation: AnyCancellable?

    @Published private(set) var canCheckForUpdates = false

    /// False for builds without `SUPublicEDKey`, such as local Debug builds.
    var isConfigured: Bool {
        controller != nil
    }

    private init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        guard !key.isEmpty else {
            controller = nil
            Log.app.notice("Updates are off: this build has no SUPublicEDKey")
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.controller = controller
        observation = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
    }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

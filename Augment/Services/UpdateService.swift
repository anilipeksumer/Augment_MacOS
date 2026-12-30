import Combine
import Sparkle

/// Keeps Augment up to date from its GitHub releases.
///
/// Sparkle reads `SUFeedURL`, checks the download against `SUPublicEDKey` and
/// Augment's Developer ID signature, then swaps the app and reopens it.
/// Nothing about the Mac or its user is sent.
@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    private let controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    @Published private(set) var canCheck = false

    private init() {
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheck)
    }

    func start() { controller.startUpdater() }

    func checkNow() { controller.checkForUpdates(nil) }

    var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var installsAutomatically: Bool {
        get { controller.updater.automaticallyDownloadsUpdates }
        set { objectWillChange.send(); controller.updater.automaticallyDownloadsUpdates = newValue }
    }
}

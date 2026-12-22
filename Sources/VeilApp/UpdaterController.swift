import AppKit
import Foundation
import Sparkle
import VeilCore

@MainActor
public final class UpdaterController: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published public var canCheckForUpdates = false
    @Published public var updaterStatusMessage: String?
    @Published public var availableUpdateVersion: String?
    @Published public var automaticallyChecksForUpdates: Bool {
        didSet {
            updaterController.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }
    @Published public var automaticallyDownloadsUpdates: Bool {
        didSet {
            updaterController.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    private var updaterController: SPUStandardUpdaterController!
    private let privateProxy = PrivateReleaseProxy()
    private let vaultManager: VaultManager
    private var isStarted = false

    public init(vaultManager: VaultManager) {
        self.vaultManager = vaultManager
        self.automaticallyChecksForUpdates = true
        self.automaticallyDownloadsUpdates = false
        super.init()

        // Start manually inside do/catch so read-only DMGs or App Translocation never pop up
        // Sparkle's generic "The updater failed to start" modal on launch.
        self.updaterController = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: nil
        )

        startUpdaterIfPossible()
    }

    private func startUpdaterIfPossible() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else {
            updaterStatusMessage = "In-app updates require running the packaged Veil.app bundle."
            return
        }

        let path = bundleURL.path
        if path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") {
            updaterStatusMessage = "Move Veil.app to /Applications to enable one-click updates."
            return
        }

        do {
            prepareFeedProxyIfNeeded()
            try updaterController.updater.start()
            isStarted = true
            updaterStatusMessage = nil
            automaticallyChecksForUpdates = updaterController.updater.automaticallyChecksForUpdates
            automaticallyDownloadsUpdates = updaterController.updater.automaticallyDownloadsUpdates

            updaterController.updater.publisher(for: \.canCheckForUpdates)
                .receive(on: DispatchQueue.main)
                .assign(to: &$canCheckForUpdates)

            // Silent background check shortly after launch so the "Update available" pill lights up automatically
            if automaticallyChecksForUpdates {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    self?.checkForUpdatesInBackground()
                }
            }
        } catch {
            isStarted = false
            canCheckForUpdates = false
            updaterStatusMessage = "Updater unavailable: \(error.localizedDescription)"
        }
    }

    public func checkForUpdates() {
        if !isStarted {
            startUpdaterIfPossible()
        }
        guard isStarted else { return }

        updaterStatusMessage = nil
        prepareFeedProxyIfNeeded()
        updaterController.checkForUpdates(nil)
    }

    public func checkForUpdatesInBackground() {
        guard isStarted else { return }
        prepareFeedProxyIfNeeded()
        updaterController.updater.checkForUpdatesInBackground()
    }

    private func prepareFeedProxyIfNeeded() {
        let settings = vaultManager.loadSettings()
        if let token = vaultManager.loadGitHubToken(),
           !token.isEmpty,
           !settings.githubRepo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = try? privateProxy.start(repo: settings.githubRepo, token: token)
        } else {
            privateProxy.stop()
        }
    }

    // MARK: - SPUUpdaterDelegate

    nonisolated public func feedURLString(for updater: SPUUpdater) -> String? {
        let port = privateProxy.port
        if port > 0 {
            return "http://127.0.0.1:\(port)/appcast.xml"
        }
        return Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    }

    nonisolated public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            self.availableUpdateVersion = version
        }
    }

    nonisolated public func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in
            self.availableUpdateVersion = nil
        }
    }

    nonisolated public func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        _ = vaultManager.lockAll(force: true)
    }
}

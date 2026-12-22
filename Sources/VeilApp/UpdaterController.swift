import AppKit
import Foundation
import Sparkle
import VeilCore

@MainActor
public final class UpdaterController: NSObject, ObservableObject, SPUUpdaterDelegate {
    @Published public var canCheckForUpdates = false
    @Published public var automaticallyChecksForUpdates: Bool {
        didSet {
            updaterController.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    private var updaterController: SPUStandardUpdaterController!
    private let privateProxy = PrivateReleaseProxy()
    private let vaultManager: VaultManager
    private var activeProxyFeedURL: URL?

    public init(vaultManager: VaultManager) {
        self.vaultManager = vaultManager
        self.automaticallyChecksForUpdates = true
        super.init()

        // Only start Sparkle automatically when running inside a real .app bundle
        let isBundledApp = Bundle.main.bundleURL.pathExtension == "app"
        self.updaterController = SPUStandardUpdaterController(
            startingUpdater: isBundledApp,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        self.automaticallyChecksForUpdates = updaterController.updater.automaticallyChecksForUpdates
        self.canCheckForUpdates = isBundledApp

        updaterController.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
    }

    public func checkForUpdates() {
        prepareFeedProxyIfNeeded()
        updaterController.checkForUpdates(nil)
    }

    public func checkForUpdatesInBackground() {
        prepareFeedProxyIfNeeded()
        updaterController.updater.checkForUpdatesInBackground()
    }

    private func prepareFeedProxyIfNeeded() {
        let settings = vaultManager.loadSettings()
        if !settings.customAppcastURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            privateProxy.stop()
            activeProxyFeedURL = nil
            return
        }

        if let token = vaultManager.loadGitHubToken(),
           !token.isEmpty,
           !settings.githubRepo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let url = try? privateProxy.start(repo: settings.githubRepo, token: token) {
                activeProxyFeedURL = url
            }
        } else {
            privateProxy.stop()
            activeProxyFeedURL = nil
        }
    }

    // MARK: - SPUUpdaterDelegate

    nonisolated public func feedURLString(for updater: SPUUpdater) -> String? {
        let settings = vaultManager.loadSettings()
        let custom = settings.customAppcastURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return custom
        }
        // Check if proxy is running (synchronously safe since port is atomic UInt16)
        let port = privateProxy.port
        if port > 0 {
            return "http://127.0.0.1:\(port)/appcast.xml"
        }
        // Fall back to Info.plist SUFeedURL
        return Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    }

    nonisolated public func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        // Always lock all vaults cleanly before Sparkle relaunches the updated app
        _ = vaultManager.lockAll(force: true)
    }
}

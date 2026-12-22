import AppKit
import Foundation
import SwiftUI
import VeilCore

@MainActor
final class AppState: ObservableObject {
    @Published var vaults: [VaultRecord] = []
    @Published var lockStates: [UUID: VaultLockState] = [:]
    @Published var settings: VeilSettings
    @Published var busyVaultIDs: Set<UUID> = []
    @Published var isEnrolling = false
    @Published var enrollmentProgress: VaultManager.EnrollmentProgress?
    @Published var statusBanner: StatusBanner?
    @Published var busyAlertVault: (vault: VaultRecord, processes: [String])?
    @Published var githubTokenConfigured = false
    @Published var isVaultUIRevealed = false
    @Published var systemStats = SystemStatsSnapshot.capture()
    @Published var searchQuery = ""
    @Published var searchResults: [VaultSearchResult] = []
    @Published var isSearching = false

    struct VaultSearchResult: Identifiable, Equatable {
        let id: String
        let url: URL
        let name: String
        let relativePath: String
        let vaultName: String
        let isDirectory: Bool
    }

    private var searchTask: Task<Void, Never>?

    let vaultManager: VaultManager
    let updater: UpdaterController
    private var autoLockMonitor: AutoLockMonitor?

    struct StatusBanner: Equatable {
        let message: String
        let isError: Bool
    }

    init(vaultManager: VaultManager = VaultManager()) {
        self.vaultManager = vaultManager
        self.settings = vaultManager.loadSettings()
        self.updater = UpdaterController(vaultManager: vaultManager)
        self.githubTokenConfigured = vaultManager.hasGitHubToken()
        refresh()
        startAutoLockMonitor()
    }

    var hasUnlockedVault: Bool {
        lockStates.values.contains(.unlocked)
    }

    var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        return short
    }

    var menuBarIconName: String {
        if settings.stealthMenuBarIcon {
            return hasUnlockedVault ? "circle.inset.filled" : "circle.dashed"
        } else {
            return hasUnlockedVault ? "lock.open.fill" : "lock.fill"
        }
    }

    func refresh() {
        vaults = vaultManager.loadVaults()
        var states: [UUID: VaultLockState] = [:]
        for vault in vaults {
            states[vault.id] = vaultManager.lockState(for: vault)
        }
        lockStates = states
        githubTokenConfigured = vaultManager.hasGitHubToken()
        systemStats = SystemStatsSnapshot.capture()
    }

    func revealVaultUIWithAuth() {
        Task {
            do {
                try await vaultManager.authenticateForUIReveal()
                isVaultUIRevealed = true
                refresh()
            } catch {
                // Stay silently in Cover Mode if Touch ID is cancelled/failed
            }
        }
    }

    func hideVaultUI() {
        isVaultUIRevealed = false
        clearSearch()
    }

    func clearSearch() {
        searchTask?.cancel()
        searchQuery = ""
        searchResults = []
        isSearching = false
    }

    func updateSearch(query: String) {
        searchQuery = query
        searchTask?.cancel()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }

        let unlockedVaults = vaults.filter { lockStates[$0.id] == .unlocked }
        guard !unlockedVaults.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }

        isSearching = true
        let terms = trimmed.lowercased().split(separator: " ").map(String.init)

        searchTask = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            var matches: [VaultSearchResult] = []
            let fm = FileManager.default
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .nameKey]

            for vault in unlockedVaults {
                guard !Task.isCancelled else { return }
                let rootURL = URL(fileURLWithPath: vault.folderPath, isDirectory: true)
                let rootPath = rootURL.path
                guard let enumerator = fm.enumerator(
                    at: rootURL,
                    includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }

                while let itemURL = enumerator.nextObject() as? URL {
                    if Task.isCancelled { return }
                    let name = itemURL.lastPathComponent
                    let rel = itemURL.path.hasPrefix(rootPath + "/")
                        ? String(itemURL.path.dropFirst(rootPath.count + 1))
                        : name
                    let haystack = rel.lowercased()
                    if terms.allSatisfy({ haystack.contains($0) }) {
                        let isDir = (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                        matches.append(VaultSearchResult(
                            id: itemURL.path,
                            url: itemURL,
                            name: name,
                            relativePath: rel,
                            vaultName: vault.displayName,
                            isDirectory: isDir
                        ))
                        if matches.count >= 30 {
                            break
                        }
                    }
                }
                if matches.count >= 30 { break }
            }

            let finalMatches = matches
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.searchResults = finalMatches
                self.isSearching = false
            }
        }
    }

    func saveSettings() {
        try? vaultManager.saveSettings(settings)
    }

    func saveGitHubToken(_ token: String) {
        do {
            try vaultManager.saveGitHubToken(token)
            githubTokenConfigured = vaultManager.hasGitHubToken()
            showBanner(githubTokenConfigured ? "GitHub token saved in Keychain." : "GitHub token removed.", isError: false)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func chooseAndProtectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Protect Folder"
        panel.message = "Choose a folder to encrypt with Touch ID and hide from Spotlight & Raycast."

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            protectFolder(at: url)
        }
    }

    func protectFolder(at url: URL) {
        guard !isEnrolling else { return }
        isEnrolling = true
        enrollmentProgress = VaultManager.EnrollmentProgress(
            folderName: url.lastPathComponent,
            stage: "Preparing...",
            copiedBytes: 0,
            totalBytes: 0
        )
        statusBanner = nil

        let manager = vaultManager
        Task.detached(priority: .userInitiated) {
            do {
                let record = try manager.protectFolder(at: url, lockImmediately: true) { progress in
                    Task { @MainActor in
                        self.enrollmentProgress = progress
                    }
                }
                await MainActor.run {
                    self.isEnrolling = false
                    self.enrollmentProgress = nil
                    self.refresh()
                    self.showBanner("Protected \"\(record.displayName)\" and locked.", isError: false)
                }
            } catch {
                await MainActor.run {
                    self.isEnrolling = false
                    self.enrollmentProgress = nil
                    self.showBanner(error.localizedDescription, isError: true)
                }
            }
        }
    }

    func unlock(vault: VaultRecord, openInFinder: Bool = true) {
        guard !busyVaultIDs.contains(vault.id) else { return }
        busyVaultIDs.insert(vault.id)
        statusBanner = nil

        Task {
            do {
                try await vaultManager.unlock(vaultID: vault.id)
                busyVaultIDs.remove(vault.id)
                refresh()
                if openInFinder {
                    revealInFinder(vault: vault)
                }
            } catch {
                busyVaultIDs.remove(vault.id)
                refresh()
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    func lock(vault: VaultRecord, force: Bool = false) {
        guard !busyVaultIDs.contains(vault.id) else { return }
        busyVaultIDs.insert(vault.id)
        statusBanner = nil

        let manager = vaultManager
        Task.detached(priority: .userInitiated) {
            do {
                try manager.lock(vaultID: vault.id, force: force)
                await MainActor.run {
                    self.busyVaultIDs.remove(vault.id)
                    self.busyAlertVault = nil
                    self.refresh()
                    self.showBanner("Locked \"\(vault.displayName)\".", isError: false)
                }
            } catch let error as VeilError {
                await MainActor.run {
                    self.busyVaultIDs.remove(vault.id)
                    self.refresh()
                    if case .folderBusy(let processes) = error {
                        self.busyAlertVault = (vault, processes)
                    } else {
                        self.showBanner(error.localizedDescription, isError: true)
                    }
                }
            } catch {
                await MainActor.run {
                    self.busyVaultIDs.remove(vault.id)
                    self.refresh()
                    self.showBanner(error.localizedDescription, isError: true)
                }
            }
        }
    }

    func lockAll(force: Bool = false) {
        let manager = vaultManager
        Task.detached(priority: .userInitiated) {
            let failures = manager.lockAll(force: force)
            await MainActor.run {
                self.refresh()
                if let first = failures.first {
                    if case VeilError.folderBusy(let procs) = first.1 {
                        self.busyAlertVault = (first.0, procs)
                    } else {
                        self.showBanner(first.1.localizedDescription, isError: true)
                    }
                } else {
                    self.showBanner("All folders locked.", isError: false)
                }
            }
        }
    }

    func unprotect(vault: VaultRecord) {
        guard !busyVaultIDs.contains(vault.id) else { return }
        busyVaultIDs.insert(vault.id)
        statusBanner = nil

        Task {
            do {
                try await vaultManager.unprotect(vaultID: vault.id)
                busyVaultIDs.remove(vault.id)
                refresh()
                showBanner("Restored \"\(vault.displayName)\" to a normal folder.", isError: false)
            } catch {
                busyVaultIDs.remove(vault.id)
                refresh()
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    func revealInFinder(vault: VaultRecord) {
        let url = URL(fileURLWithPath: vault.folderPath)
        NSWorkspace.shared.open(url)
    }

    func lockAllSynchronouslyOnQuit() {
        if settings.lockOnQuit {
            _ = vaultManager.lockAll(force: settings.forceLockOnSystemEvents)
        }
    }

    private func startAutoLockMonitor() {
        let manager = vaultManager
        autoLockMonitor = AutoLockMonitor(
            settingsProvider: { manager.loadSettings() },
            onTrigger: { [weak self] _ in
                guard let self else { return }
                let force = manager.loadSettings().forceLockOnSystemEvents
                _ = manager.lockAll(force: force)
                Task { @MainActor in
                    self.refresh()
                }
            }
        )
        autoLockMonitor?.start()
    }

    private func showBanner(_ message: String, isError: Bool) {
        let banner = StatusBanner(message: message, isError: isError)
        statusBanner = banner
        if !isError {
            Task {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if self.statusBanner == banner {
                    self.statusBanner = nil
                }
            }
        }
    }
}

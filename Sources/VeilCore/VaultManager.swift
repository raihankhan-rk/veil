import Foundation

public final class VaultManager: @unchecked Sendable {
    public let baseDirectory: URL
    public let vaultsDirectory: URL
    public let stagingDirectory: URL
    public let metadataURL: URL
    public let settingsURL: URL

    private let secretStore: SecretStoring
    private let authenticator: BiometricAuthenticating
    private let engine: SparsebundleEngine
    private let fm = FileManager.default

    public init(
        baseDirectory: URL? = nil,
        secretStore: SecretStoring = KeychainStore(),
        authenticator: BiometricAuthenticating = MacBiometricAuthenticator(),
        engine: SparsebundleEngine = SparsebundleEngine()
    ) {
        let appSupport = baseDirectory ?? {
            let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            return url.appendingPathComponent("Veil", isDirectory: true)
        }()

        self.baseDirectory = appSupport
        self.vaultsDirectory = appSupport.appendingPathComponent("Vaults", isDirectory: true)
        self.stagingDirectory = appSupport.appendingPathComponent(".staging", isDirectory: true)
        self.metadataURL = appSupport.appendingPathComponent("vaults.json")
        self.settingsURL = appSupport.appendingPathComponent("settings.json")
        self.secretStore = secretStore
        self.authenticator = authenticator
        self.engine = engine

        try? ensureDirectories()
    }

    public var biometryDescription: String {
        authenticator.biometryDescription
    }

    // MARK: - Directory Setup

    public func ensureDirectories() throws {
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: vaultsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        try SpotlightStealth.restrictToOwnerOnly(directory: baseDirectory)
        try SpotlightStealth.restrictToOwnerOnly(directory: vaultsDirectory)
        try SpotlightStealth.excludeFromSpotlight(directory: baseDirectory)
        try SpotlightStealth.excludeFromSpotlight(directory: vaultsDirectory)
    }

    // MARK: - Persistence

    public func loadVaults() -> [VaultRecord] {
        guard let data = try? Data(contentsOf: metadataURL),
              let records = try? JSONDecoder().decode([VaultRecord].self, from: data)
        else {
            return []
        }
        return records
    }

    public func saveVaults(_ vaults: [VaultRecord]) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(vaults)
        try data.write(to: metadataURL, options: .atomic)
    }

    public func loadSettings() -> VeilSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(VeilSettings.self, from: data)
        else {
            return VeilSettings()
        }
        return settings
    }

    public func saveSettings(_ settings: VeilSettings) throws {
        try ensureDirectories()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: settingsURL, options: .atomic)
    }

    public func bundleURL(for vault: VaultRecord) -> URL {
        vaultsDirectory.appendingPathComponent(vault.sparsebundleFilename)
    }

    // MARK: - Status

    public func lockState(for vault: VaultRecord) -> VaultLockState {
        let folderURL = URL(fileURLWithPath: vault.folderPath)
        let bundle = bundleURL(for: vault)
        guard fm.fileExists(atPath: bundle.path) else {
            return .missing
        }
        if engine.isMounted(at: folderURL) {
            return .unlocked
        }
        return .locked
    }

    public func hasAnyUnlockedVault() -> Bool {
        loadVaults().contains { lockState(for: $0) == .unlocked }
    }

    // MARK: - Validation

    public func validateFolderForProtection(_ folderURL: URL) throws {
        let standardized = folderURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
            throw VeilError.invalidFolder("Selected path is not an existing folder.")
        }

        // Disallow symlinks
        if let values = try? standardized.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            throw VeilError.invalidFolder("Symlinks cannot be protected directly. Choose the real folder.")
        }

        // Disallow critical top-level directories
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        let forbidden: Set<String> = [
            "/", "/System", "/Applications", "/Library", "/Users", "/Volumes",
            home,
            "\(home)/Library",
            "\(home)/Desktop",
            "\(home)/Documents",
            "\(home)/Downloads",
            "\(home)/Applications"
        ]
        if forbidden.contains(standardized.path) {
            throw VeilError.invalidFolder("Protect a specific subfolder rather than a top-level macOS folder.")
        }

        // Disallow already-mounted volumes
        if engine.isMounted(at: standardized) {
            throw VeilError.invalidFolder("This folder is already a mount point.")
        }

        // Disallow already protected or nested inside / containing a protected folder
        let existing = loadVaults()
        for vault in existing {
            if vault.folderPath == standardized.path {
                throw VeilError.alreadyProtected(standardized.path)
            }
            if standardized.path.hasPrefix(vault.folderPath + "/") || vault.folderPath.hasPrefix(standardized.path + "/") {
                throw VeilError.invalidFolder("Cannot nest a protected folder inside another protected folder.")
            }
        }
    }

    // MARK: - Enroll ("Protect Folder")

    public struct EnrollmentProgress: Equatable, Sendable {
        public let folderName: String
        public let stage: String
        public let copiedBytes: UInt64
        public let totalBytes: UInt64

        public init(folderName: String, stage: String, copiedBytes: UInt64, totalBytes: UInt64) {
            self.folderName = folderName
            self.stage = stage
            self.copiedBytes = copiedBytes
            self.totalBytes = totalBytes
        }

        public var fraction: Double? {
            guard totalBytes > 0 else { return nil }
            return min(1.0, Double(copiedBytes) / Double(totalBytes))
        }
    }

    /// Encrypts an existing folder into an AES-256 APFS sparsebundle, verifies integrity,
    /// clears the original plaintext contents, and leaves a normal stealth folder on disk.
    public func protectFolder(
        at folderURL: URL,
        lockImmediately: Bool = true,
        onProgress: (@Sendable (EnrollmentProgress) -> Void)? = nil
    ) throws -> VaultRecord {
        try ensureDirectories()
        let standardized = folderURL.standardizedFileURL
        try validateFolderForProtection(standardized)

        let record = VaultRecord(
            displayName: standardized.lastPathComponent,
            folderPath: standardized.path
        )
        let bundle = bundleURL(for: record)
        let staging = stagingDirectory.appendingPathComponent(record.id.uuidString, isDirectory: true)
        let passphrase = try PassphraseGenerator.generate(byteCount: 32)

        // Store passphrase in Keychain first so we never create an unrecoverable bundle
        try secretStore.saveSecret(
            passphrase,
            service: KeychainStore.vaultService,
            account: record.id.uuidString
        )

        var bundleCreated = false
        var stagingMounted = false
        var startedMovingFiles = false

        do {
            // 1. Capture source metrics before migration & check available disk space
            //    With streaming file-by-file verified move, we only need headroom for the
            //    single largest file + 512 MB APFS overhead (not the entire folder size!).
            onProgress?(EnrollmentProgress(folderName: record.displayName, stage: "Scanning folder...", copiedBytes: 0, totalBytes: 0))
            let sourceMetrics = try engine.directoryMetrics(at: standardized)
            let requiredHeadroom = sourceMetrics.largestFileBytes + 512 * 1024 * 1024

            if let avail = try? vaultsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               avail > 0,
               UInt64(avail) < requiredHeadroom {
                let needed = ByteCountFormatter.string(fromByteCount: Int64(requiredHeadroom), countStyle: .file)
                let free = ByteCountFormatter.string(fromByteCount: avail, countStyle: .file)
                throw VeilError.ioError("Not enough free disk space for the largest file in this folder (need ~\(needed) temporarily, \(free) available).")
            }

            // 2. Create AES-256 APFS sparsebundle
            onProgress?(EnrollmentProgress(folderName: record.displayName, stage: "Creating encrypted vault...", copiedBytes: 0, totalBytes: sourceMetrics.totalBytes))
            try engine.createEncryptedBundle(
                at: bundle,
                volumeName: record.volumeName,
                passphrase: passphrase
            )
            bundleCreated = true

            // 3. Attach at private staging mountpoint
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try engine.attach(bundleURL: bundle, mountpoint: staging, passphrase: passphrase)
            stagingMounted = true

            // 4. Bake Spotlight exclusion into encrypted volume BEFORE moving user files
            try SpotlightStealth.excludeFromSpotlight(directory: staging)
            SpotlightStealth.disableVolumeIndexingBestEffort(mountpoint: staging)

            // 5. Stream files one-by-one into encrypted volume (verifies each file before freeing original)
            startedMovingFiles = true
            let moveResult = try engine.streamingMoveContents(
                from: standardized,
                to: staging,
                totalBytes: sourceMetrics.totalBytes
            ) { copiedBytes, copiedFiles in
                onProgress?(EnrollmentProgress(
                    folderName: record.displayName,
                    stage: "Encrypting \(copiedFiles) / \(sourceMetrics.fileCount) files...",
                    copiedBytes: copiedBytes,
                    totalBytes: sourceMetrics.totalBytes
                ))
            }

            guard moveResult.movedFiles == sourceMetrics.fileCount && moveResult.movedBytes == sourceMetrics.totalBytes else {
                throw VeilError.verificationFailed(
                    "Expected \(sourceMetrics.fileCount) files (\(sourceMetrics.totalBytes) bytes), moved \(moveResult.movedFiles) files (\(moveResult.movedBytes) bytes)."
                )
            }

            // 6. Detach staging
            onProgress?(EnrollmentProgress(folderName: record.displayName, stage: "Finalizing & locking...", copiedBytes: sourceMetrics.totalBytes, totalBytes: sourceMetrics.totalBytes))
            try engine.detach(mountpoint: staging, force: false)
            stagingMounted = false
            try? fm.removeItem(at: staging)

            // 7. Keep underlying folder excluded from Spotlight & completely ordinary in Finder
            try SpotlightStealth.excludeFromSpotlight(directory: standardized)
            SpotlightStealth.ensureNormalAppearance(folder: standardized)

            // 8. Persist vault record
            var vaults = loadVaults()
            vaults.append(record)
            try saveVaults(vaults)

            // 9. Optionally mount right away if caller requested unlocked state
            if !lockImmediately {
                try engine.attach(bundleURL: bundle, mountpoint: standardized, passphrase: passphrase)
                try SpotlightStealth.excludeFromSpotlight(directory: standardized)
                SpotlightStealth.disableVolumeIndexingBestEffort(mountpoint: standardized)
            }

            return record
        } catch {
            // Lossless rollback: if any files were already streamed into staging, stream them back first!
            if stagingMounted && startedMovingFiles {
                _ = try? engine.streamingMoveContents(from: staging, to: standardized, totalBytes: 0)
            }
            if stagingMounted {
                try? engine.detach(mountpoint: staging, force: true)
            }
            try? fm.removeItem(at: staging)
            if bundleCreated {
                try? fm.removeItem(at: bundle)
            }
            try? secretStore.deleteSecret(
                service: KeychainStore.vaultService,
                account: record.id.uuidString
            )
            throw error
        }
    }

    // MARK: - Unlock (Touch ID / Password)

    public func unlock(vaultID: UUID) async throws {
        guard let vault = loadVaults().first(where: { $0.id == vaultID }) else {
            throw VeilError.vaultNotFound
        }

        let folderURL = URL(fileURLWithPath: vault.folderPath)
        if engine.isMounted(at: folderURL) {
            return
        }

        // Authenticate with Touch ID / macOS login password
        try await authenticator.authenticate(reason: "Unlock \"\(vault.displayName)\"")

        let passphrase = try secretStore.loadSecret(
            service: KeychainStore.vaultService,
            account: vault.id.uuidString
        )

        // Ensure mountpoint directory exists (in case it was moved/deleted while locked)
        if !fm.fileExists(atPath: folderURL.path) {
            try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }

        let bundle = bundleURL(for: vault)
        guard fm.fileExists(atPath: bundle.path) else {
            throw VeilError.diskImageError("Encrypted vault file is missing.")
        }

        try engine.attach(bundleURL: bundle, mountpoint: folderURL, passphrase: passphrase)

        if loadSettings().indexWhenUnlocked {
            SpotlightStealth.removeSpotlightExclusion(directory: folderURL)
            // Trigger Spotlight indexing in the background so Spotlight & Raycast see unlocked files
            DispatchQueue.global(qos: .utility).async {
                _ = try? ProcessRunner.run(executable: "/usr/bin/mdutil", arguments: ["-i", "on", folderURL.path])
                _ = try? ProcessRunner.run(executable: "/usr/bin/mdimport", arguments: [folderURL.path])
            }
        } else {
            try SpotlightStealth.excludeFromSpotlight(directory: folderURL)
            SpotlightStealth.disableVolumeIndexingBestEffort(mountpoint: folderURL)
        }
    }

    public func authenticateForUIReveal() async throws {
        try await authenticator.authenticate(reason: "Access protected folders")
    }

    // MARK: - Lock

    public func lock(vaultID: UUID, force: Bool = false) throws {
        guard let vault = loadVaults().first(where: { $0.id == vaultID }) else {
            throw VeilError.vaultNotFound
        }

        let folderURL = URL(fileURLWithPath: vault.folderPath)
        guard engine.isMounted(at: folderURL) else {
            return
        }

        try engine.detach(mountpoint: folderURL, force: force)
        SpotlightStealth.ensureNormalAppearance(folder: folderURL)
    }

    @discardableResult
    public func lockAll(force: Bool = false) -> [(VaultRecord, Error)] {
        var failures: [(VaultRecord, Error)] = []
        for vault in loadVaults() {
            if lockState(for: vault) == .unlocked {
                do {
                    try lock(vaultID: vault.id, force: force)
                } catch {
                    failures.append((vault, error))
                }
            }
        }
        return failures
    }

    // MARK: - Unprotect ("Restore to Normal Folder")

    public func unprotect(vaultID: UUID) async throws {
        guard let vault = loadVaults().first(where: { $0.id == vaultID }) else {
            throw VeilError.vaultNotFound
        }

        try await authenticator.authenticate(reason: "Remove protection from \"\(vault.displayName)\"")

        let passphrase = try secretStore.loadSecret(
            service: KeychainStore.vaultService,
            account: vault.id.uuidString
        )

        let folderURL = URL(fileURLWithPath: vault.folderPath)
        let bundle = bundleURL(for: vault)
        let staging = stagingDirectory.appendingPathComponent("restore-\(vault.id.uuidString)", isDirectory: true)

        // If currently mounted at folderURL, unmount first so we can copy cleanly into the real folder
        if engine.isMounted(at: folderURL) {
            try engine.detach(mountpoint: folderURL, force: false)
        }

        if !fm.fileExists(atPath: folderURL.path) {
            try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }

        var stagingMounted = false
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try engine.attach(bundleURL: bundle, mountpoint: staging, passphrase: passphrase)
            stagingMounted = true

            // Copy real files from encrypted vault back to the normal folder
            let items = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            for item in items {
                if item.lastPathComponent == SpotlightStealth.neverIndexFilename {
                    continue
                }
                let dest = folderURL.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try engine.copyContents(from: item, to: dest)
            }

            try engine.detach(mountpoint: staging, force: false)
            stagingMounted = false
            try? fm.removeItem(at: staging)

            // Restore Spotlight indexing for the now-normal folder
            SpotlightStealth.removeSpotlightExclusion(directory: folderURL)
            SpotlightStealth.ensureNormalAppearance(folder: folderURL)

            // Remove encrypted sparsebundle, Keychain secret, and metadata entry
            try? fm.removeItem(at: bundle)
            try? secretStore.deleteSecret(
                service: KeychainStore.vaultService,
                account: vault.id.uuidString
            )

            var vaults = loadVaults()
            vaults.removeAll { $0.id == vault.id }
            try saveVaults(vaults)
        } catch {
            if stagingMounted {
                try? engine.detach(mountpoint: staging, force: true)
            }
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    // MARK: - GitHub Token Helpers (for Private Repo Updates)

    public func saveGitHubToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try secretStore.deleteSecret(
                service: KeychainStore.githubTokenService,
                account: KeychainStore.githubTokenAccount
            )
        } else {
            try secretStore.saveSecret(
                trimmed,
                service: KeychainStore.githubTokenService,
                account: KeychainStore.githubTokenAccount
            )
        }
    }

    public func loadGitHubToken() -> String? {
        try? secretStore.loadSecret(
            service: KeychainStore.githubTokenService,
            account: KeychainStore.githubTokenAccount
        )
    }

    public func hasGitHubToken() -> Bool {
        secretStore.hasSecret(
            service: KeychainStore.githubTokenService,
            account: KeychainStore.githubTokenAccount
        )
    }
}

import Foundation
import XCTest
@testable import VeilCore

final class VaultEngineTests: XCTestCase {
    private var tempRoot: URL!
    private var appSupport: URL!
    private var targetFolder: URL!
    private var secretStore: InMemorySecretStore!
    private var mockAuth: MockBiometricAuthenticator!
    private var manager: VaultManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("VeilTests-\(UUID().uuidString)", isDirectory: true)
        tempRoot = base
        appSupport = base.appendingPathComponent("AppSupport", isDirectory: true)
        targetFolder = base.appendingPathComponent("PersonalNotes", isDirectory: true)

        try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)

        secretStore = InMemorySecretStore()
        mockAuth = MockBiometricAuthenticator(shouldSucceed: true)
        manager = VaultManager(
            baseDirectory: appSupport,
            secretStore: secretStore,
            authenticator: mockAuth
        )
    }

    override func tearDownWithError() throws {
        _ = manager?.lockAll(force: true)
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testProtectLockUnlockAndStealthLifecycle() async throws {
        // Seed target folder with nested files
        let secretFile = targetFolder.appendingPathComponent("passport.txt")
        let nestedDir = targetFolder.appendingPathComponent("Finance", isDirectory: true)
        let nestedFile = nestedDir.appendingPathComponent("taxes-2026.csv")

        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try "SECRET-PASSPORT-9911".write(to: secretFile, atomically: true, encoding: .utf8)
        try "year,amount\n2026,42000\n".write(to: nestedFile, atomically: true, encoding: .utf8)

        // 1. Protect folder (locks immediately)
        let record = try manager.protectFolder(at: targetFolder, lockImmediately: true)
        XCTAssertEqual(manager.lockState(for: record), .locked)

        // 2. Verify stealth when locked:
        //    - Folder still exists with normal permissions (no 000 / no red lock badge)
        //    - Plaintext files are completely gone from the visible folder
        //    - .metadata_never_index exists to prevent Spotlight/Raycast indexing
        let attrs = try FileManager.default.attributesOfItem(atPath: targetFolder.path)
        let perms = attrs[.posixPermissions] as? Int ?? 0
        XCTAssertNotEqual(perms, 0, "Locked folder should not use chmod 000 (which shows an obvious Finder badge)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: secretFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: nestedFile.path))
        XCTAssertTrue(SpotlightStealth.hasSpotlightExclusion(directory: targetFolder))

        // Verify vault storage directory is 0700 (owner-only) and excluded from Spotlight
        let vaultsAttrs = try FileManager.default.attributesOfItem(atPath: manager.vaultsDirectory.path)
        XCTAssertEqual(vaultsAttrs[.posixPermissions] as? Int, 0o700)
        XCTAssertTrue(SpotlightStealth.hasSpotlightExclusion(directory: manager.vaultsDirectory))

        // 3. Place a decoy file while locked!
        let decoyFile = targetFolder.appendingPathComponent("grocery_list.txt")
        try "Milk, Eggs, Coffee".write(to: decoyFile, atomically: true, encoding: .utf8)
        XCTAssertTrue(FileManager.default.fileExists(atPath: decoyFile.path))

        // 4. Failed Touch ID / biometric auth must keep folder locked
        mockAuth.shouldSucceed = false
        do {
            try await manager.unlock(vaultID: record.id)
            XCTFail("Expected unlock to fail when biometric authentication fails")
        } catch let error as VeilError {
            if case .authenticationFailed = error {
                // Expected
            } else {
                XCTFail("Unexpected VeilError: \(error)")
            }
        }
        XCTAssertEqual(manager.lockState(for: record), .locked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secretFile.path))

        // 5. Successful Touch ID unlocks transparently at the exact folder path
        mockAuth.shouldSucceed = true
        try await manager.unlock(vaultID: record.id)
        XCTAssertEqual(manager.lockState(for: record), .unlocked)
        XCTAssertEqual(mockAuth.lastReason, "Unlock \"PersonalNotes\"")

        // Real files are back, decoy file is hidden behind the mount, and unlocked volume is Spotlight-searchable by default
        XCTAssertEqual(try String(contentsOf: secretFile, encoding: .utf8), "SECRET-PASSPORT-9911")
        XCTAssertEqual(try String(contentsOf: nestedFile, encoding: .utf8), "year,amount\n2026,42000\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: decoyFile.path), "Decoy file should be overlaid while unlocked")
        XCTAssertFalse(SpotlightStealth.hasSpotlightExclusion(directory: targetFolder))

        // Write a new secret file while unlocked
        let addedFile = targetFolder.appendingPathComponent("keys.txt")
        try "NEW-SECRET-KEY".write(to: addedFile, atomically: true, encoding: .utf8)

        // 6. Lock again -> real files vanish, decoy file reappears!
        try manager.lock(vaultID: record.id)
        XCTAssertEqual(manager.lockState(for: record), .locked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secretFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: addedFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: decoyFile.path), "Decoy file should reappear when locked")

        // 7. Unprotect (restore back to normal folder)
        try await manager.unprotect(vaultID: record.id)
        XCTAssertTrue(manager.loadVaults().isEmpty)
        XCTAssertEqual(try String(contentsOf: secretFile, encoding: .utf8), "SECRET-PASSPORT-9911")
        XCTAssertEqual(try String(contentsOf: addedFile, encoding: .utf8), "NEW-SECRET-KEY")
        XCTAssertFalse(SpotlightStealth.hasSpotlightExclusion(directory: targetFolder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.bundleURL(for: record).path))
    }

    func testValidationBlocksSystemAndDuplicateFolders() throws {
        // Disallow top-level home directory
        XCTAssertThrowsError(try manager.validateFolderForProtection(FileManager.default.homeDirectoryForCurrentUser))

        // Protect once -> succeeds; second time -> alreadyProtected
        _ = try manager.protectFolder(at: targetFolder, lockImmediately: true)
        XCTAssertThrowsError(try manager.validateFolderForProtection(targetFolder)) { error in
            guard case VeilError.alreadyProtected = error else {
                XCTFail("Expected alreadyProtected, got \(error)")
                return
            }
        }
    }

    func testRealKeychainSaveLoadDelete() throws {
        let keychain = KeychainStore()
        let service = "com.veil.test.\(UUID().uuidString)"
        let account = "vault-\(UUID().uuidString)"
        let secret = try PassphraseGenerator.generate(byteCount: 32)

        defer {
            try? keychain.deleteSecret(service: service, account: account)
        }

        try keychain.saveSecret(secret, service: service, account: account)
        XCTAssertTrue(keychain.hasSecret(service: service, account: account))
        XCTAssertEqual(try keychain.loadSecret(service: service, account: account), secret)

        try keychain.deleteSecret(service: service, account: account)
        XCTAssertFalse(keychain.hasSecret(service: service, account: account))
    }

    func testRealSpotlightExclusionInDocuments() async throws {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let runID = UUID().uuidString.prefix(8)
        let secretFolder = docs.appendingPathComponent("VeilSpotlightTest_\(runID)", isDirectory: true)
        let controlFolder = docs.appendingPathComponent("VeilControlTest_\(runID)", isDirectory: true)

        try FileManager.default.createDirectory(at: secretFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: controlFolder, withIntermediateDirectories: true)

        defer {
            _ = manager.lockAll(force: true)
            try? FileManager.default.removeItem(at: secretFolder)
            try? FileManager.default.removeItem(at: controlFolder)
        }

        // First test strict mode (indexWhenUnlocked = false): Spotlight excluded even while unlocked
        var settings = manager.loadSettings()
        settings.indexWhenUnlocked = false
        try manager.saveSettings(settings)

        // Protect secretFolder while empty, then unlock it and create a file inside
        let record = try manager.protectFolder(at: secretFolder, lockImmediately: true)
        try await manager.unlock(vaultID: record.id)

        let secretToken = "VEIL_HIDDEN_TOKEN_\(runID)"
        let controlToken = "VEIL_VISIBLE_TOKEN_\(runID)"

        let secretFile = secretFolder.appendingPathComponent("\(secretToken).txt")
        let controlFile = controlFolder.appendingPathComponent("\(controlToken).txt")

        try "Confidential content \(secretToken)".write(to: secretFile, atomically: true, encoding: .utf8)
        try "Normal content \(controlToken)".write(to: controlFile, atomically: true, encoding: .utf8)

        // Verify mounted volume is hidden from /Volumes (mounted directly at folder with -nobrowse)
        let volumes = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? []
        XCTAssertFalse(volumes.contains(record.volumeName), "Mounted vault should not appear under /Volumes")

        // Verify .metadata_never_index is present and hidden on the unlocked encrypted volume
        XCTAssertTrue(SpotlightStealth.hasSpotlightExclusion(directory: secretFolder))
        let sentinelURL = secretFolder.appendingPathComponent(SpotlightStealth.neverIndexFilename)
        let sentinelValues = try sentinelURL.resourceValues(forKeys: [.isHiddenKey])
        XCTAssertEqual(sentinelValues.isHidden, true)

        // Query Spotlight (same index used by Spotlight, Raycast File Search, and Finder global search)
        let secretSearchUnlocked = try ProcessRunner.run(
            executable: "/usr/bin/mdfind",
            arguments: [secretToken]
        )
        XCTAssertTrue(
            secretSearchUnlocked.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "Spotlight/Raycast must NOT index files inside an unlocked Veil folder. Found: \(secretSearchUnlocked.stdout)"
        )

        // Lock folder and re-verify mdfind returns nothing and underlying folder retains exclusion
        try manager.lock(vaultID: record.id)
        XCTAssertTrue(SpotlightStealth.hasSpotlightExclusion(directory: secretFolder))
        let secretSearchLocked = try ProcessRunner.run(
            executable: "/usr/bin/mdfind",
            arguments: [secretToken]
        )
        XCTAssertTrue(
            secretSearchLocked.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            "Spotlight/Raycast must NOT return files when locked. Found: \(secretSearchLocked.stdout)"
        )

        // Now test indexWhenUnlocked = true: removes .metadata_never_index while unlocked, retains when locked
        settings.indexWhenUnlocked = true
        try manager.saveSettings(settings)
        try await manager.unlock(vaultID: record.id)
        XCTAssertFalse(
            SpotlightStealth.hasSpotlightExclusion(directory: secretFolder),
            "Unlocked vault should allow Spotlight/Raycast indexing when indexWhenUnlocked is true"
        )
        try manager.lock(vaultID: record.id)
        XCTAssertTrue(
            SpotlightStealth.hasSpotlightExclusion(directory: secretFolder),
            "Locked vault must remain excluded from Spotlight/Raycast"
        )
    }

    func testPrivateReleaseProxyAgainstGitHub() async throws {
        guard let token = ProcessInfo.processInfo.environment["VEIL_GITHUB_PAT"], !token.isEmpty else {
            return
        }
        let proxy = PrivateReleaseProxy()
        let appcastURL = try proxy.start(repo: "raihankhan-rk/veil", token: token)
        defer { proxy.stop() }

        let (xmlData, xmlResp) = try await URLSession.shared.data(from: appcastURL)
        let xmlHTTP = try XCTUnwrap(xmlResp as? HTTPURLResponse)
        XCTAssertEqual(xmlHTTP.statusCode, 200)
        let xmlString = try XCTUnwrap(String(data: xmlData, encoding: .utf8))
        XCTAssertTrue(xmlString.contains("<rss"), "Appcast should be valid RSS XML")
        XCTAssertTrue(xmlString.contains("http://127.0.0.1:\(proxy.port)/asset/"), "Appcast enclosure URL should be rewritten to local proxy")

        // Extract rewritten asset URL and verify downloading the private release ZIP succeeds (including 302 redirect)
        let pattern = #"http://127\.0\.0\.1:\d+/asset/\d+"#
        let regex = try NSRegularExpression(pattern: pattern)
        let match = try XCTUnwrap(regex.firstMatch(in: xmlString, range: NSRange(xmlString.startIndex..., in: xmlString)))
        let assetURLStr = String(xmlString[Range(match.range, in: xmlString)!])
        let assetURL = try XCTUnwrap(URL(string: assetURLStr))

        let (zipData, zipResp) = try await URLSession.shared.data(from: assetURL)
        let zipHTTP = try XCTUnwrap(zipResp as? HTTPURLResponse)
        XCTAssertEqual(zipHTTP.statusCode, 200)
        XCTAssertGreaterThan(zipData.count, 100_000, "Downloaded Veil ZIP should be a real archive")
        XCTAssertEqual(zipData.prefix(2), Data([0x50, 0x4B]), "Downloaded asset should start with ZIP magic bytes PK")
    }

    func testDirectoryMetricsIgnoresMacOSVolumeMetadata() throws {
        let engine = SparsebundleEngine()
        let fsevents = targetFolder.appendingPathComponent(".fseventsd", isDirectory: true)
        try FileManager.default.createDirectory(at: fsevents, withIntermediateDirectories: true)
        try "fsevent-data".write(to: fsevents.appendingPathComponent("00000001"), atomically: true, encoding: .utf8)
        try "ds".write(to: targetFolder.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        try "real-data".write(to: targetFolder.appendingPathComponent("doc.txt"), atomically: true, encoding: .utf8)

        let metrics = try engine.directoryMetrics(at: targetFolder)
        XCTAssertEqual(metrics.fileCount, 1)
        XCTAssertEqual(metrics.totalBytes, 9)
    }
}

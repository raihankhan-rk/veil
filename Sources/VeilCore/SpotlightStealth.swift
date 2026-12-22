import Foundation
import Darwin

public enum SpotlightStealth {
    public static let neverIndexFilename = ".metadata_never_index"

    /// Places a hidden `.metadata_never_index` sentinel file in `directory`.
    /// macOS Spotlight (`mds` / `mdworker`) and Raycast File Search (which queries the Spotlight index)
    /// both respect this file without requiring root privileges.
    public static func excludeFromSpotlight(directory: URL) throws {
        let sentinel = directory.appendingPathComponent(neverIndexFilename)
        if !FileManager.default.fileExists(atPath: sentinel.path) {
            FileManager.default.createFile(atPath: sentinel.path, contents: Data(), attributes: nil)
        }
        // Hide the sentinel even if dotfiles are toggled in some views
        _ = setHiddenFlag(url: sentinel, hidden: true)
    }

    public static func removeSpotlightExclusion(directory: URL) {
        let sentinel = directory.appendingPathComponent(neverIndexFilename)
        try? FileManager.default.removeItem(at: sentinel)
    }

    public static func hasSpotlightExclusion(directory: URL) -> Bool {
        let sentinel = directory.appendingPathComponent(neverIndexFilename)
        return FileManager.default.fileExists(atPath: sentinel.path)
    }

    /// Best-effort `mdutil -i off` on a mounted volume (silently ignored if non-root lacks permission).
    public static func disableVolumeIndexingBestEffort(mountpoint: URL) {
        _ = try? ProcessRunner.run(
            executable: "/usr/bin/mdutil",
            arguments: ["-i", "off", mountpoint.path]
        )
    }

    /// Restricts a directory to owner-only (`0700`) so other local users cannot inspect vault storage.
    public static func restrictToOwnerOnly(directory: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    }

    /// Ensures a protected mountpoint looks completely ordinary (normal permissions, no hidden flag, no lock badge).
    public static func ensureNormalAppearance(folder: URL) {
        _ = setHiddenFlag(url: folder, hidden: false)
        // Keep standard rwxr-xr-x if somehow altered
        if let attrs = try? FileManager.default.attributesOfItem(atPath: folder.path),
           let perms = attrs[.posixPermissions] as? Int,
           perms == 0 {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
    }

    @discardableResult
    public static func setHiddenFlag(url: URL, hidden: Bool) -> Bool {
        var resourceValues = URLResourceValues()
        resourceValues.isHidden = hidden
        var mutableURL = url
        do {
            try mutableURL.setResourceValues(resourceValues)
            return true
        } catch {
            return false
        }
    }
}

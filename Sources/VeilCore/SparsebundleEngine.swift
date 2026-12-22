import Foundation
import Darwin

public struct SparsebundleEngine: Sendable {
    public init() {}

    /// Creates an AES-256 encrypted APFS sparsebundle at `bundleURL`.
    /// Sparsebundles only consume disk space for actual stored files (~15 MB empty overhead)
    /// while supporting up to `maxSize` (default 2t) dynamically.
    public func createEncryptedBundle(
        at bundleURL: URL,
        volumeName: String = "Data",
        maxSize: String = "2t",
        passphrase: String
    ) throws {
        let result = try ProcessRunner.run(
            executable: "/usr/bin/hdiutil",
            arguments: [
                "create",
                "-type", "SPARSEBUNDLE",
                "-size", maxSize,
                "-fs", "APFS",
                "-volname", volumeName,
                "-encryption", "AES-256",
                "-stdinpass",
                bundleURL.path
            ],
            stdin: passphrase
        )

        guard result.succeeded else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw VeilError.diskImageError(detail.isEmpty ? result.stdout : detail)
        }
    }

    /// Attaches an encrypted sparsebundle invisibly (`-nobrowse -noautoopen`) onto `mountpoint`.
    public func attach(
        bundleURL: URL,
        mountpoint: URL,
        passphrase: String
    ) throws {
        let result = try ProcessRunner.run(
            executable: "/usr/bin/hdiutil",
            arguments: [
                "attach",
                bundleURL.path,
                "-mountpoint", mountpoint.path,
                "-nobrowse",
                "-noautoopen",
                "-noverify",
                "-stdinpass"
            ],
            stdin: passphrase
        )

        guard result.succeeded else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw VeilError.diskImageError(detail.isEmpty ? result.stdout : detail)
        }
    }

    /// Detaches a mounted sparsebundle from `mountpoint`.
    public func detach(mountpoint: URL, force: Bool = false) throws {
        var args = ["detach", mountpoint.path]
        if force {
            args.append("-force")
        }

        let result = try ProcessRunner.run(
            executable: "/usr/bin/hdiutil",
            arguments: args
        )

        if !result.succeeded {
            let combined = (result.stderr + " " + result.stdout).lowercased()
            if !force && (combined.contains("busy") || combined.contains("in use") || combined.contains("couldn't unmount")) {
                let procs = blockingProcesses(at: mountpoint)
                throw VeilError.folderBusy(procs)
            }
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw VeilError.diskImageError(detail.isEmpty ? result.stdout : detail)
        }
    }

    /// Checks whether `mountpoint` currently has a separate filesystem mounted directly onto it.
    public func isMounted(at mountpoint: URL) -> Bool {
        let standardized = mountpoint.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path) else {
            return false
        }

        var pathStat = statfs()
        guard statfs(standardized.path, &pathStat) == 0 else {
            return false
        }

        let mountOnName = withUnsafePointer(to: &pathStat.f_mntonname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cStr in
                String(cString: cStr)
            }
        }

        let resolvedMount = URL(fileURLWithPath: mountOnName).resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedTarget = standardized.resolvingSymlinksInPath().standardizedFileURL.path
        return resolvedMount == resolvedTarget
    }

    /// Copies contents of `source` into `destination` preserving permissions, xattrs, and timestamps.
    public func copyContents(from source: URL, to destination: URL) throws {
        let result = try ProcessRunner.run(
            executable: "/usr/bin/ditto",
            arguments: [source.path, destination.path]
        )
        guard result.succeeded else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw VeilError.ioError("Failed to copy folder contents: \(detail)")
        }
    }

    /// Returns names of processes holding open file descriptors under `mountpoint`.
    public func blockingProcesses(at mountpoint: URL) -> [String] {
        guard let result = try? ProcessRunner.run(
            executable: "/usr/sbin/lsof",
            arguments: ["-F", "c", "+D", mountpoint.path]
        ) else {
            return []
        }

        var names = Set<String>()
        for line in result.stdout.split(separator: "\n") {
            if line.hasPrefix("c") {
                let name = String(line.dropFirst())
                if !name.isEmpty {
                    names.insert(name)
                }
            }
        }
        return names.sorted()
    }

    private static let ignoredMetadataNames: Set<String> = [
        SpotlightStealth.neverIndexFilename,
        ".fseventsd",
        ".Trashes",
        ".Spotlight-V100",
        ".TemporaryItems",
        ".DocumentRevisions-V100",
        ".DS_Store"
    ]

    /// Returns bytes currently used on the filesystem mounted at `mountpoint` in O(1) via `statfs`.
    public func mountedUsedBytes(at mountpoint: URL) -> UInt64 {
        var fs = statfs()
        guard statfs(mountpoint.path, &fs) == 0 else { return 0 }
        let blockSize = UInt64(fs.f_bsize)
        let usedBlocks = fs.f_blocks >= fs.f_bfree ? (fs.f_blocks - fs.f_bfree) : 0
        return usedBlocks * blockSize
    }

    /// Counts regular files & total byte size recursively (excluding macOS volume metadata).
    public func directoryMetrics(at directory: URL) throws -> (fileCount: Int, totalBytes: UInt64) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey],
            options: []
        ) else {
            throw VeilError.ioError("Unable to enumerate \(directory.path)")
        }

        var count = 0
        var totalBytes: UInt64 = 0

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if Self.ignoredMetadataNames.contains(name) {
                if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values.isRegularFile == true {
                count += 1
                totalBytes += UInt64(values.fileSize ?? 0)
            }
        }

        return (count, totalBytes)
    }
}

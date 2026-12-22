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

    /// Counts regular files, total bytes, and single largest file size recursively (excluding macOS volume metadata).
    public func directoryMetrics(at directory: URL) throws -> (fileCount: Int, totalBytes: UInt64, largestFileBytes: UInt64) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            throw VeilError.ioError("Unable to enumerate \(directory.path)")
        }

        var count = 0
        var totalBytes: UInt64 = 0
        var largestFileBytes: UInt64 = 0

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if Self.ignoredMetadataNames.contains(name) {
                if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true {
                continue
            }
            if values.isRegularFile == true {
                let size = UInt64(values.fileSize ?? 0)
                count += 1
                totalBytes += size
                if size > largestFileBytes {
                    largestFileBytes = size
                }
            }
        }

        return (count, totalBytes, largestFileBytes)
    }

    /// Streams contents from `source` to `destination` file-by-file, verifying each file's exact byte size
    /// before immediately deleting the source copy. Only requires temporary free disk space equal to the
    /// single largest file plus APFS metadata overhead.
    public func streamingMoveContents(
        from source: URL,
        to destination: URL,
        totalBytes: UInt64,
        onProgress: (@Sendable (_ copiedBytes: UInt64, _ copiedFiles: Int) -> Void)? = nil
    ) throws -> (movedFiles: Int, movedBytes: UInt64) {
        let fm = FileManager.default
        let sourceRoot = source.standardizedFileURL.path
        let prefix = sourceRoot.hasSuffix("/") ? sourceRoot : sourceRoot + "/"

        guard let enumerator = fm.enumerator(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            throw VeilError.ioError("Unable to enumerate \(source.path)")
        }

        var directories: [(relPath: String, url: URL)] = []
        var files: [(relPath: String, url: URL, size: UInt64)] = []
        var symlinks: [(relPath: String, url: URL)] = []

        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            if Self.ignoredMetadataNames.contains(name) {
                if (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }

            let itemPath = itemURL.standardizedFileURL.path
            guard itemPath.hasPrefix(prefix) else { continue }
            let relPath = String(itemPath.dropFirst(prefix.count))
            if relPath.isEmpty { continue }

            let values = try itemURL.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true {
                symlinks.append((relPath, itemURL))
            } else if values.isDirectory == true {
                directories.append((relPath, itemURL))
            } else if values.isRegularFile == true {
                files.append((relPath, itemURL, UInt64(values.fileSize ?? 0)))
            }
        }

        // 1. Recreate directory hierarchy in destination
        for dir in directories {
            let dstDir = destination.appendingPathComponent(dir.relPath, isDirectory: true)
            if !fm.fileExists(atPath: dstDir.path) {
                try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
            }
        }

        // 2. Move symlinks without following targets
        for sym in symlinks {
            let dstSym = destination.appendingPathComponent(sym.relPath)
            let parent = dstSym.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            if fm.fileExists(atPath: dstSym.path) {
                try fm.removeItem(at: dstSym)
            }
            let target = try fm.destinationOfSymbolicLink(atPath: sym.url.path)
            try fm.createSymbolicLink(atPath: dstSym.path, withDestinationPath: target)
            try fm.removeItem(at: sym.url)
        }

        // 3. Stream regular files one-by-one: copyfile(COPYFILE_ALL) -> verify size -> delete original
        var movedFiles = 0
        var movedBytes: UInt64 = 0
        var lastReport = Date.distantPast

        for file in files {
            let dstFile = destination.appendingPathComponent(file.relPath)
            let parent = dstFile.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            if fm.fileExists(atPath: dstFile.path) {
                try fm.removeItem(at: dstFile)
            }

            let rc = copyfile(
                file.url.path,
                dstFile.path,
                nil,
                copyfile_flags_t(COPYFILE_ALL | COPYFILE_NOFOLLOW)
            )
            guard rc == 0 else {
                let errMsg = String(cString: strerror(errno))
                throw VeilError.ioError("Failed copying \"\(file.relPath)\": \(errMsg)")
            }

            // Verify exact byte size before removing original
            let dstAttrs = try fm.attributesOfItem(atPath: dstFile.path)
            let dstSize = (dstAttrs[.size] as? NSNumber)?.uint64Value ?? 0
            guard dstSize == file.size else {
                try? fm.removeItem(at: dstFile)
                throw VeilError.verificationFailed(
                    "Size mismatch for \"\(file.relPath)\": expected \(file.size) bytes, wrote \(dstSize) bytes."
                )
            }

            // Immediately free disk space on source volume
            try fm.removeItem(at: file.url)

            movedFiles += 1
            movedBytes += file.size

            let now = Date()
            if now.timeIntervalSince(lastReport) >= 0.12 || movedFiles == files.count {
                lastReport = now
                onProgress?(min(movedBytes, totalBytes), movedFiles)
            }
        }

        // 4. Clean up remaining empty subdirectories & ignored .DS_Store files inside source (bottom-up)
        let sortedDirs = directories.sorted { $0.relPath.count > $1.relPath.count }
        for dir in sortedDirs {
            let ds = dir.url.appendingPathComponent(".DS_Store")
            if fm.fileExists(atPath: ds.path) {
                try? fm.removeItem(at: ds)
            }
            try? fm.removeItem(at: dir.url)
        }
        let rootDS = source.appendingPathComponent(".DS_Store")
        if fm.fileExists(atPath: rootDS.path) {
            try? fm.removeItem(at: rootDS)
        }

        return (movedFiles, movedBytes)
    }
}

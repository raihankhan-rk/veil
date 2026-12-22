import Foundation

public struct VaultRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var displayName: String
    public var folderPath: String
    public let createdAt: Date
    public var sparsebundleFilename: String
    public var volumeName: String

    public init(
        id: UUID = UUID(),
        displayName: String,
        folderPath: String,
        createdAt: Date = Date(),
        sparsebundleFilename: String? = nil,
        volumeName: String = "Data"
    ) {
        self.id = id
        self.displayName = displayName
        self.folderPath = URL(fileURLWithPath: folderPath).standardizedFileURL.path
        self.createdAt = createdAt
        self.sparsebundleFilename = sparsebundleFilename ?? "\(id.uuidString).sparsebundle"
        self.volumeName = volumeName
    }
}

public enum VaultLockState: Equatable, Sendable {
    case locked
    case unlocked
    case missing
}

public struct VeilSettings: Codable, Equatable, Sendable {
    public var autoLockIdleMinutes: Int
    public var lockOnSleep: Bool
    public var lockOnScreenLock: Bool
    public var lockOnQuit: Bool
    public var forceLockOnSystemEvents: Bool
    public var stealthMenuBarIcon: Bool
    public var githubRepo: String
    public var customAppcastURL: String

    public init(
        autoLockIdleMinutes: Int = 15,
        lockOnSleep: Bool = true,
        lockOnScreenLock: Bool = true,
        lockOnQuit: Bool = true,
        forceLockOnSystemEvents: Bool = true,
        stealthMenuBarIcon: Bool = true,
        githubRepo: String = "raihankhan-rk/veil",
        customAppcastURL: String = ""
    ) {
        self.autoLockIdleMinutes = autoLockIdleMinutes
        self.lockOnSleep = lockOnSleep
        self.lockOnScreenLock = lockOnScreenLock
        self.lockOnQuit = lockOnQuit
        self.forceLockOnSystemEvents = forceLockOnSystemEvents
        self.stealthMenuBarIcon = stealthMenuBarIcon
        self.githubRepo = githubRepo
        self.customAppcastURL = customAppcastURL
    }
}

public enum VeilError: LocalizedError, Equatable {
    case invalidFolder(String)
    case alreadyProtected(String)
    case vaultNotFound
    case authenticationFailed(String)
    case keychainError(String)
    case diskImageError(String)
    case folderBusy([String])
    case verificationFailed(String)
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFolder(let reason):
            return reason
        case .alreadyProtected(let path):
            return "This folder is already protected: \(path)"
        case .vaultNotFound:
            return "Protected folder record could not be found."
        case .authenticationFailed(let reason):
            return "Authentication failed: \(reason)"
        case .keychainError(let reason):
            return "Keychain error: \(reason)"
        case .diskImageError(let reason):
            return "Encrypted vault error: \(reason)"
        case .folderBusy(let processes):
            if processes.isEmpty {
                return "Folder is currently in use by another app. Close open files or choose Force Lock."
            }
            return "Folder is in use by: \(processes.joined(separator: ", ")). Close open files or choose Force Lock."
        case .verificationFailed(let reason):
            return "Integrity check failed: \(reason)"
        case .ioError(let reason):
            return "File operation failed: \(reason)"
        }
    }
}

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
    public var disguiseMenuBarUI: Bool
    public var indexWhenUnlocked: Bool
    public var githubRepo: String
    public var customAppcastURL: String

    public init(
        autoLockIdleMinutes: Int = 15,
        lockOnSleep: Bool = true,
        lockOnScreenLock: Bool = true,
        lockOnQuit: Bool = true,
        forceLockOnSystemEvents: Bool = true,
        stealthMenuBarIcon: Bool = true,
        disguiseMenuBarUI: Bool = true,
        indexWhenUnlocked: Bool = true,
        githubRepo: String = "raihankhan-rk/veil",
        customAppcastURL: String = ""
    ) {
        self.autoLockIdleMinutes = autoLockIdleMinutes
        self.lockOnSleep = lockOnSleep
        self.lockOnScreenLock = lockOnScreenLock
        self.lockOnQuit = lockOnQuit
        self.forceLockOnSystemEvents = forceLockOnSystemEvents
        self.stealthMenuBarIcon = stealthMenuBarIcon
        self.disguiseMenuBarUI = disguiseMenuBarUI
        self.indexWhenUnlocked = indexWhenUnlocked
        self.githubRepo = githubRepo
        self.customAppcastURL = customAppcastURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoLockIdleMinutes = try c.decodeIfPresent(Int.self, forKey: .autoLockIdleMinutes) ?? 15
        lockOnSleep = try c.decodeIfPresent(Bool.self, forKey: .lockOnSleep) ?? true
        lockOnScreenLock = try c.decodeIfPresent(Bool.self, forKey: .lockOnScreenLock) ?? true
        lockOnQuit = try c.decodeIfPresent(Bool.self, forKey: .lockOnQuit) ?? true
        forceLockOnSystemEvents = try c.decodeIfPresent(Bool.self, forKey: .forceLockOnSystemEvents) ?? true
        stealthMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .stealthMenuBarIcon) ?? true
        disguiseMenuBarUI = try c.decodeIfPresent(Bool.self, forKey: .disguiseMenuBarUI) ?? true
        indexWhenUnlocked = try c.decodeIfPresent(Bool.self, forKey: .indexWhenUnlocked) ?? true
        githubRepo = try c.decodeIfPresent(String.self, forKey: .githubRepo) ?? "raihankhan-rk/veil"
        customAppcastURL = try c.decodeIfPresent(String.self, forKey: .customAppcastURL) ?? ""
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

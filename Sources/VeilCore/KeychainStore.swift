import Foundation
import Security

public protocol SecretStoring: Sendable {
    func saveSecret(_ secret: String, service: String, account: String) throws
    func loadSecret(service: String, account: String) throws -> String
    func deleteSecret(service: String, account: String) throws
    func hasSecret(service: String, account: String) -> Bool
}

public final class KeychainStore: SecretStoring, @unchecked Sendable {
    public static let vaultService = "com.veil.vault.passphrase"
    public static let githubTokenService = "com.veil.updates.github-token"
    public static let githubTokenAccount = "default"

    public init() {}

    public func saveSecret(_ secret: String, service: String, account: String) throws {
        guard let data = secret.data(using: .utf8) else {
            throw VeilError.keychainError("Unable to encode secret.")
        }

        // Remove any existing item first to avoid errSecDuplicateItem
        try? deleteSecret(service: service, account: account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw VeilError.keychainError(Self.message(for: status))
        }
    }

    public func loadSecret(service: String, account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let secret = String(data: data, encoding: .utf8)
        else {
            throw VeilError.keychainError(Self.message(for: status))
        }
        return secret
    }

    public func deleteSecret(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VeilError.keychainError(Self.message(for: status))
        }
    }

    public func hasSecret(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: false,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private static func message(for status: OSStatus) -> String {
        if let text = SecCopyErrorMessageString(status, nil) as String? {
            return "\(text) (\(status))"
        }
        return "OSStatus \(status)"
    }
}

public final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init() {}

    public func saveSecret(_ secret: String, service: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage["\(service)::\(account)"] = secret
    }

    public func loadSecret(service: String, account: String) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let val = storage["\(service)::\(account)"] else {
            throw VeilError.keychainError("Secret not found.")
        }
        return val
    }

    public func deleteSecret(service: String, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: "\(service)::\(account)")
    }

    public func hasSecret(service: String, account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage["\(service)::\(account)"] != nil
    }
}

public enum PassphraseGenerator {
    public static func generate(byteCount: Int = 32) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw VeilError.keychainError("Unable to generate random encryption key (\(status)).")
        }
        return Data(bytes).base64EncodedString()
    }
}

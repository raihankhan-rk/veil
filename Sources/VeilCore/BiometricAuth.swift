import Foundation
import LocalAuthentication

public protocol BiometricAuthenticating: Sendable {
    func authenticate(reason: String) async throws
    var biometryDescription: String { get }
}

public final class MacBiometricAuthenticator: BiometricAuthenticating, @unchecked Sendable {
    public init() {}

    public var biometryDescription: String {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .touchID:
                return "Touch ID"
            case .faceID:
                return "Face ID"
            case .opticID:
                return "Optic ID"
            default:
                return "Biometrics"
            }
        }
        return "macOS Password"
    }

    public func authenticate(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        context.localizedFallbackTitle = "Use Password"

        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            let msg = authError?.localizedDescription ?? "Device authentication is unavailable."
            throw VeilError.authenticationFailed(msg)
        }

        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if !success {
                throw VeilError.authenticationFailed("Authentication was not granted.")
            }
        } catch let error as VeilError {
            throw error
        } catch {
            throw VeilError.authenticationFailed(error.localizedDescription)
        }
    }
}

public final class MockBiometricAuthenticator: BiometricAuthenticating, @unchecked Sendable {
    public var shouldSucceed: Bool
    public var failureReason: String
    public private(set) var lastReason: String?

    public init(shouldSucceed: Bool = true, failureReason: String = "Mock authentication denied") {
        self.shouldSucceed = shouldSucceed
        self.failureReason = failureReason
    }

    public var biometryDescription: String { "Touch ID (Mock)" }

    public func authenticate(reason: String) async throws {
        lastReason = reason
        if !shouldSucceed {
            throw VeilError.authenticationFailed(failureReason)
        }
    }
}

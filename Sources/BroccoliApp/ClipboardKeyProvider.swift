import Foundation
import Security

/// Decides when Broccoli asks the keychain for the clipboard key. Automatic requests never
/// present authentication UI. A refused or failed request is not repeated on every settings
/// change; a deliberate user retry can ask again, with only one request active at a time.
struct ClipboardKeyRequestGate {
    private(set) var isRequesting = false
    private(set) var hasFailed = false

    /// Turning history off clears an earlier failure. Only an explicit retry bypasses it.
    mutating func beginRequest(
        historyEnabled: Bool,
        historyRunning: Bool,
        userInitiated: Bool = false
    ) -> Bool {
        guard historyEnabled else {
            hasFailed = false
            return false
        }
        guard !historyRunning, !isRequesting, !hasFailed || userInitiated else { return false }
        isRequesting = true
        return true
    }

    mutating func finish(succeeded: Bool) {
        isRequesting = false
        hasFailed = !succeeded
    }
}

enum ClipboardKeyLoadResult: Sendable, Equatable {
    case available(Data)
    case requiresAuthorization
    case unavailable(OSStatus)
}

enum ClipboardKeyProvider {
    private static let service = "\(AppIdentity.bundleIdentifier).clipboard"
    private static let account = "history-encryption-key-v1"
    private static let operationLock = NSLock()

    /// A bounded seam for testing failure handling without reading or modifying real keys.
    struct Operations {
        var copyMatching: (CFDictionary, inout CFTypeRef?) -> OSStatus = {
            SecItemCopyMatching($0, &$1)
        }
        var add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
        var getInteractionAllowed: (inout Bool) -> OSStatus = {
            var allowed: DarwinBoolean = false
            let status = SecKeychainGetUserInteractionAllowed(&allowed)
            $0 = allowed.boolValue
            return status
        }
        var setInteractionAllowed: (Bool) -> OSStatus = {
            SecKeychainSetUserInteractionAllowed($0)
        }
    }

    /// The caller may allow authentication UI only in response to an explicit user action.
    /// Existing keys are never replaced, even when access is refused or their data is invalid.
    static func loadOrCreate(
        allowUserInteraction: Bool = false,
        operations: Operations = Operations()
    ) -> ClipboardKeyLoadResult {
        // The existing key lives in the file-based login keychain, whose legacy operations
        // can ignore SecItem's UI query flag. This is the app's sole Keychain access path;
        // serialize it while temporarily changing the process-local interaction setting.
        operationLock.lock()
        defer { operationLock.unlock() }
        var previousInteractionAllowed = false
        let getStatus = operations.getInteractionAllowed(&previousInteractionAllowed)
        guard getStatus == errSecSuccess else { return failure(getStatus) }
        var restoreStatus = errSecSuccess
        let result: ClipboardKeyLoadResult = {
            defer { restoreStatus = operations.setInteractionAllowed(previousInteractionAllowed) }
            let setStatus = operations.setInteractionAllowed(allowUserInteraction)
            guard setStatus == errSecSuccess else { return failure(setStatus) }
            return requestKey(allowUserInteraction: allowUserInteraction, operations: operations)
        }()
        guard restoreStatus == errSecSuccess else { return failure(restoreStatus) }
        return result
    }

    private static func requestKey(
        allowUserInteraction: Bool,
        operations: Operations
    ) -> ClipboardKeyLoadResult {
        let authenticationUI = allowUserInteraction
            ? kSecUseAuthenticationUIAllow : kSecUseAuthenticationUIFail
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecUseAuthenticationUI: authenticationUI,
        ]
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            return validatedKey(result)
        }
        guard status == errSecItemNotFound else { return failure(status) }

        var bytes = [UInt8](repeating: 0, count: 32)
        let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard randomStatus == errSecSuccess else { return failure(randomStatus) }
        let data = Data(bytes)
        let add: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecUseAuthenticationUI: authenticationUI,
            kSecValueData: data,
        ]
        let addStatus = operations.add(add as CFDictionary)
        if addStatus == errSecSuccess { return .available(data) }
        if addStatus == errSecDuplicateItem {
            // Another request may have created the item since the initial lookup. Read that
            // exact key rather than replacing it or returning the unused random bytes.
            result = nil
            let reloadStatus = operations.copyMatching(query as CFDictionary, &result)
            return reloadStatus == errSecSuccess ? validatedKey(result) : failure(reloadStatus)
        }
        return failure(addStatus)
    }

    private static func validatedKey(_ result: CFTypeRef?) -> ClipboardKeyLoadResult {
        guard let data = result as? Data, data.count == 32 else { return .unavailable(errSecDecode) }
        return .available(data)
    }

    private static func failure(_ status: OSStatus) -> ClipboardKeyLoadResult {
        switch status {
        case errSecInteractionNotAllowed, errSecInteractionRequired, errSecAuthFailed, errSecUserCanceled:
            .requiresAuthorization
        default:
            .unavailable(status)
        }
    }
}

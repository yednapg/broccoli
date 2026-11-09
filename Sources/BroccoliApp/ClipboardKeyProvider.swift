import Foundation
import LocalAuthentication
import Security

/// Serializes silent clipboard-key requests and bounds retries after a failure. A deliberate
/// retry bypasses an earlier failure but never permits authentication UI.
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
    case available(Data, isNew: Bool)
    case sessionOnly(Data)
    case temporarilyUnavailable
    case unavailable(OSStatus)
}

enum ClipboardKeyProvider {
    // The legacy item is deliberately never read, changed, or deleted. Its access controls
    // can require a password, and the new storage generation does not need its key.
    private static let account = "history-encryption-key-v2"

    enum StorageCapability: Sendable, Equatable {
        case persistent
        case sessionOnly
        case unavailable(OSStatus)
    }

    /// A bounded seam for testing failure handling without reading or modifying real keys.
    struct Operations {
        var copyMatching: (CFDictionary, inout CFTypeRef?) -> OSStatus = {
            SecItemCopyMatching($0, &$1)
        }
        var add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
        var storageCapability: () -> StorageCapability = {
            ClipboardKeyProvider.currentStorageCapability()
        }
        var randomBytes: (inout [UInt8]) -> OSStatus = { bytes in
            SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        }
    }

    /// Every request is noninteractive. Builds without a provisioned app identity use a
    /// session key without touching Keychain. An entitled build never falls back on an error.
    static func loadOrCreate(
        operations: Operations = Operations(),
        bundleIdentifier: String = AppIdentity.bundleIdentifier
    ) -> ClipboardKeyLoadResult {
        let service = "\(bundleIdentifier).clipboard.v2"
        switch operations.storageCapability() {
        case .persistent:
            break
        case .sessionOnly:
            switch randomKey(operations: operations) {
            case .success(let data): return .sessionOnly(data)
            case .failure(let status): return .unavailable(status)
            }
        case .unavailable(let status):
            return .unavailable(status)
        }
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false,
            kSecUseAuthenticationContext: context,
        ]
        var result: CFTypeRef?
        let status = operations.copyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            return validatedKey(result)
        }
        guard status == errSecItemNotFound else { return failure(status) }

        let data: Data
        switch randomKey(operations: operations) {
        case .success(let key): data = key
        case .failure(let status): return .unavailable(status)
        }
        let add: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: false,
            kSecUseAuthenticationContext: context,
            kSecValueData: data,
        ]
        let addStatus = operations.add(add as CFDictionary)
        if addStatus == errSecSuccess { return .available(data, isNew: true) }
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
        return .available(data, isNew: false)
    }

    private enum RandomKeyResult {
        case success(Data)
        case failure(OSStatus)
    }

    private static func randomKey(operations: Operations) -> RandomKeyResult {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = operations.randomBytes(&bytes)
        guard status == errSecSuccess else { return .failure(status) }
        guard bytes.count == 32 else { return .failure(errSecDecode) }
        return .success(Data(bytes))
    }

    private static func currentStorageCapability() -> StorageCapability {
        var code: SecCode?
        let selfStatus = SecCodeCopySelf([], &code)
        guard selfStatus == errSecSuccess else { return .unavailable(selfStatus) }
        guard let code else { return .unavailable(errSecInternalComponent) }
        var staticCode: SecStaticCode?
        let staticStatus = SecCodeCopyStaticCode(code, [], &staticCode)
        guard staticStatus == errSecSuccess else { return .unavailable(staticStatus) }
        guard let staticCode else { return .unavailable(errSecInternalComponent) }
        var information: CFDictionary?
        let informationStatus = SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information
        )
        guard informationStatus == errSecSuccess else { return .unavailable(informationStatus) }
        guard let information else { return .unavailable(errSecInternalComponent) }
        return hasPersistentStorageEntitlements(signingInformation: information as NSDictionary)
            ? .persistent : .sessionOnly
    }

    /// This selects the backend; Keychain still enforces the entitlements and provisioning
    /// profile on every operation. Mere possession of these strings cannot grant access.
    static func hasPersistentStorageEntitlements(signingInformation: NSDictionary) -> Bool {
        guard let team = signingInformation[kSecCodeInfoTeamIdentifier] as? String,
              !team.isEmpty,
              let entitlements = signingInformation[kSecCodeInfoEntitlementsDict] as? [String: Any],
              let applicationIdentifier = entitlements["com.apple.application-identifier"] as? String,
              !applicationIdentifier.isEmpty else { return false }
        // The application identifier itself establishes a private default access group;
        // an additional keychain-access-groups entitlement is optional.
        return true
    }

    private static func failure(_ status: OSStatus) -> ClipboardKeyLoadResult {
        switch status {
        case errSecInteractionNotAllowed, errSecInteractionRequired, errSecAuthFailed,
             errSecUserCanceled, errSecNotAvailable:
            .temporarilyUnavailable
        default:
            .unavailable(status)
        }
    }
}

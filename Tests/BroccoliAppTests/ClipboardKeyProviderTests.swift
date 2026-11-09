import LocalAuthentication
import Security
import XCTest
@testable import BroccoliApp

/// Injected operations never read or change the user's Keychain.
final class ClipboardKeyProviderTests: XCTestCase {
    private let generatedKey = Data(repeating: 5, count: 32)

    func testEachDistributionUsesItsOwnClipboardService() {
        for distribution in AppDistribution.allCases {
            var receivedService: String?
            let operations = operations(copyMatching: { query, result in
                receivedService = (query as NSDictionary)[kSecAttrService] as? String
                result = self.generatedKey as CFData
                return errSecSuccess
            })
            XCTAssertEqual(
                ClipboardKeyProvider.loadOrCreate(
                    operations: operations, bundleIdentifier: distribution.bundleIdentifier),
                .available(generatedKey, isNew: false))
            XCTAssertEqual(receivedService, "\(distribution.bundleIdentifier).clipboard.v2")
        }
    }

    func testExistingModernKeyIsReadWithoutAuthenticationUI() {
        let existingKey = Data(repeating: 7, count: 32)
        let operations = operations(copyMatching: { query, result in
            self.assertNoninteractiveModernPolicy(query)
            XCTAssertEqual((query as NSDictionary)[kSecReturnData] as? Bool, true)
            XCTAssertEqual((query as NSDictionary)[kSecMatchLimit] as? String, kSecMatchLimitOne as String)
            result = existingKey as CFData
            return errSecSuccess
        })
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .available(existingKey, isNew: false))
    }

    func testNewModernKeyUsesDeviceOnlyBackgroundAccessWithoutUserPresence() {
        var didAdd = false
        let operations = operations(
            copyMatching: { query, _ in
                self.assertNoninteractiveModernPolicy(query)
                return errSecItemNotFound
            },
            add: { query in
                self.assertNoninteractiveModernPolicy(query)
                let attributes = query as NSDictionary
                XCTAssertEqual(attributes[kSecAttrAccessible] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
                XCTAssertNil(attributes[kSecAttrAccessControl], "History must not demand password or biometric presence")
                XCTAssertEqual(attributes[kSecValueData] as? Data, self.generatedKey)
                XCTAssertNil(attributes[kSecReturnData])
                didAdd = true
                return errSecSuccess
            }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .available(generatedKey, isNew: true))
        XCTAssertTrue(didAdd)
    }

    func testBuildWithoutPersistentStorageEntitlementsNeverTouchesKeychain() {
        let operations = operations(
            persistentStorageAvailable: false,
            copyMatching: { _, _ in XCTFail("Session history must not query Keychain"); return errSecInternalComponent },
            add: { _ in XCTFail("Session history must not create a Keychain item"); return errSecInternalComponent }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .sessionOnly(generatedKey))
    }

    func testSigningIntrospectionFailureDoesNotGenerateAKeyOrFallBackToSessionHistory() {
        for status in [errSecInternalComponent, errSecCSStaticCodeNotFound, errSecCSUnsigned] {
            var operations = operations(
                copyMatching: { _, _ in XCTFail("An unknown identity must not query Keychain"); return errSecSuccess },
                add: { _ in XCTFail("An unknown identity must not create a Keychain item"); return errSecSuccess }
            )
            operations.storageCapability = { .unavailable(status) }
            operations.randomBytes = { _ in XCTFail("An unknown identity must not replace persistent history with a session key"); return errSecSuccess }
            XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(status))
        }
    }

    func testTemporaryFailuresNeverCreateReplacementKeysOrFallBackToSessionHistory() {
        for status in [errSecInteractionNotAllowed, errSecInteractionRequired, errSecAuthFailed, errSecUserCanceled, errSecNotAvailable] {
            var operations = operations(copyMatching: { query, _ in
                self.assertNoninteractiveModernPolicy(query)
                return status
            })
            operations.randomBytes = { _ in XCTFail("A failed lookup must not rotate the encryption key"); return errSecSuccess }
            XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .temporarilyUnavailable)
        }
    }

    func testMissingEntitlementErrorInProvisionedPathFailsClosed() {
        let operations = operations(copyMatching: { _, _ in errSecMissingEntitlement })
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecMissingEntitlement))
    }

    func testHardFailureDoesNotCreateReplacementKey() {
        let operations = operations(copyMatching: { _, _ in errSecInternalComponent })
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecInternalComponent))
    }

    func testMalformedExistingKeysNeverCauseReplacement() {
        let invalidValues: [CFTypeRef?] = [nil, Data(repeating: 7, count: 16) as CFData, "invalid" as CFString]
        for value in invalidValues {
            let operations = operations(copyMatching: { _, result in
                result = value
                return errSecSuccess
            })
            XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecDecode))
        }
    }

    func testConcurrentCreationReadsWinningKeyWithoutMarkingItNew() {
        let winningKey = Data(repeating: 9, count: 32)
        var lookups = 0
        let operations = operations(
            copyMatching: { query, result in
                self.assertNoninteractiveModernPolicy(query)
                lookups += 1
                guard lookups > 1 else { return errSecItemNotFound }
                result = winningKey as CFData
                return errSecSuccess
            },
            add: { query in
                self.assertNoninteractiveModernPolicy(query)
                return errSecDuplicateItem
            }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .available(winningKey, isNew: false))
        XCTAssertEqual(lookups, 2)
    }

    func testUnavailableWinningKeyDoesNotReturnUnusedGeneratedKey() {
        var lookups = 0
        let operations = operations(
            copyMatching: { query, _ in
                self.assertNoninteractiveModernPolicy(query)
                lookups += 1
                return lookups == 1 ? errSecItemNotFound : errSecInteractionNotAllowed
            },
            add: { _ in errSecDuplicateItem }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .temporarilyUnavailable)
        XCTAssertEqual(lookups, 2)
    }

    func testCreationThatWouldNeedAuthenticationStaysNoninteractive() {
        let operations = operations(
            copyMatching: { _, _ in errSecItemNotFound },
            add: { query in
                self.assertNoninteractiveModernPolicy(query)
                return errSecInteractionNotAllowed
            }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .temporarilyUnavailable)
    }

    func testRandomGenerationFailureDoesNotCreatePersistentKey() {
        var operations = operations(copyMatching: { _, _ in errSecItemNotFound })
        operations.randomBytes = { _ in errSecAllocate }
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecAllocate))
    }

    func testRandomGenerationFailureDoesNotStartSessionHistory() {
        var operations = operations(
            persistentStorageAvailable: false,
            copyMatching: { _, _ in XCTFail("Session history must not query Keychain"); return errSecInternalComponent }
        )
        operations.randomBytes = { _ in errSecAllocate }
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecAllocate))
    }

    func testMalformedRandomOutputFailsClosed() {
        var operations = operations(copyMatching: { _, _ in errSecItemNotFound })
        operations.randomBytes = { $0 = [1]; return errSecSuccess }
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecDecode))
    }

    func testCapabilityRequiresSignedTeamAndPrivateApplicationIdentifier() {
        let entitlements: [String: Any] = ["com.apple.application-identifier": "TEAM.dev.gauravpandey.broccoli"]
        XCTAssertTrue(ClipboardKeyProvider.hasPersistentStorageEntitlements(signingInformation: [
            kSecCodeInfoTeamIdentifier: "TEAM",
            kSecCodeInfoEntitlementsDict: entitlements,
        ]))
        XCTAssertFalse(ClipboardKeyProvider.hasPersistentStorageEntitlements(signingInformation: [
            kSecCodeInfoEntitlementsDict: entitlements,
        ]))
        XCTAssertFalse(ClipboardKeyProvider.hasPersistentStorageEntitlements(signingInformation: [
            kSecCodeInfoTeamIdentifier: "TEAM",
        ]))
        XCTAssertFalse(ClipboardKeyProvider.hasPersistentStorageEntitlements(signingInformation: [
            kSecCodeInfoTeamIdentifier: "TEAM",
            kSecCodeInfoEntitlementsDict: ["com.apple.application-identifier": ""],
        ]))
    }

    private func operations(
        persistentStorageAvailable: Bool = true,
        copyMatching: @escaping (CFDictionary, inout CFTypeRef?) -> OSStatus,
        add: @escaping (CFDictionary) -> OSStatus = { _ in
            XCTFail("An inaccessible or existing key must never be replaced")
            return errSecInternalComponent
        }
    ) -> ClipboardKeyProvider.Operations {
        ClipboardKeyProvider.Operations(
            copyMatching: copyMatching,
            add: add,
            storageCapability: { persistentStorageAvailable ? .persistent : .sessionOnly },
            randomBytes: { bytes in
                bytes = Array(self.generatedKey)
                return errSecSuccess
            }
        )
    }

    private func assertNoninteractiveModernPolicy(
        _ query: CFDictionary,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let attributes = query as NSDictionary
        XCTAssertEqual(attributes[kSecAttrService] as? String, "dev.gauravpandey.broccoli.clipboard.v2", file: file, line: line)
        XCTAssertEqual(attributes[kSecAttrAccount] as? String, "history-encryption-key-v2", file: file, line: line)
        XCTAssertEqual(attributes[kSecUseDataProtectionKeychain] as? Bool, true, file: file, line: line)
        XCTAssertEqual(attributes[kSecAttrSynchronizable] as? Bool, false, file: file, line: line)
        let context = attributes[kSecUseAuthenticationContext] as? LAContext
        XCTAssertNotNil(context, file: file, line: line)
        XCTAssertEqual(context?.interactionNotAllowed, true, file: file, line: line)
        XCTAssertNil(attributes[kSecAttrAccessControl], file: file, line: line)
    }
}

import Security
import XCTest
@testable import BroccoliApp

final class ClipboardKeyProviderTests: XCTestCase {
    func testAutomaticLookupDoesNotAllowAuthenticationUI() {
        var didAdd = false
        let operations = operations(
            copyMatching: { query, _ in
                XCTAssertEqual(self.authenticationUI(query), kSecUseAuthenticationUIFail as String)
                return errSecInteractionNotAllowed
            },
            add: { _ in didAdd = true; return errSecSuccess }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .requiresAuthorization)
        XCTAssertFalse(didAdd, "Inaccessible existing keys must never be replaced")
    }

    func testExplicitRequestAllowsAuthenticationUIAndPreservesExistingKey() {
        let existingKey = Data(repeating: 7, count: 32)
        let operations = operations(
            copyMatching: { query, result in
                XCTAssertEqual(self.authenticationUI(query), kSecUseAuthenticationUIAllow as String)
                result = existingKey as CFData
                return errSecSuccess
            },
            add: { _ in XCTFail("Existing key must not be replaced"); return errSecDuplicateItem }
        )
        XCTAssertEqual(
            ClipboardKeyProvider.loadOrCreate(allowUserInteraction: true, operations: operations),
            .available(existingKey)
        )
    }

    func testAutomaticCreationDoesNotAllowAuthenticationUI() {
        let operations = operations(
            copyMatching: { _, _ in errSecItemNotFound },
            add: { query in
                XCTAssertEqual(self.authenticationUI(query), kSecUseAuthenticationUIFail as String)
                return errSecInteractionNotAllowed
            }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .requiresAuthorization)
    }

    func testExplicitCreationAllowsAuthenticationUI() {
        let operations = operations(
            copyMatching: { _, _ in errSecItemNotFound },
            add: { query in
                XCTAssertEqual(self.authenticationUI(query), kSecUseAuthenticationUIAllow as String)
                return errSecAuthFailed
            }
        )
        XCTAssertEqual(
            ClipboardKeyProvider.loadOrCreate(allowUserInteraction: true, operations: operations),
            .requiresAuthorization
        )
    }

    func testHardFailureDoesNotCreateReplacementKey() {
        let operations = operations(
            copyMatching: { _, _ in errSecNotAvailable },
            add: { _ in XCTFail("Unavailable keychain must not create a replacement"); return errSecSuccess }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecNotAvailable))
    }

    func testMalformedKeyDoesNotCreateReplacementKey() {
        let operations = operations(
            copyMatching: { _, result in
                result = Data(repeating: 7, count: 16) as CFData
                return errSecSuccess
            },
            add: { _ in XCTFail("Invalid key must not be replaced"); return errSecSuccess }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecDecode))
    }

    func testConcurrentCreationReadsTheWinningKey() {
        let existingKey = Data(repeating: 9, count: 32)
        var lookups = 0
        let operations = operations(
            copyMatching: { query, result in
                XCTAssertEqual(self.authenticationUI(query), kSecUseAuthenticationUIFail as String)
                lookups += 1
                guard lookups > 1 else { return errSecItemNotFound }
                result = existingKey as CFData
                return errSecSuccess
            },
            add: { _ in errSecDuplicateItem }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .available(existingKey))
        XCTAssertEqual(lookups, 2)
    }

    func testCanceledExplicitRequestStillRequiresAuthorization() {
        let operations = operations(copyMatching: { _, _ in errSecUserCanceled })
        XCTAssertEqual(
            ClipboardKeyProvider.loadOrCreate(allowUserInteraction: true, operations: operations),
            .requiresAuthorization
        )
    }

    func testEveryAuthenticationFailureRequiresExplicitAuthorization() {
        for status in [errSecInteractionNotAllowed, errSecInteractionRequired, errSecAuthFailed, errSecUserCanceled] {
            let operations = operations(copyMatching: { _, _ in status })
            XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .requiresAuthorization)
        }
    }

    func testAutomaticRequestRestoresPreviousInteractionSettingAfterFailure() {
        var changes: [Bool] = []
        let operations = ClipboardKeyProvider.Operations(
            copyMatching: { _, _ in
                XCTAssertEqual(changes, [false])
                return errSecAuthFailed
            },
            add: { _ in XCTFail("Existing key must not be replaced"); return errSecSuccess },
            getInteractionAllowed: { $0 = true; return errSecSuccess },
            setInteractionAllowed: { changes.append($0); return errSecSuccess }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .requiresAuthorization)
        XCTAssertEqual(changes, [false, true])
    }

    func testExplicitRequestRestoresPreviousInteractionSettingAfterSuccess() {
        let existingKey = Data(repeating: 7, count: 32)
        var changes: [Bool] = []
        let operations = ClipboardKeyProvider.Operations(
            copyMatching: { _, result in
                XCTAssertEqual(changes, [true])
                result = existingKey as CFData
                return errSecSuccess
            },
            add: { _ in XCTFail("Existing key must not be replaced"); return errSecSuccess },
            getInteractionAllowed: { $0 = false; return errSecSuccess },
            setInteractionAllowed: { changes.append($0); return errSecSuccess }
        )
        XCTAssertEqual(
            ClipboardKeyProvider.loadOrCreate(allowUserInteraction: true, operations: operations),
            .available(existingKey)
        )
        XCTAssertEqual(changes, [true, false])
    }

    func testInteractionStateReadFailureDoesNotAccessKeychainItems() {
        let operations = ClipboardKeyProvider.Operations(
            copyMatching: { _, _ in XCTFail("Interaction policy must be known first"); return errSecSuccess },
            add: { _ in XCTFail("Interaction policy must be known first"); return errSecSuccess },
            getInteractionAllowed: { _ in errSecNotAvailable },
            setInteractionAllowed: { _ in XCTFail("Unknown interaction state must not be changed"); return errSecSuccess }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecNotAvailable))
    }

    func testInteractionStateWriteFailureDoesNotAccessItemsAndRestoresSetting() {
        var changes: [Bool] = []
        let operations = ClipboardKeyProvider.Operations(
            copyMatching: { _, _ in XCTFail("Noninteractive policy must be applied first"); return errSecSuccess },
            add: { _ in XCTFail("Noninteractive policy must be applied first"); return errSecSuccess },
            getInteractionAllowed: { $0 = true; return errSecSuccess },
            setInteractionAllowed: { changes.append($0); return changes.count == 1 ? errSecNotAvailable : errSecSuccess }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecNotAvailable))
        XCTAssertEqual(changes, [false, true])
    }

    func testInteractionStateRestoreFailureFailsClosed() {
        let existingKey = Data(repeating: 7, count: 32)
        var changes = 0
        let operations = ClipboardKeyProvider.Operations(
            copyMatching: { _, result in result = existingKey as CFData; return errSecSuccess },
            add: { _ in XCTFail("Existing key must not be replaced"); return errSecSuccess },
            getInteractionAllowed: { $0 = true; return errSecSuccess },
            setInteractionAllowed: { _ in changes += 1; return changes == 1 ? errSecSuccess : errSecNotAvailable }
        )
        XCTAssertEqual(ClipboardKeyProvider.loadOrCreate(operations: operations), .unavailable(errSecNotAvailable))
        XCTAssertEqual(changes, 2)
    }

    private func operations(
        copyMatching: @escaping (CFDictionary, inout CFTypeRef?) -> OSStatus,
        add: @escaping (CFDictionary) -> OSStatus = { _ in
            XCTFail("Unexpected Keychain item creation")
            return errSecNotAvailable
        }
    ) -> ClipboardKeyProvider.Operations {
        ClipboardKeyProvider.Operations(
            copyMatching: copyMatching,
            add: add,
            getInteractionAllowed: { $0 = true; return errSecSuccess },
            setInteractionAllowed: { _ in errSecSuccess }
        )
    }

    private func authenticationUI(_ query: CFDictionary) -> String? {
        (query as NSDictionary)[kSecUseAuthenticationUI] as? String
    }
}

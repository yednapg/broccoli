import BroccoliCore
import CryptoKit
import Foundation

/// Each key opens its own encrypted store. Earlier stores and legacy history are
/// preserved for recovery or explicit migration; opening history never deletes them.
enum ClipboardHistoryStorage {
    enum Mode: Equatable {
        case persistent, sessionOnly
    }

    static func open(keyData: Data, mode: Mode, supportDirectory: URL) throws -> ClipboardStore {
        switch mode {
        case .sessionOnly:
            return try ClipboardStore(inMemoryWithKeyData: keyData)
        case .persistent:
            let identifier = SHA256.hash(data: keyData).map { String(format: "%02x", $0) }.joined()
            let databaseURL = supportDirectory
                .appendingPathComponent("clipboard-v2-\(identifier).sqlite3")
            return try ClipboardStore(databaseURL: databaseURL, keyData: keyData)
        }
    }
}

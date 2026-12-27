import CryptoKit
import Foundation
import Security

/// An account's X25519 key pair on this device (push relay #13): the server seals each notification for its public
/// key; the notification extension opens it with the secret key, found by `key_id`.
public struct PushKeyPair: Equatable, Sendable {
    /// 1 to 32 characters among `A-Z a-z 0-9 - _` (the server's rule).
    public var keyId: String
    public var secretKey: Data

    public init(keyId: String, secretKey: Data) {
        self.keyId = keyId
        self.secretKey = secretKey
    }

    /// The public key, as `POST /devices/push-token` takes it (`push_key`, standard base64).
    public var publicKeyBase64: String? {
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secretKey) else { return nil }
        return key.publicKey.rawRepresentation.base64EncodedString()
    }

    public static func generate() -> PushKeyPair {
        PushKeyPair(keyId: makeKeyId(), secretKey: Curve25519.KeyAgreement.PrivateKey().rawRepresentation)
    }

    /// 22 characters of base64url (128 random bits).
    public static func makeKeyId() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func isValidKeyId(_ keyId: String) -> Bool {
        (1...32).contains(keyId.count)
            && keyId.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }
}

/// Where the secret keys live, by `key_id`.
public protocol PushKeyStore: Sendable {
    func secretKey(keyId: String) -> Data?
    func save(_ pair: PushKeyPair) throws
    func remove(keyId: String)
}

public final class InMemoryPushKeyStore: PushKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: Data] = [:]

    public init() {}

    public func secretKey(keyId: String) -> Data? { lock.withLock { keys[keyId] } }
    public func save(_ pair: PushKeyPair) throws { lock.withLock { keys[pair.keyId] = pair.secretKey } }
    public func remove(keyId: String) { _ = lock.withLock { keys.removeValue(forKey: keyId) } }
}

/// Generic-password items readable after the first unlock, in the Keychain group the app shares with its
/// extensions (`accessGroup` nil: the app's default group, its own identifier, which the extensions name).
public final class KeychainPushKeyStore: PushKeyStore, @unchecked Sendable {
    private let service = "com.riento.bije.pushkey"
    private let accessGroup: String?

    public init(accessGroup: String? = nil) {
        self.accessGroup = accessGroup
    }

    private func query(_ keyId: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: keyId]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    public func secretKey(keyId: String) -> Data? {
        var query = query(keyId)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    public func save(_ pair: PushKeyPair) throws {
        let base = query(pair.keyId)
        var status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: pair.secretKey] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = pair.secretKey
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func remove(keyId: String) {
        SecItemDelete(query(keyId) as CFDictionary)
    }
}

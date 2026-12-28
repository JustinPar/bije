import Foundation
import Security

/// What reading the token found: an account is forgotten only when its token is really absent, never when the
/// Keychain could not be read (locked device, a passing error): multi-server rule 2.
public enum TokenRead: Equatable, Sendable {
    case present(String)
    /// No item (`errSecItemNotFound`), or none ever saved.
    case absent
    /// Any other answer of the Keychain: the token may well be there.
    case unreadable

    public var token: String? {
        if case .present(let token) = self { return token }
        return nil
    }
}

/// Where the session token lives. The app uses the Keychain; tests use memory.
public protocol TokenStore: Sendable {
    func token() -> String?
    func save(_ token: String) throws
    func clear()
    /// Like `token()`, telling an absent token from an unreadable one.
    func read() -> TokenRead
}

extension TokenStore {
    /// A store that cannot fail to read (memory, a file): no token is an absent one.
    public func read() -> TokenRead {
        token().map(TokenRead.present) ?? .absent
    }
}

public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    public init(_ token: String? = nil) {
        value = token
    }

    private var isUnreadable = false

    /// Tests: the Keychain refusing to answer (multi-server rule 2).
    public var unreadable: Bool {
        get { lock.withLock { isUnreadable } }
        set { lock.withLock { isUnreadable = newValue } }
    }

    public func token() -> String? { lock.withLock { isUnreadable ? nil : value } }
    public func save(_ token: String) throws { lock.withLock { value = token } }
    public func clear() { lock.withLock { value = nil } }

    public func read() -> TokenRead {
        lock.withLock {
            if isUnreadable { return .unreadable }
            return value.map(TokenRead.present) ?? .absent
        }
    }
}

public struct KeychainError: Error, Equatable {
    public let status: OSStatus
}

/// Generic-password Keychain item, readable after first unlock (silent push syncs in background).
///
/// On the Mac the item lives in the data protection keychain (the iPhone's kind), the only one where an access group
/// lets the share extension read the app's token. Builds made before it kept the token in the file-based login
/// keychain: the app moves it over at its first read (#193).
public final class KeychainTokenStore: TokenStore, @unchecked Sendable {
    private let service: String
    private let account: String
    private let accessGroup: String?

    /// `accessGroup`: nil for the app's default group (its own app identifier, where the app keeps the token);
    /// the share extension names that same group (`$(AppIdentifierPrefix)com.riento.bije`) to read it.
    /// `account`: one item per Bije account (`Account.tokenKey`), the main account's being the old `session-token`.
    public init(service: String = "com.riento.bije.session", account: String = "session-token", accessGroup: String? = nil) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
    }

    private func query(legacy: Bool = false) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        #if os(macOS)
        if legacy { return query }
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    public func token() -> String? { read().token }

    public func read() -> TokenRead {
        let current = read(query())
        if case .present = current { return current }
        #if os(macOS)
        // The app only (the extension never owned a legacy item, and reading another's would prompt the user).
        guard accessGroup == nil else { return current }
        let old = read(query(legacy: true))
        guard case .present(let legacy) = old else {
            // Absent only when neither keychain has it; unreadable when either could not answer.
            return current == .unreadable || old == .unreadable ? .unreadable : .absent
        }
        if (try? add(legacy, to: query())) != nil { SecItemDelete(query(legacy: true) as CFDictionary) }
        return old
        #else
        return current
        #endif
    }

    public func save(_ token: String) throws {
        do {
            try add(token, to: query())
        } catch let error as KeychainError {
            #if os(macOS)
            // A Mac build without the team's provisioning profile has no data protection keychain.
            guard error.status == errSecMissingEntitlement else { throw error }
            try add(token, to: query(legacy: true))
            #else
            throw error
            #endif
        }
    }

    public func clear() {
        SecItemDelete(query() as CFDictionary)
        #if os(macOS)
        if accessGroup == nil { SecItemDelete(query(legacy: true) as CFDictionary) }
        #endif
    }

    private func read(_ base: [String: Any]) -> TokenRead {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .absent }
        guard status == errSecSuccess, let data = item as? Data, let token = String(data: data, encoding: .utf8) else {
            return .unreadable
        }
        return .present(token)
    }

    /// Updates the item, else adds it.
    private func add(_ token: String, to base: [String: Any]) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = base
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

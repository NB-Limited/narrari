import Foundation
import Security

public enum KeychainError: ProblemError, Equatable {
    case unexpectedStatus(OSStatus)
    case unreadable

    public var problem: Problem {
        switch self {
        case .unexpectedStatus: Problem("keychain.failed", "The Keychain refused the key. Enter it again.", canRetry: true)
        case .unreadable: Problem("keychain.unreadable", "The key in the Keychain can't be read. Enter it again.")
        }
    }

    public var status: Int? {
        if case .unexpectedStatus(let status) = self { return Int(status) }
        return nil
    }
}

// What Narrari needs from the Keychain, so a test can stand in for it.
public protocol KeyStoring: Sendable {
    func read(_ account: String) throws -> String?
    // Read without the secret: nil when there is no item, "" when it has no comment.
    func comment(_ account: String) throws -> String?
    func write(_ value: String, for account: String, comment: String?) throws
    func delete(_ account: String) throws
}

extension KeyStoring {
    func write(json value: some Encodable, for account: String, comment: String? = nil) throws {
        guard let text = String(bytes: try JSONEncoder().encode(value), encoding: .utf8) else { throw KeychainError.unreadable }
        try write(text, for: account, comment: comment)
    }
}

// The Security calls Keychain makes, so a test can stand in for the system's Keychain.
public struct KeychainCalls: Sendable {
    let add: @Sendable (CFDictionary) -> OSStatus
    let update: @Sendable (CFDictionary, CFDictionary) -> OSStatus
    let delete: @Sendable (CFDictionary) -> OSStatus
    let copy: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>) -> OSStatus

    public static let system = KeychainCalls(
        add: { SecItemAdd($0, nil) }, update: { SecItemUpdate($0, $1) }, delete: { SecItemDelete($0) }, copy: { SecItemCopyMatching($0, $1) }
    )

    public init(
        add: @escaping @Sendable (CFDictionary) -> OSStatus,
        update: @escaping @Sendable (CFDictionary, CFDictionary) -> OSStatus,
        delete: @escaping @Sendable (CFDictionary) -> OSStatus,
        copy: @escaping @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>) -> OSStatus
    ) {
        self.add = add
        self.update = update
        self.delete = delete
        self.copy = copy
    }
}

public struct Keychain: KeyStoring {
    public static let narrari = Keychain(service: "com.nb-limited.narrari", calls: .system)

    private let service: String
    private let calls: KeychainCalls

    public init(service: String, calls: KeychainCalls) {
        self.service = service
        self.calls = calls
    }

    public func read(_ account: String) throws -> String? {
        guard let result = try copy(account, returning: kSecReturnData) else { return nil }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.unreadable
        }
        return value
    }

    public func comment(_ account: String) throws -> String? {
        guard let result = try copy(account, returning: kSecReturnAttributes) else { return nil }
        guard let attributes = result as? [String: Any] else { throw KeychainError.unreadable }
        return attributes[kSecAttrComment as String] as? String ?? ""
    }

    // Replaced, never updated: an item another app put here may let any app read it, and a new one lets only Narrari. The old
    // one is moved aside until the new one is in, and put back when it cannot be added, so a failed write loses nothing.
    public func write(_ value: String, for account: String, comment: String?) throws {
        let aside = account + ".replaced"
        try remove(aside)
        let moved = calls.update(baseQuery(account) as CFDictionary, [kSecAttrAccount as String: aside] as CFDictionary)
        guard moved == errSecSuccess || moved == errSecItemNotFound else { throw KeychainError.unexpectedStatus(moved) }
        var item = baseQuery(account)
        item[kSecValueData as String] = Data(value.utf8)
        if let comment { item[kSecAttrComment as String] = comment }
        let added = calls.add(item as CFDictionary)
        guard added == errSecSuccess else {
            if moved == errSecSuccess, calls.update(baseQuery(aside) as CFDictionary, [kSecAttrAccount as String: account] as CFDictionary) != errSecSuccess {
                Log.failure("keychain-put-back")
            }
            throw KeychainError.unexpectedStatus(added)
        }
        do {
            try remove(aside)
        } catch {
            Log.failure("keychain-aside-remove", error: error)
        }
        SettingsChanges.post(account)
    }

    public func delete(_ account: String) throws {
        try remove(account)
        SettingsChanges.post(account)
    }

    private func copy(_ account: String, returning: CFString) throws -> CFTypeRef? {
        var query = baseQuery(account)
        query[returning as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = calls.copy(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
        return result
    }

    private func remove(_ account: String) throws {
        let status = calls.delete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

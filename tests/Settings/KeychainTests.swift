import Foundation
import NarrariKit
import Security
import Synchronization
import Testing

// Stands in for the system's Keychain: items by account, each with the app that added it, and an add that can be made to fail.
private final class SystemKeychain: Sendable {
    struct Item {
        var value: Data
        var comment: String?
        var addedBy: String
    }

    let items = Mutex<[String: Item]>([:])
    let failsAdding = Mutex(false)

    func plant(_ value: String, for account: String) {
        items.withLock { $0[account] = Item(value: Data(value.utf8), addedBy: "another app") }
    }

    var calls: KeychainCalls {
        KeychainCalls(
            add: { [self] query in
                let fields = query as NSDictionary
                let account = Self.account(fields)
                if failsAdding.withLock({ $0 }) { return errSecIO }
                return items.withLock { items in
                    guard items[account] == nil else { return errSecDuplicateItem }
                    items[account] = Item(
                        value: fields[kSecValueData as String] as? Data ?? Data(), comment: fields[kSecAttrComment as String] as? String, addedBy: "Narrari"
                    )
                    return errSecSuccess
                }
            },
            update: { [self] query, changes in
                let account = Self.account(query as NSDictionary)
                let renamed = Self.account(changes as NSDictionary)
                return items.withLock { items in
                    guard let item = items.removeValue(forKey: account) else { return errSecItemNotFound }
                    items[renamed] = item
                    return errSecSuccess
                }
            },
            delete: { [self] query in
                items.withLock { $0.removeValue(forKey: Self.account(query as NSDictionary)) } == nil ? errSecItemNotFound : errSecSuccess
            },
            copy: { [self] query, result in
                let fields = query as NSDictionary
                guard let item = items.withLock({ $0[Self.account(fields)] }) else { return errSecItemNotFound }
                result.pointee = fields[kSecReturnData as String] != nil
                    ? item.value as CFData
                    : [kSecAttrComment as String: item.comment ?? ""] as CFDictionary
                return errSecSuccess
            }
        )
    }

    private static func account(_ fields: NSDictionary) -> String {
        fields[kSecAttrAccount as String] as? String ?? ""
    }
}

struct KeychainTests {
    // A key another app put there is replaced by one Narrari adds, and a write the Keychain refuses leaves the key before it.
    @Test func a_write_adds_a_new_item_and_one_that_fails_keeps_the_old() throws {
        let system = SystemKeychain()
        let keychain = Keychain(service: "test", calls: system.calls)
        system.plant("sk-planted", for: "chat")

        try keychain.write("sk-mine", for: "chat", comment: "https://chat.example.com")
        #expect(system.items.withLock { $0["chat"]?.addedBy } == "Narrari")

        system.failsAdding.withLock { $0 = true }
        #expect(throws: KeychainError.unexpectedStatus(errSecIO)) { try keychain.write("sk-other", for: "chat", comment: nil) }

        #expect(try keychain.read("chat") == "sk-mine")
        #expect(try keychain.comment("chat") == "https://chat.example.com")
        #expect(system.items.withLock { Array($0.keys) } == ["chat"])
    }
}

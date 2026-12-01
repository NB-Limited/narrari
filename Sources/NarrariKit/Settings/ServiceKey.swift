import Foundation

// A service key and the scheme, host and port it was saved for, as one Keychain item, so the key is only ever sent there.
public struct ServiceKey: Codable, Sendable, Equatable {
    let origin: String
    let key: String

    // A key saved before its address was kept with it has none, so it matches no address.
    static func read(_ account: String, from keychain: any KeyStoring) throws -> ServiceKey? {
        guard let text = try keychain.read(account) else { return nil }
        return (try? JSONDecoder().decode(ServiceKey.self, from: Data(text.utf8))) ?? ServiceKey(origin: "", key: text)
    }

    // The origin as the item's comment, read without the key: nil when none is saved, "" for a key from before addresses
    // were kept with keys. For showing only; a request checks the origin saved with the key itself.
    static func origin(_ account: String, in keychain: any KeyStoring) throws -> String? {
        try keychain.comment(account)
    }

    func save(as account: String, in keychain: any KeyStoring) throws {
        try keychain.write(json: self, for: account, comment: origin)
    }

    // A key from before addresses were kept with keys was only ever sent to the address in use then, so it is given that one.
    static func adopt(_ account: String, for address: ServiceAddress, in keychain: any KeyStoring) throws {
        guard try origin(account, in: keychain)?.isEmpty == true, let stored = try read(account, from: keychain), stored.origin.isEmpty else { return }
        try ServiceKey(for: address, key: stored.key).save(as: account, in: keychain)
    }
}

extension ServiceKey {
    public init(for address: ServiceAddress, key: String) {
        self.init(origin: address.origin, key: key)
    }
}

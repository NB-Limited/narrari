import Foundation
import Observation

// A service key as a settings field shows it: set for the address in the form or not, replaced or removed, never shown.
@MainActor
@Observable
public final class StoredKey {
    public private(set) var isSet = false
    public private(set) var isReplacing = false
    public private(set) var error: String?
    public var draft = ""

    @ObservationIgnored private let account: String
    @ObservationIgnored private let keychain: any KeyStoring

    // Read on refresh, which the page calls when it appears, so making one never touches the Keychain.
    public init(account: String, keychain: any KeyStoring) {
        self.account = account
        self.keychain = keychain
    }

    public func refresh(for address: String) {
        do {
            let origin = try ServiceKey.origin(account, in: keychain)
            isSet = origin != nil && origin == ServiceAddress.origin(of: address)
            error = origin == nil || isSet ? nil : "The saved key belongs to another address. Add the key for this one."
        } catch {
            Log.failure("key-check", error: error)
            self.error = "The Keychain could not be read, so it is unknown whether a key is set. Try again."
        }
    }

    public func beginReplacing() {
        draft = ""
        error = nil
        isReplacing = true
    }

    public func cancel() {
        draft = ""
        error = nil
        isReplacing = false
    }

    // Saved for the address in the form, and only once that address can be used.
    public func save(for address: String) {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            error = "Paste the key, or press Cancel to keep the one you have."
            return
        }
        guard let service = try? ServiceAddress(address) else {
            error = "Enter a correct address first, so the key is saved for it."
            return
        }
        do {
            try ServiceKey(for: service, key: key).save(as: account, in: keychain)
            Log.event("key-saved")
            cancel()
            refresh(for: address)
        } catch {
            Log.failure("key-save", error: error)
            self.error = "The key could not be saved in the Keychain. Try again."
        }
    }

    public func remove() {
        do {
            try keychain.delete(account)
            Log.event("key-removed")
            error = nil
            isSet = false
        } catch {
            Log.failure("key-remove", error: error)
            self.error = "The key could not be removed from the Keychain. Try again."
        }
    }
}

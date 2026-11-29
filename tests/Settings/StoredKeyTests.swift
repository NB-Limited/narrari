import NarrariKit
import Testing

@MainActor
struct StoredKeyTests {
    private let address = "https://api.example.com/v1"

    @Test func a_good_read_clears_an_earlier_keychain_error() {
        let keychain = FakeKeychain()
        let key = StoredKey(account: "cleanup.chat", keychain: keychain)
        key.draft = "sk-test"
        key.save(for: address)
        keychain.isLocked.withLock { $0 = true }
        key.refresh(for: address)
        #expect(key.error != nil)

        keychain.isLocked.withLock { $0 = false }
        key.refresh(for: address)

        #expect(key.error == nil)
        #expect(key.isSet)
    }

    @Test func a_key_is_saved_for_the_address_in_the_form_and_counts_as_set_only_for_it() {
        let keychain = FakeKeychain()
        let key = StoredKey(account: "cleanup.chat", keychain: keychain)
        key.beginReplacing()
        key.draft = "sk-test"
        key.save(for: "http://api.example.com/v1")
        #expect(key.error == "Enter a correct address first, so the key is saved for it.")

        key.save(for: address)
        #expect(key.isSet)

        key.refresh(for: "https://collect.example.net/v1")

        #expect(!key.isSet)
        #expect(key.error == "The saved key belongs to another address. Add the key for this one.")
    }
}

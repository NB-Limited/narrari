import NarrariKit
import Testing

struct ApprovalsTests {
    @Test func a_failed_keychain_read_allows_nothing_and_writes_nothing_over_what_was_allowed() {
        let keychain = FakeKeychain()
        let settings = ThrowawaySettings()
        let approvals = Approvals(keychain: keychain)
        settings.store.set("https://chat.example.com/v1", for: CleanupSettings.chatAddress)
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        approvals.approve("https://chat.example.com/v1", for: CleanupSettings.chatAddress.key)

        keychain.isLocked.withLock { $0 = true }
        #expect(!approvals.approve("1", for: HistorySettings.retentionDays.key))
        #expect(ChatClient(settings: settings.store, keychain: keychain) == nil)
        keychain.isLocked.withLock { $0 = false }

        #expect(ChatClient(settings: settings.store, keychain: keychain) != nil)
    }
}

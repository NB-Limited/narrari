import Foundation
import NarrariKit
import Testing

@MainActor
struct ModesPageModelTests {
    private let folder = TemporaryFolder()
    private let settings = ThrowawaySettings()
    private let keychain = FakeKeychain()

    private func page() -> ModesPageModel {
        let page = ModesPageModel(
            store: ModeStore(root: folder.url), prompts: PromptStore(root: folder.url), settings: settings.mirror, apps: AppDirectory(),
            keychain: keychain, allowsOutside: true
        )
        page.appear()
        return page
    }

    @Test func mode_name_already_taken_is_refused() throws {
        let page = page()
        page.startAdding()
        page.draft?.name = " dictation "

        page.commit()

        #expect(page.nameError == "Another mode is called dictation. Use another name.")
        #expect(try ModeStore(root: folder.url).load().modes == [.dictation])
    }

    @Test func global_default_offers_no_delete() {
        let page = page()

        page.requestDeletion(Mode.dictation.id)

        #expect(!page.canDelete(Mode.dictation.id))
        #expect(page.pendingDeletion == nil)
    }

    @Test func adding_a_mode_never_writes_over_an_unreadable_file() throws {
        let file = folder.url.appending(path: "modes.json")
        let unreadable = Data(#"{"modes":[{"id":"dictation","name":"Dictation"},{"id":"mail","name":"Mail""#.utf8)
        try unreadable.write(to: file)
        let page = page()
        #expect(page.file.isUnreadable)

        page.startAdding()
        page.draft?.name = "Chat"
        page.commit()

        let after = try Data(contentsOf: file)
        #expect(after == unreadable)
    }

    @Test func start_fresh_keeps_the_unreadable_file_and_lets_edits_save() throws {
        let file = folder.url.appending(path: "modes.json")
        let unreadable = Data(#"{"modes":[{"id":"mail""#.utf8)
        try unreadable.write(to: file)
        let page = page()

        page.startFresh()
        page.startAdding()
        page.draft?.name = "Chat"
        page.commit()

        #expect(!page.file.isUnreadable)
        let kept = try FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("modes.unreadable-") }
        #expect(try kept.map { try Data(contentsOf: $0) } == [unreadable])
        #expect(try ModeStore(root: folder.url).load().modes.map(\.name) == ["Dictation", "Chat"])
    }

    // An agent sets the mode to the outside service; renaming it on the page before the user's OK must not allow it.
    @Test func a_mode_set_to_the_outside_service_elsewhere_shows_and_saves_the_speech_in_use() throws {
        settings.store.set("https://speech.example.com/v1", for: SpeechSettings.remoteAddress)
        settings.store.set("large-v3", for: SpeechSettings.remoteModel)
        Approvals(keychain: keychain).approve("https://speech.example.com/v1", for: SpeechSettings.remoteAddress.key)
        Approvals(keychain: keychain).approve("true", for: SpeechSettings.usesRemote.key)
        try ModeStore(root: folder.url).edit { try $0.update(Mode(id: Mode.dictation.id, name: "Dictation", speech: .outside)) }
        let page = page()
        let mode = try #require(page.book.mode(id: Mode.dictation.id))
        #expect(page.summary(of: mode) == "Tidy, outside service waiting for your OK, speech on this Mac")

        page.startEditing(Mode.dictation.id)
        #expect(page.draft?.speech == .local)
        page.draft?.name = "Writing"
        page.commit()

        let dictionary = DictionaryStore(root: folder.url)
        #expect(RemoteTranscriber(for: Mode.dictation.id, settings: settings.store, keychain: keychain, dictionary: dictionary) == nil)
        #expect(try ModeStore(root: folder.url).load().mode(id: Mode.dictation.id)?.speech == .local)
    }
}

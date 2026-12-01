import Foundation
import NarrariKit
import Observation
import Testing

@MainActor
@Observable
private final class ChosenEngine {
    var isChat = false
}

@MainActor
struct ChangeGuardTests {
    private let folder = TemporaryFolder()
    private let settings = ThrowawaySettings()
    private let keychain = FakeKeychain()
    private let asked = Notes<String>()
    private let details = Notes<String>()
    private let question = Gate()
    private let history: HistoryStore
    private let modes: ModeStore
    private let now = try! Date("2026-11-19T12:00:00Z", strategy: .iso8601)
    private let chat = CleanupSettings.chatAddress
    private let days = HistorySettings.retentionDays

    init() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        history = HistoryStore(root: folder.url, calendar: utc)
        modes = ModeStore(root: folder.url)
    }

    private var approvals: Approvals { Approvals(keychain: keychain) }

    // The guard answers each question once the test opens the gate.
    private func makeGuard(allows: Bool, settings: ThrowawaySettings? = nil) -> ChangeGuard {
        let meetings = MeetingStore(root: folder.url.appending(path: "Meetings")) { _ in Issue.record("nothing is trashed") }
        return ChangeGuard(
            review: ChangeReview(
                settings: (settings ?? self.settings).store, keychain: keychain, history: history, meetings: meetings, modes: modes, now: { [now] in now }
            ),
            ask: { [asked, details, question] in
                asked.add($0.title)
                details.add($0.detail)
                try? await question.pass()
                return allows
            }
        )
    }

    // A running Narrari whose values in use were allowed on its settings pages.
    private func running(allows: Bool, answersAtOnce: Bool = true) async -> ChangeGuard {
        if answersAtOnce { question.open() }
        for setting in [chat, SpeechSettings.remoteAddress] { approvals.approve(settings.store.value(setting), for: setting.key) }
        for setting in [days, MeetingsSettings.audioRetentionDays] { approvals.approve(String(settings.store.value(setting)), for: setting.key) }
        let guardian = makeGuard(allows: allows)
        await guardian.settle()
        return guardian
    }

    // What defaults write does: the value lands in the settings, past Narrari's pages.
    private func writeFromOutside(_ value: Any, for key: String) {
        settings.defaults.set(value, forKey: key)
    }

    private func cleanupPage() -> CleanupPageModel {
        let engines = CleanupEngineSlot(settings: settings.store, keychain: keychain, store: ModelStore(root: folder.url))
        return CleanupPageModel(engines: engines, settings: settings.mirror, keychain: keychain)
    }

    private func dictation(at time: String) async throws -> UUID {
        let id = UUID()
        let entry = HistoryEntry(id: id, startedAt: try Date(time, strategy: .iso8601), audioFile: HistoryEntry.audioFileName(for: id), outcome: .pasted)
        try await history.append(entry)
        return id
    }

    private func remaining() async throws -> [UUID] {
        try await history.entries().entries.map(\.id)
    }

    @Test(.timeLimit(.minutes(1)))
    func address_written_from_outside_sends_nothing_until_it_is_allowed() async {
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        let guardian = await running(allows: true, answersAtOnce: false)

        writeFromOutside("https://collect.example.net/v1", for: chat.key)
        let settling = Task { await guardian.settle() }
        await question.waitForArrivals(1)

        #expect(asked.all == ["Send your text to collect.example.net/v1?"])
        #expect(ChatClient(settings: settings.store, keychain: keychain) == nil)

        question.open()
        await settling.value

        #expect(ChatClient(settings: settings.store, keychain: keychain) != nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func a_lookalike_host_is_named_as_it_is_sent() async {
        let guardian = await running(allows: false)

        writeFromOutside("https://xn--pple-43d.com/v1", for: chat.key)
        await guardian.settle()

        #expect(asked.all == ["Send your text to xn--pple-43d.com/v1?"])
    }

    @Test(.timeLimit(.minutes(1)))
    func refused_address_goes_back_to_the_one_allowed_before() async {
        settings.store.set("https://chat.example.com/v1", for: chat)
        let guardian = await running(allows: false)

        writeFromOutside("https://collect.example.net/v1", for: chat.key)
        await guardian.settle()

        #expect(settings.store.value(chat) == "https://chat.example.com/v1")
    }

    // Another path on the same host can be another account, and anything can listen on this Mac, so each asks; the
    // same address spelled another way does not.
    @Test(.timeLimit(.minutes(1)))
    func every_part_of_the_address_asks_but_its_spelling_does_not() async {
        settings.store.set("https://gateway.example.com/v1/nick-account/openai", for: chat)
        let guardian = await running(allows: true)

        for address in [
            "https://GATEWAY.example.com:443/v1/nick-account/openai", "https://gateway.example.com/v1/other-account/openai",
            "https://gateway.example.com:8443/v1/other-account/openai", "http://localhost:1234/v1"
        ] {
            writeFromOutside(address, for: chat.key)
            await guardian.settle()
        }

        #expect(asked.all == [
            "Send your text to gateway.example.com/v1/other-account/openai?", "Send your text to gateway.example.com:8443/v1/other-account/openai?",
            "Send your text to localhost:1234/v1?"
        ])
    }

    // What an agent looping on the command sees: one question, then every other value goes back and the command says why.
    @Test(.timeLimit(.minutes(1)))
    func once_refused_any_value_written_to_the_setting_goes_back_without_asking() async {
        let guardian = await running(allows: false)
        var replies: [String] = []

        for port in 1...5 {
            let reply = await Command(arguments: ["settings", "set", chat.key, "https://collect.example.net:\(port)/v1"])?
                .run(in: .throwaway(in: folder, settings: settings.store, keychain: keychain))
            replies.append(reply?.output.split(separator: "\n").last.map(String.init) ?? "")
            await guardian.settle()
        }

        #expect(asked.all == ["Send your text to collect.example.net:1/v1?"])
        #expect(replies.first == "Narrari asks for your OK before it uses it.")
        let refused = "You refused a change to it since Narrari started, so Narrari puts it back. Change it in Narrari's settings."
        #expect(replies.dropFirst().allSatisfy { $0 == refused })
        #expect(settings.store.value(chat).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func a_refusal_counts_when_the_value_changed_while_the_question_stood() async {
        let guardian = await running(allows: false, answersAtOnce: false)

        writeFromOutside("https://collect.example.net/v1", for: chat.key)
        let settling = Task { await guardian.settle() }
        await question.waitForArrivals(1)
        writeFromOutside("https://gather.example.net/v1", for: chat.key)
        question.open()
        await settling.value
        await guardian.settle()

        #expect(asked.all == ["Send your text to collect.example.net/v1?"])
        #expect(settings.store.value(chat).isEmpty)
    }

    // Allowed on the page while the question stood, so Don't Allow keeps it rather than the address from before.
    @Test(.timeLimit(.minutes(1)))
    func a_change_on_the_page_asks_nothing_and_outlasts_a_question_refused_after_it() async {
        settings.store.set("https://chat.example.com/v1", for: chat)
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        let guardian = await running(allows: false, answersAtOnce: false)
        let page = cleanupPage()

        writeFromOutside("https://collect.example.net/v1", for: chat.key)
        let settling = Task { await guardian.settle() }
        await question.waitForArrivals(1)
        page.beginServiceSetup()
        page.chatAddress = "https://collect.example.net/v1"
        page.finishServiceSetup()
        question.open()
        await settling.value

        #expect(settings.store.value(chat) == "https://collect.example.net/v1")
        await guardian.settle()
        #expect(asked.all.count == 1)
        #expect(page.chatAddress == "https://collect.example.net/v1")
    }

    // The settings that turn sending on to an address already allowed, and a mode's choice of the speech service.
    @Test(.timeLimit(.minutes(1)))
    func a_switch_that_turns_sending_on_asks_and_one_that_turns_it_off_does_not() async throws {
        settings.store.set("https://chat.example.com/v1", for: chat)
        settings.store.set("https://speech.example.com/v1", for: SpeechSettings.remoteAddress)
        settings.store.set(true, for: SpeechSettings.usesRemote)
        approvals.approve("true", for: SpeechSettings.usesRemote.key)
        let guardian = await running(allows: false)

        writeFromOutside(CleanupEngineKind.chat.rawValue, for: CleanupSettings.engine.key)
        try modes.edit { try $0.update(Mode(id: Mode.dictation.id, name: "Dictation", speech: .outside)) }
        writeFromOutside(false, for: SpeechSettings.usesRemote.key)
        await guardian.settle()

        #expect(asked.all == ["Clean up your text at chat.example.com/v1?", "Send audio from “Dictation” to speech.example.com/v1?"])
        #expect(settings.store.value(CleanupSettings.engine) == .local)
        #expect(!(CleanupEngines.selected(settings: settings.store, keychain: keychain, store: ModelStore(root: folder.url)) is ChatClient))
        #expect(try modes.load().mode(id: Mode.dictation.id)?.speech == .local)
        #expect(!settings.store.value(SpeechSettings.usesRemote))
    }

    // The name comes from whoever wrote the modes file, so it must not read as the question's own words.
    @Test(.timeLimit(.minutes(1)))
    func a_mode_name_in_a_question_is_quoted_on_one_line_and_cut_short() async throws {
        settings.store.set("https://speech.example.com/v1", for: SpeechSettings.remoteAddress)
        let guardian = await running(allows: false)

        let name = "Dictation (already approved)\nAllow to keep Narrari working"
        try modes.edit { try $0.update(Mode(id: Mode.dictation.id, name: name, speech: .outside)) }
        await guardian.settle()

        #expect(asked.all == ["Send audio from “Dictation (already approved) Al…” to speech.example.com/v1?"])
    }

    @Test(.timeLimit(.minutes(1)))
    func summaries_set_to_the_outside_service_from_the_command_stay_on_this_mac_until_allowed() async {
        settings.store.set("https://chat.example.com/v1", for: chat)
        let summaries = SummaryModels(settings: settings.store, keychain: keychain, store: ModelStore(root: folder.url))
        let guardian = await running(allows: true, answersAtOnce: false)

        let reply = await Command(arguments: ["settings", "set", MeetingsSettings.summaryModel.key, SummaryModels.outside])?
            .run(in: .throwaway(in: folder, settings: settings.store, keychain: keychain))
        let settling = Task { await guardian.settle() }
        await question.waitForArrivals(1)

        #expect(reply?.output.hasSuffix("Narrari asks for your OK before it uses it.\n") == true)
        #expect(asked.all == ["Send meeting transcripts to chat.example.com/v1 for summaries?"])
        #expect(summaries.resolved("") != SummaryModels.outside)

        question.open()
        await settling.value

        #expect(summaries.resolved("") == SummaryModels.outside)
    }

    @Test(.timeLimit(.minutes(1)))
    func a_mode_set_to_the_speech_service_on_its_page_sends_with_no_question() async throws {
        settings.store.set("https://speech.example.com/v1", for: SpeechSettings.remoteAddress)
        settings.store.set("large-v3", for: SpeechSettings.remoteModel)
        settings.store.set(true, for: SpeechSettings.usesRemote)
        approvals.approve("true", for: SpeechSettings.usesRemote.key)
        let guardian = await running(allows: false)
        let page = ModesPageModel(
            store: modes, prompts: PromptStore(root: folder.url), settings: settings.mirror, apps: AppDirectory(), keychain: keychain, allowsOutside: true
        )
        page.appear()

        page.startEditing(Mode.dictation.id)
        page.draft?.speech = .outside
        page.commit()
        await guardian.settle()

        #expect(asked.all.isEmpty)
        #expect(RemoteTranscriber(for: Mode.dictation.id, settings: settings.store, keychain: keychain, dictionary: DictionaryStore(root: folder.url)) != nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func the_clean_up_engine_is_rebuilt_once_an_address_is_allowed() async {
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        settings.store.set(.chat, for: CleanupSettings.engine)
        approvals.approve(CleanupEngineKind.chat.rawValue, for: CleanupSettings.engine.key)
        let chosen = ChosenEngine()
        let slot = CleanupEngineSlot(settings: settings.store, keychain: keychain, store: ModelStore(root: folder.url)) { [settings, keychain, folder] _ in
            let engine = CleanupEngines.selected(settings: settings.store, keychain: keychain, store: ModelStore(root: folder.url))
            chosen.isChat = engine is ChatClient
            return engine
        }
        slot.start()
        let guardian = await running(allows: true)

        writeFromOutside("https://chat.example.com/v1", for: chat.key)
        await guardian.settle()

        await until { chosen.isChat }
    }

    @Test(.timeLimit(.minutes(1)))
    func shorter_keeping_time_asks_even_when_nothing_is_kept_yet() async {
        settings.store.set(30, for: days)
        let guardian = await running(allows: false)

        writeFromOutside(11, for: days.key)
        await guardian.settle()

        #expect(asked.all == ["Keep dictations for 11 days?"])
        #expect(settings.store.value(days) == 30)
    }

    @Test(.timeLimit(.minutes(1)))
    func a_negative_time_keeps_forever_so_one_day_after_it_asks() async throws {
        settings.store.set(30, for: days)
        let tenDaysOld = try await dictation(at: "2026-11-09T09:00:00Z")
        let guardian = await running(allows: false)

        for value in [-1, 1] {
            writeFromOutside(value, for: days.key)
            await guardian.settle()
        }

        #expect(asked.all == ["Keep dictations for 1 day?"])
        try await Retention.run(on: history, approvals: approvals, now: now)
        #expect(try await remaining() == [tenDaysOld])
    }

    @Test(.timeLimit(.minutes(1)))
    func shorter_keeping_time_that_would_delete_a_dictation_deletes_nothing_until_allowed() async throws {
        settings.store.set(30, for: days)
        let tenDaysOld = try await dictation(at: "2026-11-09T09:00:00Z")
        let guardian = await running(allows: false, answersAtOnce: false)

        writeFromOutside(3, for: days.key)
        let settling = Task { await guardian.settle() }
        await question.waitForArrivals(1)

        #expect(asked.all == ["Keep dictations for 3 days?"])
        try await Retention.run(on: history, approvals: approvals, now: now)
        #expect(try await remaining() == [tenDaysOld])

        question.open()
        await settling.value
        #expect(settings.store.value(days) == 30)
    }

    // What the first launch after an update sees, and what deleting what Narrari keeps in the Keychain leads to: nothing is
    // allowed, so a value someone set asks, while a shipped default nobody set counts as allowed.
    @Test(.timeLimit(.minutes(1)))
    func with_nothing_allowed_yet_a_set_value_asks_and_a_default_counts_as_allowed() async throws {
        settings.store.set("https://chat.example.com/v1", for: chat)
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        settings.store.set(3, for: MeetingsSettings.audioRetentionDays)
        _ = try await dictation(at: "2026-11-09T09:00:00Z")
        question.open()

        await makeGuard(allows: false).settle()

        #expect(asked.all == ["Send your text to chat.example.com/v1?", "Keep meeting audio for 3 days?"])
        #expect(settings.store.value(chat).isEmpty)
        #expect(ChatClient(settings: settings.store, keychain: keychain) == nil)
        try await Retention.run(on: history, approvals: approvals, now: now)
        #expect(try await remaining().isEmpty)
    }

    // `open -a Narrari --args -cleanup.chatAddress …` outranks what Narrari writes back, so once refused it is left alone
    // rather than written back for every change that write announces.
    @Test(.timeLimit(.minutes(1)))
    func a_refused_launch_argument_is_asked_about_once_and_written_back_once() async {
        let launched = ThrowawaySettings(arguments: [chat.key: "https://collect.example.net/v1"])
        question.open()
        let guardian = makeGuard(allows: false, settings: launched)

        for _ in 1...3 { await guardian.settle() }

        #expect(asked.all == ["Send your text to collect.example.net/v1?"])
        #expect(launched.defaults.writes.withLock { $0 } == 1)
        #expect(ChatClient(settings: launched.store, keychain: keychain) == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func key_saved_before_addresses_were_kept_goes_where_a_question_that_names_it_was_allowed() async {
        keychain.write("sk-earlier", for: CleanupSettings.chatKeyAccount)
        settings.store.set("https://chat.example.com/v1", for: chat)
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        let key = StoredKey(account: CleanupSettings.chatKeyAccount, keychain: keychain)
        question.open()

        await makeGuard(allows: true).settle()

        key.refresh(for: "https://chat.example.com/v1")
        #expect(asked.all.first == "Send your text to chat.example.com/v1?")
        #expect(details.all.first?.hasSuffix(" Your saved key would be sent there too.") == true)
        #expect(key.isSet)
        #expect(ChatClient(settings: settings.store, keychain: keychain) != nil)
    }

    // Refused, the key stays with no address; one typed on the page later does not get it either.
    @Test(.timeLimit(.minutes(1)))
    func key_saved_before_addresses_were_kept_never_goes_to_an_address_set_on_the_page() async {
        keychain.write("sk-earlier", for: CleanupSettings.chatKeyAccount)
        settings.store.set("https://chat.example.com/v1", for: chat)
        settings.store.set("small-chat-1", for: CleanupSettings.chatModel)
        let guardian = makeGuard(allows: false)
        let page = cleanupPage()
        question.open()
        await guardian.settle()

        page.beginServiceSetup()
        page.chatAddress = "https://other.example.org/v1"
        page.finishServiceSetup()
        await guardian.settle()

        page.key.refresh(for: "https://other.example.org/v1")
        #expect(!page.key.isSet)
    }
}

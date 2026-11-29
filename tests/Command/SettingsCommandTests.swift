import NarrariKit
import Testing

@MainActor
struct SettingsCommandTests {
    private let settings = ThrowawaySettings()
    private let folder = TemporaryFolder()

    private func run(_ arguments: String...) async -> Command.Reply? {
        await Command(arguments: ["settings"] + arguments)?.run(in: .throwaway(in: folder, settings: settings.store))
    }

    private func listed(_ key: String) async -> String? {
        await run()?.output.split(separator: "\n").first { $0.dropFirst(2).hasPrefix(key + " ") }.map(String.init)
    }

    @Test func wrong_value_is_refused_with_the_allowed_ones() async {
        let reply = await run("set", "pill.look", "frosted")

        #expect(reply?.status == 1)
        #expect(reply?.errors == "frosted is not a value for pill.look. Use one of smoked, clear, solid, gloss, colour, halo, compact, inline.\n")
        #expect(settings.store.hasValue(for: PillSettings.look) == false)
        #expect(await run("set", "dictation.holdThreshold", "nan")?.status == 1)
        let negative = await run("set", "history.retentionDays", "-1")
        #expect(negative?.errors == "-1 is not a value for history.retentionDays. Use 0 to keep forever, or a number of days.\n")
    }

    @Test func wrong_key_is_refused_with_the_keys_there_are() async {
        let reply = await run("get", "pill.sparkle")

        #expect(reply?.status == 1)
        #expect(reply?.errors.hasPrefix("pill.sparkle is not a setting. The settings are:\n") == true)
        #expect(reply?.errors.contains("  pill.look\n") == true)
    }

    @Test func changed_setting_is_marked_until_it_is_reset() async {
        #expect(await listed("pill.look")?.hasPrefix("  ") == true)

        #expect(await run("set", "pill.look", "clear")?.status == 0)
        #expect(await run("set", "dictation.holdThreshold", "0.8")?.status == 0)
        #expect(settings.store.value(PillSettings.look) == .clear)
        #expect(settings.store.value(DictationSettings.holdThreshold) == 0.8)
        #expect(await listed("pill.look")?.hasPrefix("* ") == true)
        #expect(await run("get", "pill.look")?.output == "clear\n")

        #expect(await run("reset", "pill.look")?.status == 0)
        #expect(settings.store.value(PillSettings.look) == .smoked)
        #expect(await listed("pill.look")?.hasPrefix("  ") == true)
    }

    @Test func change_that_needs_an_ok_is_written_and_says_narrari_asks() async {
        let reply = await run("set", "cleanup.chatAddress", "https://collect.example.net/v1")

        #expect(reply?.status == 0)
        #expect(reply?.output == "cleanup.chatAddress is now https://collect.example.net/v1.\nNarrari asks for your OK before it uses it.\n")
    }

    // Get and list show what is stored, marked while Narrari still uses the value allowed before.
    @Test func a_value_waiting_for_the_ok_is_marked_with_the_one_in_use() async {
        _ = await run("set", "cleanup.chatAddress", "https://collect.example.net/v1")

        let got = await run("get", "cleanup.chatAddress")

        #expect(got?.status == 0)
        #expect(got?.output == "https://collect.example.net/v1\n")
        #expect(got?.errors == "Waiting for your OK in Narrari; \"\" is used until then.\n")
        #expect(await listed("cleanup.chatAddress")?.hasPrefix("? ") == true)
        #expect(await listed("pill.look")?.hasPrefix("  ") == true)
    }
}

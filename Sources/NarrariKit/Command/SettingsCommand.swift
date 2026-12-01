import Foundation

// Service keys sit in the Keychain, not in settings, so no key is ever listed, read or written here.
enum SettingsCommand {
    static func list(_ settings: SettingsStore, keychain: any KeyStoring) -> String {
        let rows = SettingsList.all.map { setting in
            let value = setting.text(in: settings)
            let mark = inUse(setting, in: settings, keychain: keychain) != nil ? "?" : value == setting.defaultText ? " " : "*"
            return (mark: mark, key: setting.key, value: shown(value), fallback: shown(setting.defaultText))
        }
        let keyWidth = rows.map(\.key.count).max() ?? 0
        let valueWidth = max(rows.map(\.value.count).max() ?? 0, 5)
        let head = "  \("KEY".padded(to: keyWidth))  \("VALUE".padded(to: valueWidth))  DEFAULT"
        let lines = rows.map { "\($0.mark) \($0.key.padded(to: keyWidth))  \($0.value.padded(to: valueWidth))  \($0.fallback)" }
        return ([head] + lines).joined(separator: "\n") + "\n\n* changed from its default\n? waiting for your OK in Narrari, so not used yet\n"
    }

    // The value on stdout as stored; on stderr, the one used while it waits for the user's OK.
    static func get(_ key: String, in settings: SettingsStore, keychain: any KeyStoring) -> Command.Reply {
        guard let setting = SettingsList.setting(key) else { return unknown(key) }
        let waiting = inUse(setting, in: settings, keychain: keychain).map { "Waiting for your OK in Narrari; \(shown($0)) is used until then.\n" }
        return Command.Reply(output: setting.text(in: settings) + "\n", errors: waiting ?? "", status: 0)
    }

    // The value in use, when a guarded setting's stored one differs from it.
    private static func inUse(_ setting: any ListedSetting, in settings: SettingsStore, keychain: any KeyStoring) -> String? {
        guard let resting = ChangeReview.resting[setting.key] else { return nil }
        let allowed = (try? Approvals(keychain: keychain).all()[setting.key]) ?? resting
        return allowed == setting.text(in: settings) ? nil : allowed
    }

    @MainActor
    static func set(_ key: String, to text: String, in context: Command.Context) async -> Command.Reply {
        guard let setting = SettingsList.setting(key) else { return unknown(key) }
        if Retention.settings.contains(where: { $0.key == key }), let days = Int(text), days < 0 {
            return .failed("\(text) is not a value for \(key). Use 0 to keep forever, or a number of days.\n")
        }
        guard setting.set(text, in: context.settings) else {
            return .failed("\(shown(text)) is not a value for \(key). Use \(setting.allowed).\n")
        }
        context.announce(key)
        let asks = await asks(key, in: context)
        return .ok("\(key) is now \(shown(setting.text(in: context.settings))).\n" + asks)
    }

    @MainActor
    static func reset(_ key: String, in context: Command.Context) async -> Command.Reply {
        guard let setting = SettingsList.setting(key) else { return unknown(key) }
        setting.reset(in: context.settings)
        context.announce(key)
        let asks = await asks(key, in: context)
        return .ok("\(key) is back to its default, \(shown(setting.defaultText)).\n" + asks)
    }

    // A change that sends words out, or keeps them a shorter time, is used only after the user's OK in Narrari.
    @MainActor
    static func asks(_ key: String, in context: Command.Context) async -> String {
        let review = ChangeReview(
            settings: context.settings, keychain: context.keychain, history: context.history, meetings: context.meetings, modes: context.modes
        )
        guard let text = review.stored(key), await review.question(for: key, text: text) != nil else { return "" }
        return review.approvals.isRefused(key)
            ? "You refused a change to it since Narrari started, so Narrari puts it back. Change it in Narrari's settings.\n"
            : "Narrari asks for your OK before it uses it.\n"
    }

    private static func unknown(_ key: String) -> Command.Reply {
        .failed("\(key) is not a setting. The settings are:\n" + SettingsList.all.map { "  \($0.key)\n" }.joined())
    }

    // An empty value shows as "", so it can be told from a missing column.
    private static func shown(_ text: String) -> String {
        text.isEmpty ? "\"\"" : text
    }
}

extension String {
    func padded(to width: Int) -> String {
        count >= width ? self : self + String(repeating: " ", count: width - count)
    }
}

import Foundation

// What the user allowed for the settings that send words out or delete them, in the Keychain, where defaults write and
// the narrari command cannot change it. A process running as the same user can still replace a login Keychain item.
public struct Approvals: Sendable {
    private static let account = "approvals"
    private static let refusalsAccount = "refusals"
    static let saveFailure = "The change could not be saved in the Keychain, so it is not used. Try again."

    private let keychain: any KeyStoring

    public init(keychain: any KeyStoring) {
        self.keychain = keychain
    }

    // Throws when the Keychain could not be read, so nothing is taken as allowed and nothing is written over.
    func all() throws -> [String: String] {
        do {
            guard let text = try keychain.read(Self.account) else { return [:] }
            return try JSONDecoder().decode([String: String].self, from: Data(text.utf8))
        } catch {
            Log.failure("approval-read", error: error)
            throw error
        }
    }

    // False when the Keychain refused it, so the value stays unused.
    @discardableResult
    public func approve(_ text: String, for key: String) -> Bool {
        do {
            var all = try all()
            all[key] = text
            try keychain.write(json: all, for: Self.account)
            return true
        } catch {
            Log.failure("approval-save", error: error)
            return false
        }
    }

    // Until a value is allowed the resting one holds, so retention deletes nothing.
    func value<Value: SettingValue>(_ setting: Setting<Value>) -> Value {
        let text = (try? all()[setting.key]) ?? ChangeReview.resting[setting.key]
        return text.flatMap(Value.init(settingText:)) ?? setting.defaultValue
    }

    // Read through the page's mirror, so it redraws when the guard announces an OK.
    @MainActor
    func value<Value: SettingValue>(_ setting: Setting<Value>, on page: SettingsMirror) -> Value {
        _ = page.store
        return value(setting)
    }

    func sendsSpeech(from mode: String) -> Bool {
        ChangeReview.ids((try? all()[ModeStore.changeKey]) ?? "").contains(mode)
    }

    func allowSpeech(from mode: String) -> Bool {
        approve(ChangeReview.ids((try? all()[ModeStore.changeKey]) ?? "").union([mode]).sorted().joined(separator: ","), for: ModeStore.changeKey)
    }

    // Allowed before it is written, so the guard never asks about a change made on a settings page.
    @MainActor
    func allow<Value: SettingValue>(_ value: Value, for setting: Setting<Value>, on page: SettingsMirror) -> Bool {
        guard approve(value.settingText, for: setting.key) else { return false }
        Value.write(value, for: setting, in: page.store)
        return true
    }

    // Kept in the Keychain until Narrari starts again, so a writer cannot wear the user down and the command can say so.
    func refuse(_ key: String) {
        do {
            try keychain.write(json: refusals().union([key]).sorted(), for: Self.refusalsAccount)
        } catch {
            Log.failure("refusal-save", error: error)
        }
    }

    func isRefused(_ key: String) -> Bool {
        (try? refusals().contains(key)) ?? false
    }

    func forgetRefusals() {
        do {
            try keychain.delete(Self.refusalsAccount)
        } catch {
            Log.failure("refusal-forget", error: error)
        }
    }

    private func refusals() throws -> Set<String> {
        guard let text = try keychain.read(Self.refusalsAccount) else { return [] }
        return Set(try JSONDecoder().decode([String].self, from: Data(text.utf8)))
    }
}

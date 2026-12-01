import Foundation

public struct ChangeQuestion: Sendable, Equatable {
    public let title: String
    public let detail: String
}

// Whether a guarded value may be used as it stands, for the app that asks and the command that says so.
public struct ChangeReview: Sendable {
    // Each guarded value, with what holds until a value is allowed: no address, nothing sent, nothing deleted. Modes live in
    // a file, so theirs is the ids of the modes that send audio to the speech service.
    static let resting = [
        CleanupSettings.chatAddress.key: "",
        CleanupSettings.engine.key: CleanupEngineKind.local.rawValue,
        SpeechSettings.remoteAddress.key: "",
        SpeechSettings.usesRemote.key: false.settingText,
        MeetingsSettings.summaryModel.key: "",
        ModeStore.changeKey: "",
        HistorySettings.retentionDays.key: "0",
        MeetingsSettings.audioRetentionDays.key: "0"
    ]
    private static let keyAccounts = [
        CleanupSettings.chatAddress.key: CleanupSettings.chatKeyAccount, SpeechSettings.remoteAddress.key: SpeechSettings.remoteKeyAccount
    ]
    // True of an outside write, the first launch and a Keychain that lost what was allowed alike, so no case has softer words an app could pick.
    private static let unchosen = "Narrari has no record of you choosing it."

    let settings: SettingsStore
    let approvals: Approvals
    private let keychain: any KeyStoring
    private let history: HistoryStore
    private let meetings: MeetingStore
    private let modes: ModeStore
    private let now: @Sendable () -> Date

    public init(
        settings: SettingsStore, keychain: any KeyStoring, history: HistoryStore, meetings: MeetingStore, modes: ModeStore,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.settings = settings
        approvals = Approvals(keychain: keychain)
        self.keychain = keychain
        self.history = history
        self.meetings = meetings
        self.modes = modes
        self.now = now
    }

    // Nil when the file cannot be read, so nothing is taken from it.
    func stored(_ key: String) -> String? {
        guard key == ModeStore.changeKey else { return SettingsList.setting(key)?.text(in: settings) }
        return (try? modes.load()).map { book in
            book.modes.filter { $0.speech == .outside }.map(\.id).sorted().joined(separator: ",")
        }
    }

    // Back to the value in use, read now, so an OK given while the question stood is kept.
    func restore(_ key: String) {
        guard let all = try? approvals.all(), let allowed = all[key] ?? Self.resting[key] else { return }
        guard key == ModeStore.changeKey else {
            _ = SettingsList.setting(key)?.set(allowed, in: settings)
            return
        }
        let ids = Self.ids(allowed)
        do {
            try modes.edit { book in
                for var mode in book.modes where mode.speech == .outside && !ids.contains(mode.id) {
                    mode.speech = .local
                    try book.update(mode)
                }
            }
        } catch {
            Log.failure("modes-restore", error: error)
        }
    }

    // A key saved before addresses were kept with keys goes to an address only after Allow in a question that said so.
    func adoptKey(for key: String, at text: String) {
        guard let account = Self.keyAccounts[key], let address = try? ServiceAddress(text) else { return }
        do {
            try ServiceKey.adopt(account, for: address, in: keychain)
        } catch {
            Log.failure("key-adopt", error: error)
        }
    }

    // Nil when the value needs no OK: it sends nothing to a new place, sends nothing more and keeps nothing for a shorter time.
    @MainActor
    func question(for key: String, text: String) async -> ChangeQuestion? {
        // The shipped default with nothing allowed yet counts as allowed: no writer can choose it, and asking would train Allow.
        if (try? approvals.all()[key]) == nil, SettingsList.setting(key)?.isSet(in: settings) == false { return nil }
        return switch key {
        case CleanupSettings.chatAddress.key:
            address(
                text, for: CleanupSettings.chatAddress, sends: "text",
                use: "What you dictate and your meeting transcripts would go there to be cleaned up and summarised."
            )
        case SpeechSettings.remoteAddress.key:
            address(text, for: SpeechSettings.remoteAddress, sends: "audio", use: "What you dictate would go there to be transcribed.")
        case CleanupSettings.engine.key:
            text == CleanupEngineKind.chat.rawValue
                ? ChangeQuestion(
                    title: "Clean up your text at \(target(CleanupSettings.chatAddress))?", detail: "\(Self.unchosen) What you dictate would go there."
                )
                : nil
        case SpeechSettings.usesRemote.key:
            text == true.settingText
                ? ChangeQuestion(
                    title: "Turn on the speech service at \(target(SpeechSettings.remoteAddress))?",
                    detail: "\(Self.unchosen) What you dictate in a mode set to it would go there."
                )
                : nil
        case MeetingsSettings.summaryModel.key:
            text == SummaryModels.outside
                ? ChangeQuestion(
                    title: "Send meeting transcripts to \(target(CleanupSettings.chatAddress)) for summaries?",
                    detail: "\(Self.unchosen) The transcript and notes of each meeting would go there to be summarised."
                )
                : nil
        case ModeStore.changeKey:
            outsideSpeech(text)
        case HistorySettings.retentionDays.key:
            await retention(Int(text) ?? 0, for: HistorySettings.retentionDays, .dictations, keeps: "dictations")
        case MeetingsSettings.audioRetentionDays.key:
            await retention(Int(text) ?? 0, for: MeetingsSettings.audioRetentionDays, .meetingAudio, keeps: "meeting audio")
        default:
            nil
        }
    }

    // A mode's name is chosen by whoever wrote the file, so it is set apart and cut short, never read as the question's words.
    static func quoted(_ name: String) -> String {
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "“\(line.count > 32 ? line.prefix(31) + "…" : line)”"
    }

    static func ids(_ text: String) -> Set<String> {
        Set(text.split(separator: ",").map(String.init))
    }

    private func target(_ setting: Setting<String>) -> String {
        (try? ServiceAddress(approvals.value(setting)))?.shown ?? "an outside service"
    }

    // The whole address, since another path on the same host can be another account.
    private func address(_ text: String, for setting: Setting<String>, sends: String, use: String) -> ChangeQuestion? {
        guard let address = try? ServiceAddress(text), address.full != (try? ServiceAddress(approvals.value(setting)))?.full else { return nil }
        let hasKeyWithNoAddress = Self.keyAccounts[setting.key].flatMap { try? ServiceKey.origin($0, in: keychain) }?.isEmpty == true
        let key = hasKeyWithNoAddress ? " Your saved key would be sent there too." : ""
        return ChangeQuestion(title: "Send your \(sends) to \(address.shown)?", detail: "\(Self.unchosen) \(use)\(key)")
    }

    private func outsideSpeech(_ text: String) -> ChangeQuestion? {
        let added = Self.ids(text).subtracting(Self.ids((try? approvals.all()[ModeStore.changeKey]) ?? ""))
        guard !added.isEmpty else { return nil }
        let names = ((try? modes.load())?.modes ?? []).filter { added.contains($0.id) }.map { Self.quoted($0.name) }
        return ChangeQuestion(
            title: "Send audio from \(names.joined(separator: ", ")) to \(target(SpeechSettings.remoteAddress))?",
            detail: "\(Self.unchosen) What you dictate in \(names.count == 1 ? "that mode" : "those modes") would go there."
        )
    }

    // Whatever is kept now goes sooner, so a shorter time asks even when nothing is kept yet or old enough to go today.
    @MainActor
    private func retention(_ days: Int, for setting: Setting<Int>, _ kind: HistoryPageModel.Kind, keeps: String) async -> ChangeQuestion? {
        guard Retention.shortens(days, from: approvals.value(setting)) else { return nil }
        let title = "Keep \(keeps) for \(HistoryPageModel.title(forDays: days))?"
        do {
            let older = switch kind {
            case .dictations: try await history.dictations(olderThan: days, now: now())
            case .meetingAudio: try await MeetingRetention.meetings(olderThan: days, in: meetings, now: now())
            }
            let effect = older > 0
                ? HistoryPageModel.retentionWarning(kind, days: days, count: older)
                : "Nothing is deleted now, but your \(keeps) would be deleted sooner."
            return ChangeQuestion(title: title, detail: "\(Self.unchosen) \(effect)")
        } catch {
            Log.failure("change-review-count", error: error)
            return ChangeQuestion(title: title, detail: "\(Self.unchosen) What is older than that would be deleted now; it could not be counted.")
        }
    }
}

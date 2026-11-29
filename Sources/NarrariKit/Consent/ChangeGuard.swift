import Foundation

// Run by the app. A guarded value changed by anything but Narrari's own settings pages is used only once the user allows it.
@MainActor
public final class ChangeGuard {
    private let review: ChangeReview
    private let ask: @MainActor (ChangeQuestion) async -> Bool
    // Values that went back yet still read as stored, as a launch argument outranks what Narrari writes; each is left alone.
    private var held: [String: String] = [:]

    public init(review: ChangeReview, ask: @escaping @MainActor (ChangeQuestion) async -> Bool) {
        self.review = review
        self.ask = ask
    }

    public func start() {
        review.approvals.forgetRefusals()
        let updates = SettingsChanges.updates(of: Set(ChangeReview.resting.keys))
        Task { [weak self] in
            await self?.settle()
            for await _ in updates { await self?.settle() }
        }
    }

    public func settle() async {
        for key in ChangeReview.resting.keys.sorted() { await settle(key) }
    }

    private func settle(_ key: String) async {
        let approvals = review.approvals
        guard let text = review.stored(key), held[key] != text, let approved = try? approvals.all(), text != approved[key] else { return }
        let question = await review.question(for: key, text: text)
        if let question {
            // Refused once, any change to the same setting goes back unasked, whatever value or port a writer tries next.
            let wasRefused = approvals.isRefused(key)
            let isAllowed = wasRefused ? false : await ask(question)
            Log.event(isAllowed ? "change-allowed" : "change-refused")
            if !isAllowed, !wasRefused { approvals.refuse(key) }
            // A value written while the question stood was not the one asked about; it is settled on its own turn.
            guard review.stored(key) == text else { return }
            guard isAllowed else { return restore(key, from: text) }
        }
        guard approvals.approve(text, for: key) else { return restore(key, from: text) }
        if question != nil { review.adoptKey(for: key, at: text) }
        // Announced again, so whatever follows the setting reads the value now that it counts.
        SettingsChanges.post(key)
    }

    // Unused either way, since every reader takes the allowed value; held, so the write it announces asks nothing again.
    private func restore(_ key: String, from text: String) {
        review.restore(key)
        guard review.stored(key) == text else { return }
        Log.event("change-held")
        held[key] = text
    }
}

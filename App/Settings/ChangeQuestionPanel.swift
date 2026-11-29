import AppKit
import NarrariKit
import SwiftUI

// Asks before a setting changed from outside Narrari is used. It never takes the keyboard, so nothing typed or
// dictated into another app can answer it: only a click does.
@MainActor
final class ChangeQuestionPanel {
    private let panel = UnsharedPanel(isKeyable: false)
    private var answer: ((Bool) -> Void)?

    init() {
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    func ask(_ question: ChangeQuestion) async -> Bool {
        await withCheckedContinuation { continuation in
            answer = { continuation.resume(returning: $0) }
            show(question)
        }
    }

    private func show(_ question: ChangeQuestion) {
        let hosting = NSHostingView(rootView: ChangeQuestionView(question: question) { [weak self] in self?.close(with: $0) })
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        panel.center()
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    private func close(with isAllowed: Bool) {
        panel.orderOut(nil)
        panel.contentView = nil
        let answer = answer
        self.answer = nil
        answer?(isAllowed)
    }
}

private struct ChangeQuestionView: View {
    let question: ChangeQuestion
    let onAnswer: (Bool) -> Void

    // A click already on its way when the question appears must not answer it.
    @State private var takesClicks = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.window)
        VStack(alignment: .leading, spacing: Space.s8) {
            Text(question.title)
                .font(Typeface.bodyStrong)
                .foregroundStyle(Color.ink)
                .accessibilityAddTraits(.isHeader)
            Text(question.detail)
                .font(Typeface.small)
                .foregroundStyle(Color.ink2)
            HStack(spacing: Space.s8) {
                Spacer(minLength: 0)
                Button("Don't Allow") { onAnswer(false) }.buttonStyle(.secondary)
                Button("Allow") { onAnswer(true) }.buttonStyle(.primary)
            }
            .disabled(!takesClicks)
            .padding(.top, Space.s8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Space.s20)
        .frame(width: WindowMetrics.questionWidth)
        .background(Color.surface, in: shape)
        .overlay(shape.strokeBorder(Color.rule, lineWidth: ControlMetrics.edge))
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement("\(question.title) \(question.detail)").post() }
        .task {
            try? await Task.sleep(for: Motion.questionArming)
            takesClicks = true
        }
    }
}

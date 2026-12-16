import Foundation
import Observation

public enum MeetingNotice: Sendable, Equatable {
    case failed(Problem)
    case liveText(LiveTextNotice)

    public var message: String {
        switch self {
        case .failed(let problem): problem.message
        case .liveText(let notice): notice.message
        }
    }
}

// What a meeting shows on screen: the call notice, and the meeting bar as the recorder pill, the corner chip or its dot. While the
// screen is shared or recorded none of it is drawn, a dictation's pill included.
@MainActor
@Observable
public final class MeetingSurfaces {
    public enum Bar: Sendable, Equatable {
        case recording
        case paused
        case callEnded(secondsLeft: Int)
        case notice(MeetingNotice)
        // Recording goes on with a track going wrong; it goes back to recording once the track is healthy.
        case trouble(RecordingTrouble)

        public var announcement: String {
            switch self {
            case .recording: "Recording meeting"
            case .paused: "Paused"
            case .callEnded(let left): "Call ended, stopping in \(left) seconds"
            case .notice(let notice): notice.message
            case .trouble(let trouble): trouble.message
            }
        }

        public var takesClicks: Bool {
            if case .notice = self { return false }
            return true
        }

        // What a hidden bar still shows, because a recording that fails unseen is lost.
        var isProblem: Bool {
            switch self {
            case .notice(.failed), .trouble: true
            case .recording, .paused, .callEnded, .notice(.liveText): false
            }
        }
    }

    public struct Offer: Sendable, Equatable {
        public let app: String
        public let title: String?
    }

    public private(set) var style: MeetingBar
    @ObservationIgnored public var onOpenMeeting: ((UUID) -> Void)?
    private var notice: MeetingNotice?
    private var isPointerInside = false

    @ObservationIgnored private let session: MeetingSession
    @ObservationIgnored private let dictation: DictationSession
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let lingering: TimedFlag
    @ObservationIgnored private var noticeEnd: Task<Void, Never>?
    @ObservationIgnored private var seen: (problem: Problem?, liveText: LiveTextNotice?) = (nil, nil)

    static let chipLinger: Duration = .seconds(1)

    public init(session: MeetingSession, dictation: DictationSession, settings: SettingsStore, clock: any Clock<Duration>) {
        self.session = session
        self.dictation = dictation
        self.clock = clock
        lingering = TimedFlag(clock: clock)
        style = settings.value(MeetingsSettings.bar)
        let changes = SettingsChanges.updates(of: [MeetingsSettings.bar.key])
        Task { [weak self] in
            for await _ in changes { self?.style = settings.value(MeetingsSettings.bar) }
        }
        followNotices()
        followChip()
    }

    public var isHidden: Bool { session.isScreenWatched }

    // Nil with automatic start, which records at once, and while the screen is watched, so the offer waits.
    public var offer: Offer? {
        session.shownOffer.map { Offer(app: $0, title: session.offeredTitle) }
    }

    public var bar: Bar? {
        guard !isHidden else { return nil }
        if let left = session.stopCountdown { return .callEnded(secondsLeft: left) }
        if let notice { return .notice(notice) }
        switch session.state {
        case .recording: return session.trouble.map(Bar.trouble) ?? .recording
        case .paused: return .paused
        case .idle, .offered, .processing: return nil
        }
    }

    public var pill: Bar? {
        switch style {
        case .pill: bar
        case .chip, .dot: nil
        case .hidden: bar.flatMap { $0.isProblem ? $0 : nil }
        }
    }

    public var chip: Bar? { style == .chip || style == .dot ? bar : nil }

    // Under the pointer the dot shows the closed chip, never the controls, whose Stop would sit under the click.
    public var showsDot: Bool { style == .dot && chip != nil && !isChipOpen && !isPointerInside && !lingering.isOn }

    // The dot's chip opens only by itself, with Stop where a resting pointer may be, so it is look-only.
    public var chipTakesClicks: Bool { chip?.takesClicks == true && !(style == .dot && isChipOpen) }

    public var showsDictation: Bool { dictation.showsPill && !isHidden }

    // A dictation takes the capsule; the meeting waits beside it as a circle with its mark and takes no clicks.
    public var isFolded: Bool { pill != nil && showsDictation }

    public var showsPill: Bool { showsDictation || pill != nil }

    public var pillTakesClicks: Bool { !showsDictation && pill?.takesClicks == true }

    // The countdown, a notice and trouble open the chip by themselves; otherwise it opens under the pointer and closes a second after it leaves.
    public var isChipOpen: Bool {
        switch chip {
        case nil: false
        case .callEnded, .notice, .trouble: true
        case .recording, .paused: style != .dot && (isPointerInside || lingering.isOn)
        }
    }

    public var marksRecording: Bool { session.isMeetingUnderWay && !isHidden }

    // A click on the bar outside its buttons opens the meeting it records; folded beside a dictation or showing a notice it does nothing.
    public func barClicked() {
        guard let bar, bar.takesClicks, !isFolded, let id = session.recordingID else { return }
        onOpenMeeting?(id)
    }

    public func pointer(isInside: Bool) {
        guard isInside != isPointerInside, !isInside || chip != nil else { return }
        isPointerInside = isInside
        if isInside { lingering.turnOff() } else { lingering.turnOn(for: Self.chipLinger) }
    }

    // "12:04", and "1:02:04" past the hour. The margin keeps a whole second summed from host times from reading as the one before.
    public nonisolated static func elapsedText(seconds: Double) -> String {
        let total = max(0, Int(seconds + 0.001))
        let (hours, minutes, rest) = (total / 3_600, total / 60 % 60, total % 60)
        let tail = String(format: "%02d", rest)
        return hours > 0 ? "\(hours):" + String(format: "%02d", minutes) + ":\(tail)" : "\(minutes):\(tail)"
    }

    public nonisolated static func countdownText(secondsLeft: Int) -> String {
        "Call ended, stopping in \(secondsLeft) s"
    }

    // A chip taken away under the pointer is told no exit, so the next meeting's chip would open, or its dot not show.
    private func followChip() {
        let isShown = withObservationTracking { chip != nil } onChange: { [weak self] in
            Task { @MainActor in self?.followChip() }
        }
        if !isShown, isPointerInside { isPointerInside = false }
    }

    // A start that failed, a stop for a full disk or one not saved, and live text stopping each show once, for as long as a dictation's notice.
    private func followNotices() {
        let now = withObservationTracking {
            (problem: session.problem, liveText: session.liveText?.notice)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followNotices() }
        }
        if let problem = now.problem, problem != seen.problem {
            show(.failed(problem))
        } else if let live = now.liveText, live != seen.liveText {
            show(.liveText(live))
        }
        seen = now
    }

    private func show(_ notice: MeetingNotice) {
        self.notice = notice
        noticeEnd?.cancel()
        noticeEnd = Task { [weak self, clock] in
            guard (try? await clock.sleep(for: DictationSession.noticeDuration)) != nil else { return }
            self?.notice = nil
        }
    }
}

import Foundation

// What shows while a meeting records: the recorder pill, the corner chip, the corner dot that opens into the chip under the pointer,
// or nothing until the recording has a problem.
public enum MeetingBar: String, CaseIterable, Sendable {
    case pill
    case chip
    case dot
    case hidden
}

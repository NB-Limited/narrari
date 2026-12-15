import Foundation
import NaturalLanguage

// On 68 dictations (15-Dec-26) the clean-up model left 28 of 91 fillers and 10 of 16 doubled words; this takes them first.
public enum Disfluencies {
    static let meantTwice: Set<String> = [
        "that", "had", "very", "really", "no", "yes", "bye", "ha", "her", "in", "is", "on", "да", "не", "много"
    ]
    // Elsewhere um is a word, as in German "um drei Uhr", and a doubled word is grammar, as in German "die die" or French "nous nous".
    static let languages: Set<String> = ["en", "bg"]
    // Bulgarian doubles a word for emphasis, as in "бавно бавно"; only a run of words said twice is taken there.
    static let doublesWordsOnPurpose: Set<String> = ["bg"]

    private static let edge = "\\p{L}\\p{N}'’-"
    // Lower case or a capital first letter only, so "UM" as a name stays.
    private static let sound = "(?:[Uu](?:h+m*|m+)|[Ee]rm+)"
    private static let filler = expression("(?<![\(edge)])(?:\\(\(sound)\\)|\(sound)(?![\(edge)])),?", options: [])
    // Letters only, so a number read out twice, as in a phone number, stays.
    private static let repeated = expression(
        "(?<![\(edge)])((?:[\\p{L}'’-]+[ \\t]+){0,2}[\\p{L}'’-]+)(?:[ \\t]+\\1)+(?![\(edge)])", options: [.caseInsensitive]
    )
    private static let leftovers = [
        ("[ \\t]+(\\.{2,}|…)", "$1"), ("[ \\t]{2,}", " "), ("[ \\t]+([,.?!;:])(?=\\s|$)", "$1"),
        (",+([,.?!;:])", "$1"), ("(?m)^[ \\t,]+", ""), ("(?m)[ \\t]+$", "")
    ]

    public static func removed(from text: String) -> String {
        let whole = SpokenLanguage.main(of: SpokenLanguage.words(byLanguage: [text]))
        var result = ""
        var cursor = text.startIndex
        // The gap around a sentence left with no words: the wider one stays, so a paragraph break is not lost.
        var droppedGap: Substring?
        for sentence in sentences(in: text) {
            let gap = text[cursor..<sentence.lowerBound]
            cursor = sentence.upperBound
            let kept = removed(inSentence: text[sentence], whole: whole)
            guard hasWords(kept) || !hasWords(text[sentence]) else {
                droppedGap = droppedGap.map { result.isEmpty ? $0 : wider($0, gap) } ?? gap
                continue
            }
            result += droppedGap.map { result.isEmpty ? $0 : wider($0, gap) } ?? gap
            result += kept
            droppedGap = nil
        }
        return result + text[cursor...]
    }

    private static func hasWords(_ text: some StringProtocol) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }

    private static func wider(_ one: Substring, _ other: Substring) -> Substring {
        let breaks = { (gap: Substring) in gap.filter(\.isNewline).count }
        return (breaks(one), one.count) >= (breaks(other), other.count) ? one : other
    }

    private static func isCyrillic(_ text: Substring) -> Bool {
        text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    private static func removed(inSentence sentence: Substring, whole: String?) -> String {
        let detected = SpokenLanguage.detect(String(sentence))
        guard (detected ?? whole).map(languages.contains) ?? true else { return String(sentence) }
        // A short sentence the recognizer is unsure of may still be Bulgarian, as "Не не." is.
        let language = detected ?? (isCyrillic(sentence) ? "bg" : whole)
        let isSingleWordDropped = !(language.map(doublesWordsOnPurpose.contains) ?? false)
        let removed = withoutRepeats(withoutFillers(String(sentence)), isSingleWordDropped: isSingleWordDropped)
        return removed == sentence ? String(sentence) : tidied(removed)
    }

    // Each without the spaces around it, so the gaps between sentences stay as they were.
    private static func sentences(in text: String) -> [Range<String.Index>] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap { range in
            guard let start = text[range].firstIndex(where: { !$0.isWhitespace }),
                  let end = text[range].lastIndex(where: { !$0.isWhitespace }) else { return nil }
            return start..<text.index(after: end)
        }
    }

    private static func withoutFillers(_ text: String) -> String {
        var result = ""
        var cursor = text.startIndex
        var capitalizesNext = false
        for match in filler.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let gap = text[cursor..<range.lowerBound]
            result += capitalized(gap, if: capitalizesNext)
            let isGapEmpty = gap.allSatisfy { $0.isWhitespace || $0 == "," }
            capitalizesNext = text[range].first?.isUppercase == true || (capitalizesNext && isGapEmpty)
            cursor = range.upperBound
        }
        return result + capitalized(text[cursor...], if: capitalizesNext)
    }

    private static func withoutRepeats(_ text: String, isSingleWordDropped: Bool) -> String {
        var result = ""
        var cursor = text.startIndex
        for match in repeated.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let first = Range(match.range(at: 1), in: text) else { continue }
            if !text[first].contains(where: \.isWhitespace), !isDroppedTwice(text[first], in: text[whole], isSingleWordDropped) {
                continue
            }
            result += text[cursor..<whole.lowerBound] + text[first]
            cursor = whole.upperBound
        }
        return result + text[cursor...]
    }

    // A name said twice, as in "Bora Bora", has a capital on both; "I I" is the one word that always does.
    private static func isDroppedTwice(_ word: Substring, in run: Substring, _ isSingleWordDropped: Bool) -> Bool {
        let words = run.split(whereSeparator: \.isWhitespace)
        let isName = word != "I" && words.allSatisfy { $0.first?.isUppercase == true }
        return isSingleWordDropped && !isName && !meantTwice.contains(word.lowercased())
    }

    // A filler taken from the start of a sentence leaves its capital to the word after it, unless that word has its own
    // inner capitals, as "iPhone" does.
    private static func capitalized(_ piece: Substring, if isCapitalized: Bool) -> String {
        guard isCapitalized, let letter = piece.firstIndex(where: \.isLetter),
              piece[..<letter].allSatisfy({ $0.isWhitespace || $0 == "," }) else { return String(piece) }
        let word = piece[letter...].prefix { !$0.isWhitespace }
        guard !word.dropFirst().contains(where: \.isUppercase) else { return String(piece) }
        return piece[..<letter] + piece[letter].uppercased() + piece[piece.index(after: letter)...]
    }

    private static func tidied(_ text: String) -> String {
        leftovers.reduce(text) { text, rule in
            text.replacingOccurrences(of: rule.0, with: rule.1, options: .regularExpression)
        }
    }

    private static func expression(_ pattern: String, options: NSRegularExpression.Options) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Disfluencies pattern does not compile")
        }
    }
}

import Foundation
import NaturalLanguage

/// Some text read from another app, and where the selection sits inside it.
struct TextAroundSelection: Equatable, Sendable {
    var text: String
    /// The selection within `text`, in UTF-16 units (the units the Accessibility API uses).
    var selection: NSRange
}

/// Cuts the sentence, the nearby text and the broader context out of the text
/// around a selection. Pure logic: no Accessibility calls, so it can be unit tested.
enum ContextExtractor {
    /// Characters taken on each side of the selection for the nearby text (same as the extension).
    static let nearbyRadius = 100
    /// Maximum length of the broader context (same as the extension).
    static let broaderLimit = 3000
    /// Longest sentence passed to the prompt. Longer "sentences" are usually lists or code.
    static let sentenceLimit = 1500

    struct Context: Equatable {
        var sentence: String?
        var nearby: String?
        var broader: String?
    }

    static func context(in source: TextAroundSelection) -> Context {
        guard let sliced = trimmedToWorkingSlice(source) else { return Context() }
        let source = separatingGluedSentences(sliced)
        let ns = source.text as NSString
        let sel = source.selection
        let selected = collapse(ns.substring(with: sel))

        // Sentence(s) that overlap the selection, within its paragraph.
        var sentence = sentenceRange(around: sel, in: ns).map { clean(ns.substring(with: $0)) }
        if let s = sentence, collapse(s) == selected || s.utf16.count > sentenceLimit || s.isEmpty {
            sentence = nil
        }

        // Nearby: about 100 characters each side, without cutting words in half.
        let nearbyStart = snapForward(max(0, sel.location - nearbyRadius), limit: sel.location, in: ns)
        let nearbyEnd = snapBackward(min(ns.length, NSMaxRange(sel) + nearbyRadius), limit: NSMaxRange(sel), in: ns)
        var nearby: String? = clean(ns.substring(with: NSRange(location: nearbyStart, length: nearbyEnd - nearbyStart)))
        if let n = nearby, collapse(n) == selected || n.isEmpty { nearby = nil }

        // Broader: whole paragraphs around the selection, up to the limit.
        var broader: String? = clean(ns.substring(with: broaderRange(around: sel, in: ns)))
        if let b = broader {
            let collapsedBroader = collapse(b)
            let alreadyCovered = collapsedBroader == selected
                || (nearby.map { collapse($0).contains(collapsedBroader) } ?? false)
                || (sentence.map { collapse($0).contains(collapsedBroader) } ?? false)
            if alreadyCovered || b.isEmpty { broader = nil }
        }

        return Context(sentence: sentence, nearby: nearby, broader: broader)
    }

    /// Finds `expected` (the text macOS handed to the Services menu) inside `source`.
    /// Returns `source` unchanged if its selection already matches, the nearest exact
    /// occurrence otherwise, or nil if the text isn't there (wrong element, so no context).
    static func locate(_ expected: String, in source: TextAroundSelection) -> TextAroundSelection? {
        let ns = source.text as NSString
        guard source.selection.location != NSNotFound, NSMaxRange(source.selection) <= ns.length else { return nil }

        let wanted = collapse(expected)
        guard !wanted.isEmpty else { return nil }
        if collapse(ns.substring(with: source.selection)) == wanted { return source }

        let needle = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        var best: NSRange?
        var searchRange = NSRange(location: 0, length: ns.length)
        while searchRange.length > 0 {
            let found = ns.range(of: needle, options: [], range: searchRange)
            guard found.location != NSNotFound else { break }
            if best == nil || abs(found.location - source.selection.location) < abs(best!.location - source.selection.location) {
                best = found
            }
            let next = found.location + max(found.length, 1)
            searchRange = NSRange(location: next, length: ns.length - next)
        }
        return best.map { TextAroundSelection(text: source.text, selection: $0) }
    }

    /// Hold key: the selection comes straight from the Accessibility API, often with a
    /// trailing space (double-click in Safari) or a line break. Shrinks the selection to
    /// exclude whitespace at either end. Nil if nothing but whitespace is selected.
    static func trimmingSelectionWhitespace(_ source: TextAroundSelection) -> TextAroundSelection? {
        let ns = source.text as NSString
        var sel = source.selection
        guard sel.location != NSNotFound, sel.length > 0, NSMaxRange(sel) <= ns.length else { return nil }
        while sel.length > 0, isWhitespace(at: sel.location, in: ns) {
            sel.location += 1
            sel.length -= 1
        }
        while sel.length > 0, isWhitespace(at: NSMaxRange(sel) - 1, in: ns) {
            sel.length -= 1
        }
        guard sel.length > 0 else { return nil }
        return TextAroundSelection(text: source.text, selection: sel)
    }

    /// Hold key with no selection: the word closest to `index`, the character position under
    /// the mouse pointer (UTF-16). A position just after a word counts as on it, since the
    /// pointer over the right half of a word's last letter reports the position after it.
    /// Ties go to the word on the left. Nil if no word is within `maxDistance` characters.
    static func wordRange(nearest index: Int, in text: String, maxDistance: Int = 40) -> NSRange? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        let index = min(max(0, index), ns.length)

        // Tokenize only a window around the pointer; documents can be long.
        let window = ns.rangeOfComposedCharacterSequences(for: NSRange(
            location: max(0, index - 200),
            length: min(ns.length, index + 200) - max(0, index - 200)))
        let windowText = ns.substring(with: window)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = windowText
        tokenizer.setLanguage(.english)

        var best: (range: NSRange, distance: Int)?
        tokenizer.enumerateTokens(in: windowText.startIndex..<windowText.endIndex) { tokenRange, _ in
            // Skip "words" with no letters or digits, e.g. U+FFFC image placeholders.
            guard windowText[tokenRange].unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return true }
            let local = NSRange(tokenRange, in: windowText)
            let range = NSRange(location: local.location + window.location, length: local.length)
            let distance: Int
            if index >= range.location && index < NSMaxRange(range) {
                distance = 0
            } else if index < range.location {
                distance = range.location - index
            } else {
                distance = index - NSMaxRange(range)  // 0 right after the word
            }
            // Strictly smaller wins, so the left word keeps a tie. But a word that actually
            // contains the index beats one that merely ends there.
            let contains = index >= range.location && index < NSMaxRange(range)
            if best == nil || distance < best!.distance || (contains && distance == best!.distance) {
                best = (range, distance)
            }
            return range.location <= index + maxDistance
        }
        guard let best, best.distance <= maxDistance else { return nil }
        return best.range
    }

    // MARK: - Pieces

    /// Very long documents: keep only a generous slice around the selection, so the
    /// NSString and tokenizer work stays small.
    private static func trimmedToWorkingSlice(_ source: TextAroundSelection) -> TextAroundSelection? {
        let ns = source.text as NSString
        let sel = source.selection
        guard sel.location != NSNotFound, sel.length > 0, NSMaxRange(sel) <= ns.length else { return nil }

        let margin = broaderLimit * 2
        let start = max(0, sel.location - margin)
        let end = min(ns.length, NSMaxRange(sel) + margin)
        if start == 0 && end == ns.length { return source }

        // Don't split emoji or other multi-unit characters at the edges.
        let slice = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        return TextAroundSelection(
            text: ns.substring(with: slice),
            selection: NSRange(location: sel.location - slice.location, length: sel.length)
        )
    }

    /// Chrome drops the line break between paragraphs, so text arrives as
    /// "another question.A new report". Insert a line break after a sentence end that runs
    /// straight into a capital letter, so sentences and paragraphs split correctly.
    /// Requires two lowercase letters before the stop, so "U.S.A" and "e.g." are left alone.
    static func separatingGluedSentences(_ source: TextAroundSelection) -> TextAroundSelection {
        let regex = try! NSRegularExpression(pattern: "(?<=\\p{Ll}\\p{Ll}[.!?][\"”’)]?)(?=\\p{Lu})")
        let ns = source.text as NSString
        let matches = regex.matches(in: source.text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return source }

        let result = NSMutableString(string: source.text)
        var selection = source.selection
        // Insert from the end, so earlier offsets stay valid.
        for match in matches.reversed() {
            let at = match.range.location
            result.insert("\n", at: at)
            if at <= selection.location {
                selection.location += 1
            } else if at < NSMaxRange(selection) {
                selection.length += 1
            }
        }
        return TextAroundSelection(text: result as String, selection: selection)
    }

    private static func sentenceRange(around sel: NSRange, in ns: NSString) -> NSRange? {
        let paragraph = ns.paragraphRange(for: sel)
        let paragraphText = ns.substring(with: paragraph)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = paragraphText

        var union: NSRange?
        tokenizer.enumerateTokens(in: paragraphText.startIndex..<paragraphText.endIndex) { range, _ in
            let local = NSRange(range, in: paragraphText)
            let global = NSRange(location: local.location + paragraph.location, length: local.length)
            if NSIntersectionRange(global, sel).length > 0 {
                union = union.map { NSUnionRange($0, global) } ?? global
            }
            return true
        }
        return union
    }

    private static func broaderRange(around sel: NSRange, in ns: NSString) -> NSRange {
        var range = ns.paragraphRange(for: sel)

        // One huge paragraph: take a window centred on the selection instead.
        if range.length > broaderLimit {
            let spare = max(0, broaderLimit - sel.length) / 2
            let start = snapForward(max(range.location, sel.location - spare), limit: sel.location, in: ns)
            let end = snapBackward(min(NSMaxRange(range), NSMaxRange(sel) + spare), limit: NSMaxRange(sel), in: ns)
            return NSRange(location: start, length: end - start)
        }

        // Add whole paragraphs before and after, alternating, while they fit.
        var grew = true
        while grew {
            grew = false
            if range.location > 0 {
                let previous = ns.paragraphRange(for: NSRange(location: range.location - 1, length: 0))
                if range.length + previous.length <= broaderLimit {
                    range = NSUnionRange(range, previous)
                    grew = true
                }
            }
            if NSMaxRange(range) < ns.length {
                let next = ns.paragraphRange(for: NSRange(location: NSMaxRange(range), length: 0))
                if range.length + next.length <= broaderLimit {
                    range = NSUnionRange(range, next)
                    grew = true
                }
            }
        }
        return range
    }

    /// Moves `index` forward to the start of a word, but never past `limit`.
    /// Gives up (keeps `index`) if there's no space within 30 characters, e.g. a long URL.
    private static func snapForward(_ index: Int, limit: Int, in ns: NSString) -> Int {
        guard index > 0, !isWhitespace(at: index - 1, in: ns) else { return index }
        var i = index
        while i < limit && i - index < 30 {
            if isWhitespace(at: i, in: ns) { return i + 1 }
            i += 1
        }
        return ns.rangeOfComposedCharacterSequence(at: index).location
    }

    /// Moves `index` back to the end of a word, but never before `limit`.
    private static func snapBackward(_ index: Int, limit: Int, in ns: NSString) -> Int {
        guard index < ns.length, !isWhitespace(at: index, in: ns) else { return index }
        var i = index
        while i > limit && index - i < 30 {
            if isWhitespace(at: i - 1, in: ns) { return i - 1 }
            i -= 1
        }
        return NSMaxRange(ns.rangeOfComposedCharacterSequence(at: index - 1))
    }

    private static func isWhitespace(at index: Int, in ns: NSString) -> Bool {
        guard index >= 0, index < ns.length, let scalar = Unicode.Scalar(ns.character(at: index)) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// Trims the ends and squeezes runs of blank lines, keeping single line breaks.
    private static func clean(_ text: String) -> String {
        // U+FFFC marks an image or attachment (common in Mail and web pages).
        text.replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// All whitespace runs become one space. Used to compare texts that differ only in layout.
    static func collapse(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

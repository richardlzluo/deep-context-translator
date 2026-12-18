import CoreGraphics
import Foundation

/// One line of text recognised on screen. Rectangles are in Accessibility coordinates:
/// points, origin at the top left of the main display, y pointing down.
struct OCRLine: Equatable, Sendable {
    struct Word: Equatable, Sendable {
        /// The word within `text`, in UTF-16 units.
        var range: NSRange
        var bounds: CGRect
    }

    var text: String
    var bounds: CGRect
    /// Words with their rectangles. Only filled in for lines near the pointer.
    var words: [Word] = []
}

/// The recognised lines rebuilt into one text: lines that look like one paragraph are joined
/// with spaces, and paragraphs are separated by line breaks.
struct OCRPage: Equatable, Sendable {
    var text: String
    /// Where each input line ended up in `text`, by the line's index.
    var lineRanges: [NSRange]
}

/// What OCR found: the text with the target selected, and the target's screen rectangle.
struct OCRReading: Equatable, Sendable {
    var around: TextAroundSelection
    /// Accessibility coordinates.
    var bounds: CGRect
}

/// Turns recognised lines into a page of text and finds the word under the pointer (SPEC §5.4).
/// Pure logic: no screen capture or Vision calls, so it can be unit tested.
enum OCRLayout {
    /// The word under (or closest to) `point`, inside the page of text it belongs to.
    /// Nil if no recognised word is within about a line's height of the pointer.
    static func reading(at point: CGPoint, lines: [OCRLine]) -> OCRReading? {
        guard let (lineIndex, wordIndex) = nearestWord(to: point, in: lines) else { return nil }
        let page = page(from: lines)
        let line = lines[lineIndex]
        let word = line.words[wordIndex]
        let lineRange = page.lineRanges[lineIndex]

        // The word as placed in the page. A hyphen dropped at the line end is cut off here,
        // then the tokenizer picks up the whole rejoined word ("exam-" + "ple" → "example").
        let start = lineRange.location + word.range.location
        let length = max(1, min(word.range.length, NSMaxRange(lineRange) - start))
        let placed = NSRange(location: start, length: length)
        let selection = ContextExtractor.wordRange(nearest: start, in: page.text, maxDistance: 0) ?? placed

        var bounds = word.bounds
        if NSMaxRange(selection) > NSMaxRange(lineRange),
           let next = lines.indices.first(where: { NSLocationInRange(NSMaxRange(selection) - 1, page.lineRanges[$0]) }) {
            bounds = bounds.union(lines[next].words.first?.bounds ?? lines[next].bounds)
        }
        return OCRReading(around: TextAroundSelection(text: page.text, selection: selection), bounds: bounds)
    }

    /// Services menu: finds `needle` (the selected text macOS handed over) in the recognised
    /// text, taking the occurrence closest to `point`. Case and line breaks may differ from
    /// the screen. Nil if it isn't there.
    static func locate(_ needle: String, near point: CGPoint, lines: [OCRLine]) -> OCRReading? {
        let words = needle.split(whereSeparator: { $0.isWhitespace }).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty, !lines.isEmpty,
              let regex = try? NSRegularExpression(pattern: words.joined(separator: "\\s+"), options: [.caseInsensitive])
        else { return nil }

        let page = page(from: lines)
        let ns = page.text as NSString
        // The pointer's position in the text: the start of the line closest to it.
        let nearestLine = lines.indices.min { distance(point, lines[$0].bounds) < distance(point, lines[$1].bounds) }!
        let pointerOffset = page.lineRanges[nearestLine].location

        let matches = regex.matches(in: page.text, range: NSRange(location: 0, length: ns.length))
        guard let best = matches.min(by: { abs($0.range.location - pointerOffset) < abs($1.range.location - pointerOffset) })
        else { return nil }

        let covered = lines.indices.filter { NSIntersectionRange(page.lineRanges[$0], best.range).length > 0 }
        let bounds = covered.map { lines[$0].bounds }.reduce(CGRect.null) { $0.union($1) }
        return OCRReading(around: TextAroundSelection(text: page.text, selection: best.range), bounds: bounds)
    }

    // MARK: - Pieces

    /// The word nearest the pointer, as (line index, word index). Being off by a little
    /// vertically matters more than horizontally, so the pointer's own line wins.
    static func nearestWord(to point: CGPoint, in lines: [OCRLine]) -> (Int, Int)? {
        var best: (line: Int, word: Int, score: CGFloat)?
        for (l, line) in lines.enumerated() {
            let height = max(line.bounds.height, 4)
            for (w, word) in line.words.enumerated() {
                let dx = max(word.bounds.minX - point.x, 0, point.x - word.bounds.maxX)
                let dy = max(word.bounds.minY - point.y, 0, point.y - word.bounds.maxY)
                guard dx <= height * 1.5, dy <= height * 0.75 else { continue }
                let score = dx + 2 * dy
                if best == nil || score < best!.score {
                    best = (l, w, score)
                }
            }
        }
        return best.map { ($0.line, $0.word) }
    }

    /// Groups lines into paragraphs and joins them into one text.
    static func page(from lines: [OCRLine]) -> OCRPage {
        var lineRanges = Array(repeating: NSRange(location: 0, length: 0), count: lines.count)
        let text = NSMutableString()
        for (p, paragraph) in paragraphs(lines).enumerated() {
            if p > 0 { text.append("\n") }
            for (i, index) in paragraph.enumerated() {
                // Only trailing whitespace is trimmed, so word ranges (from the line start) stay valid.
                let lineText = trimmingTrailingWhitespace(lines[index].text)
                if i > 0 {
                    let previous = paragraph[i - 1]
                    if joinsWithoutSpace(lines[previous].text, lineText) {
                        // Drop the hyphen at the end of the previous line.
                        text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
                        lineRanges[previous].length -= 1
                    } else {
                        text.append(" ")
                    }
                }
                lineRanges[index] = NSRange(location: text.length, length: (lineText as NSString).length)
                text.append(lineText)
            }
        }
        return OCRPage(text: text as String, lineRanges: lineRanges)
    }

    /// Lines grouped into paragraphs (indices into `lines`), in reading order: top to bottom,
    /// then left to right. A line continues a paragraph when it sits just below that
    /// paragraph's last line, overlaps it horizontally and has a similar height. Side-by-side
    /// columns don't overlap, so they stay apart.
    static func paragraphs(_ lines: [OCRLine]) -> [[Int]] {
        let order = lines.indices.sorted {
            let a = lines[$0].bounds, b = lines[$1].bounds
            return abs(a.minY - b.minY) > min(a.height, b.height) / 2 ? a.minY < b.minY : a.minX < b.minX
        }
        var groups: [[Int]] = []
        for index in order {
            let line = lines[index].bounds
            var bestGroup: Int?
            var bestGap = CGFloat.infinity
            for (g, group) in groups.enumerated() {
                let last = lines[group.last!].bounds
                let height = (last.height + line.height) / 2
                let gap = line.minY - last.maxY
                let overlap = min(last.maxX, line.maxX) - max(last.minX, line.minX)
                let similarHeight = max(last.height, line.height) <= 1.5 * min(last.height, line.height)
                guard line.minY > last.minY + height / 2, gap > -height / 2, gap < height * 0.8,
                      overlap > 0, similarHeight, gap < bestGap else { continue }
                bestGroup = g
                bestGap = gap
            }
            if let g = bestGroup {
                groups[g].append(index)
            } else {
                groups.append([index])
            }
        }
        return groups
    }

    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        var text = Substring(text)
        while text.last?.isWhitespace == true { text = text.dropLast() }
        return String(text)
    }

    /// "exam-" followed by "ple…": a word broken across lines.
    private static func joinsWithoutSpace(_ previous: String, _ next: String) -> Bool {
        let previous = trimmingTrailingWhitespace(previous)
        guard previous.hasSuffix("-"), previous.count >= 2,
              previous.dropLast().last?.isLetter == true,
              let first = next.first, first.isLowercase else { return false }
        return true
    }

    /// Estimated word rectangles for a line, by character position. Used when Vision returns
    /// the whole line's rectangle for every word.
    static func estimatedWordBounds(_ ranges: [NSRange], in text: String, lineBounds: CGRect) -> [CGRect] {
        let length = CGFloat(max((text as NSString).length, 1))
        return ranges.map { range in
            CGRect(x: lineBounds.minX + lineBounds.width * CGFloat(range.location) / length,
                   y: lineBounds.minY,
                   width: lineBounds.width * CGFloat(range.length) / length,
                   height: lineBounds.height)
        }
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}

import XCTest
@testable import DeepContextTranslator

final class OCRLayoutTests: XCTestCase {
    /// A line at (x, y) with words laid out at a fixed width per character (8 pt), 16 pt tall.
    private func line(_ text: String, x: CGFloat = 100, y: CGFloat, charWidth: CGFloat = 8, height: CGFloat = 16) -> OCRLine {
        let ns = text as NSString
        var words: [OCRLine.Word] = []
        let regex = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}']+")
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let r = match.range
            words.append(OCRLine.Word(range: r, bounds: CGRect(x: x + CGFloat(r.location) * charWidth, y: y,
                                                               width: CGFloat(r.length) * charWidth, height: height)))
        }
        return OCRLine(text: text, bounds: CGRect(x: x, y: y, width: CGFloat(ns.length) * charWidth, height: height),
                       words: words)
    }

    private func selected(_ reading: OCRReading?) -> String? {
        reading.map { ($0.around.text as NSString).substring(with: $0.around.selection) }
    }

    func testWordUnderPointer() {
        let lines = [line("She turned the job offer down", y: 100)]
        // "down" starts at character 25 → x = 100 + 25 * 8 = 300.
        let reading = OCRLayout.reading(at: CGPoint(x: 305, y: 108), lines: lines)
        XCTAssertEqual(selected(reading), "down")
        XCTAssertEqual(reading?.bounds, CGRect(x: 300, y: 100, width: 32, height: 16))
    }

    func testNearestWordInGapPrefersOwnLine() {
        let lines = [line("first line of text", y: 100), line("second line here", y: 120)]
        // In the space between "second" (ends x=148) and "line" (starts x=156), on the second line.
        XCTAssertEqual(selected(OCRLayout.reading(at: CGPoint(x: 150, y: 128), lines: lines)), "second")
    }

    func testNothingNearPointer() {
        let lines = [line("far away", y: 100)]
        XCTAssertNil(OCRLayout.reading(at: CGPoint(x: 600, y: 300), lines: lines))
    }

    func testLinesJoinIntoParagraphAndSentence() {
        let lines = [
            line("She turned the job offer", y: 100),
            line("down because the pay was", y: 119),
            line("too low. Then she left.", y: 138),
        ]
        let page = OCRLayout.page(from: lines)
        XCTAssertEqual(page.text, "She turned the job offer down because the pay was too low. Then she left.")

        let reading = OCRLayout.reading(at: CGPoint(x: 110, y: 125), lines: lines)!
        XCTAssertEqual(selected(reading), "down")
        let context = ContextExtractor.context(in: reading.around)
        XCTAssertEqual(context.sentence, "She turned the job offer down because the pay was too low.")
    }

    func testParagraphGapSplitsParagraphs() {
        let lines = [
            line("First paragraph ends here.", y: 100),
            line("Second paragraph starts.", y: 140),
        ]
        XCTAssertEqual(OCRLayout.page(from: lines).text, "First paragraph ends here.\nSecond paragraph starts.")
    }

    func testColumnsStayApart() {
        // Two columns side by side, given in Vision's row-by-row order.
        let lines = [
            line("left one", x: 100, y: 100), line("right one", x: 400, y: 100),
            line("left two", x: 100, y: 119), line("right two", x: 400, y: 119),
        ]
        XCTAssertEqual(OCRLayout.page(from: lines).text, "left one left two\nright one right two")
    }

    func testDifferentHeightsDontJoin() {
        let lines = [
            line("A Big Headline", y: 100, charWidth: 16, height: 32),
            line("body text below it", y: 136),
        ]
        XCTAssertEqual(OCRLayout.page(from: lines).text, "A Big Headline\nbody text below it")
    }

    func testHyphenatedWordIsRejoined() {
        let lines = [line("a simple exam-", y: 100), line("ple of text", y: 119)]
        XCTAssertEqual(OCRLayout.page(from: lines).text, "a simple example of text")
        // Pointer on "exam-" picks the whole word.
        XCTAssertEqual(selected(OCRLayout.reading(at: CGPoint(x: 100 + 10 * 8, y: 108), lines: lines)), "example")
    }

    func testCapitalAfterHyphenKeepsHyphen() {
        let lines = [line("the Franco-", y: 100), line("Prussian war", y: 119)]
        XCTAssertEqual(OCRLayout.page(from: lines).text, "the Franco- Prussian war")
    }

    func testLocateServicesTextAcrossLineBreak() {
        let lines = [
            line("She turned the job offer", y: 100),
            line("down because the pay was", y: 119),
        ]
        let reading = OCRLayout.locate("offer down", near: CGPoint(x: 150, y: 110), lines: lines)
        XCTAssertEqual(selected(reading), "offer down")
        XCTAssertEqual(reading?.bounds, CGRect(x: 100, y: 100, width: 24 * 8, height: 35))
    }

    func testLocatePicksOccurrenceNearPointer() {
        let lines = [
            line("the word here.", y: 100),
            line("Other text.", y: 300),
            line("The word again.", y: 500),
        ]
        let reading = OCRLayout.locate("word", near: CGPoint(x: 120, y: 505), lines: lines)!
        XCTAssertEqual(reading.bounds.minY, 500)
    }

    func testLocateMissing() {
        XCTAssertNil(OCRLayout.locate("missing", near: .zero, lines: [line("nothing here", y: 0)]))
    }

    func testCaptureRegionClampedToDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertEqual(ScreenOCR.region(around: CGPoint(x: 720, y: 450), in: display),
                       CGRect(x: 270, y: 250, width: 900, height: 400))
        XCTAssertEqual(ScreenOCR.region(around: CGPoint(x: 10, y: 890), in: display),
                       CGRect(x: 0, y: 500, width: 900, height: 400))
        // A second display to the left of the main one has negative coordinates.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(ScreenOCR.region(around: CGPoint(x: -5, y: 5), in: left),
                       CGRect(x: -900, y: 0, width: 900, height: 400))
    }

    func testEstimatedWordBounds() {
        let rects = OCRLayout.estimatedWordBounds([NSRange(location: 4, length: 4)], in: "the word",
                                                  lineBounds: CGRect(x: 0, y: 0, width: 80, height: 10))
        XCTAssertEqual(rects, [CGRect(x: 40, y: 0, width: 40, height: 10)])
    }
}

/// Runs the real Vision recognition on text drawn into an image (no screen capture needed).
final class ScreenOCRRecognitionTests: XCTestCase {
    /// A 900×400 pt "screen" at 2×, with a paragraph broken over lines, a headline and a side column.
    private func renderPage() -> CGImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1800, pixelsHigh: 800, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 900, height: 400)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 900, height: 400).fill()
        func draw(_ s: String, _ x: CGFloat, _ top: CGFloat, _ font: NSFont) {
            (s as NSString).draw(at: NSPoint(x: x, y: 400 - top - font.ascender + font.descender),
                                 withAttributes: [.font: font, .foregroundColor: NSColor.black])
        }
        let body = NSFont(name: "Georgia", size: 15) ?? .systemFont(ofSize: 15)
        draw("Market Report", 30, 15, .boldSystemFont(ofSize: 28))
        let lines = ["She turned the job offer down because the pay was too",
                     "low. Analysts say the bank will table the motion at",
                     "next week's meeting, which could run late into the eve-",
                     "ning if the board can't agree."]
        for (i, line) in lines.enumerated() { draw(line, 30, 70 + CGFloat(i) * 22, body) }
        draw("A second paragraph follows here, after a gap.", 30, 190, body)
        draw("Sidebar: unrelated column", 500, 70, body)
        draw("text sits on the right.", 500, 92, body)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    func testRecognisesWordUnderPointerWithSentence() throws {
        let region = CGRect(x: 0, y: 0, width: 900, height: 400)
        let image = renderPage()
        let all = try XCTUnwrap(ScreenOCR.recognizeLines(in: image, region: region, wordsNear: CGPoint(x: 0, y: -999)))
        let first = try XCTUnwrap(all.first { $0.text.hasPrefix("She turned") })

        // Point at "down" on the first body line: about 26 characters in.
        let near = CGPoint(x: first.bounds.midX, y: first.bounds.midY)
        let lines = try XCTUnwrap(ScreenOCR.recognizeLines(in: image, region: region, wordsNear: near))
        let line = try XCTUnwrap(lines.first { $0.text == first.text })
        let down = try XCTUnwrap(line.words.first { (line.text as NSString).substring(with: $0.range) == "down" })
        let reading = try XCTUnwrap(OCRLayout.reading(at: CGPoint(x: down.bounds.midX, y: down.bounds.midY), lines: lines))

        XCTAssertEqual((reading.around.text as NSString).substring(with: reading.around.selection), "down")
        let context = ContextExtractor.context(in: reading.around)
        XCTAssertEqual(context.sentence, "She turned the job offer down because the pay was too low.")
        XCTAssertTrue(reading.around.text.contains("evening"), reading.around.text)
        XCTAssertFalse(context.sentence?.contains("Sidebar") ?? true)
        print("OCR page:\n\(reading.around.text)")
    }
}

/// When the Accessibility API's "nearest text" counts as text under the pointer.
final class PointerNearnessTests: XCTestCase {
    func testOnOrBesideTheLine() {
        let line = CGRect(x: 100, y: 100, width: 300, height: 18)
        XCTAssertTrue(AXReader.isNear(CGPoint(x: 150, y: 109), line))
        XCTAssertTrue(AXReader.isNear(CGPoint(x: 420, y: 109), line), "just past the line's end")
        XCTAssertFalse(AXReader.isNear(CGPoint(x: 150, y: 160), line), "well below the line")
        XCTAssertFalse(AXReader.isNear(CGPoint(x: 700, y: 109), line), "far to the right, e.g. an image beside it")
    }

    func testTallRectangleDoesNotStretchTheAllowance() {
        // WebKit reports an image's line as 2 pt wide and as tall as the image.
        let imageLine = CGRect(x: 882, y: 202, width: 2, height: 473)
        XCTAssertFalse(AXReader.isNear(CGPoint(x: 1332, y: 439), imageLine))
    }
}

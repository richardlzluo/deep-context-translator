import XCTest
@testable import DeepContextTranslator

final class ContextExtractorTests: XCTestCase {
    private func around(_ text: String, selecting word: String) -> TextAroundSelection {
        let range = (text as NSString).range(of: word)
        precondition(range.location != NSNotFound, "\(word) not in text")
        return TextAroundSelection(text: text, selection: range)
    }

    func testSentenceAroundWord() {
        let text = "It was late. She turned the job offer down because the pay was low. Then she left."
        let context = ContextExtractor.context(in: around(text, selecting: "offer"))
        XCTAssertEqual(context.sentence, "She turned the job offer down because the pay was low.")
    }

    func testSentenceIsNilWhenSelectionIsTheSentence() {
        let text = "It was late. She turned the job offer down. Then she left."
        let context = ContextExtractor.context(in: around(text, selecting: "She turned the job offer down."))
        XCTAssertNil(context.sentence)
    }

    func testNearbyIsAboutHundredCharactersEachSideAndKeepsWholeWords() {
        let filler = String(repeating: "alpha beta gamma delta ", count: 20)
        let text = filler + "TARGET" + " " + filler
        let context = ContextExtractor.context(in: around(text, selecting: "TARGET"))
        let nearby = try! XCTUnwrap(context.nearby)
        XCTAssertTrue(nearby.contains("TARGET"))
        XCTAssertLessThanOrEqual(nearby.count, 2 * ContextExtractor.nearbyRadius + "TARGET".count)
        XCTAssertGreaterThan(nearby.count, ContextExtractor.nearbyRadius)
        let words = Set(["alpha", "beta", "gamma", "delta", "TARGET"])
        for word in nearby.split(separator: " ") {
            XCTAssertTrue(words.contains(String(word)), "Cut word: \(word)")
        }
    }

    func testBroaderUsesWholeParagraphsWithinLimit() {
        let paragraph = String(repeating: "Some words in a paragraph. ", count: 20) // 540 characters
        let paragraphs = (0..<20).map { $0 == 10 ? paragraph + "TARGET here." : paragraph }
        let text = paragraphs.joined(separator: "\n")
        let context = ContextExtractor.context(in: around(text, selecting: "TARGET"))
        let broader = try! XCTUnwrap(context.broader)
        XCTAssertTrue(broader.contains("TARGET"))
        XCTAssertLessThanOrEqual(broader.utf16.count, ContextExtractor.broaderLimit)
        // Whole paragraphs: it starts and ends on a paragraph edge.
        XCTAssertTrue(broader.hasPrefix("Some words"))
        XCTAssertTrue(broader.hasSuffix("paragraph.") || broader.hasSuffix("TARGET here."))
    }

    func testBroaderInsideOneHugeParagraph() {
        let filler = String(repeating: "word ", count: 2000)
        let text = filler + "TARGET " + filler
        let context = ContextExtractor.context(in: around(text, selecting: "TARGET"))
        let broader = try! XCTUnwrap(context.broader)
        XCTAssertTrue(broader.contains("TARGET"))
        XCTAssertLessThanOrEqual(broader.utf16.count, ContextExtractor.broaderLimit)
    }

    func testShortTextGivesNoRedundantBroaderContext() {
        let text = "She turned the offer down."
        let context = ContextExtractor.context(in: around(text, selecting: "offer"))
        XCTAssertEqual(context.sentence, text)
        XCTAssertNil(context.broader)
    }

    func testWholeTextSelectedGivesNoContext() {
        let text = "Hello world"
        let context = ContextExtractor.context(in: around(text, selecting: text))
        XCTAssertEqual(context, ContextExtractor.Context())
    }

    func testEmojiAtTheEdgesDoesNotCrash() {
        let text = String(repeating: "😀", count: 300) + " TARGET " + String(repeating: "😀", count: 300)
        let context = ContextExtractor.context(in: around(text, selecting: "TARGET"))
        XCTAssertNotNil(context.nearby)
    }

    func testImagePlaceholdersAreRemoved() {
        let text = "\u{FFFC}\nFirst paragraph here.\nShe turned the offer down. Then left.\n\u{FFFC} Footer text."
        let context = ContextExtractor.context(in: around(text, selecting: "offer"))
        XCTAssertFalse((context.broader ?? "").contains("\u{FFFC}"))
        XCTAssertFalse((context.nearby ?? "").contains("\u{FFFC}"))
    }

    func testGluedParagraphsFromChromeAreSplit() {
        let text = "Canada is spending more than ever. Whether Canadians get more care for their money is another question.A new report projects record spending.For the first time, U.S. data agree."
        let context = ContextExtractor.context(in: around(text, selecting: "money"))
        XCTAssertEqual(context.sentence, "Whether Canadians get more care for their money is another question.")
        XCTAssertTrue(context.nearby?.contains("question.\nA new") ?? false)
    }

    func testAbbreviationsAreNotSplit() {
        let source = around("Made in the U.S.A today, e.g.Paris stays.", selecting: "today")
        XCTAssertEqual(ContextExtractor.separatingGluedSentences(source), source)
    }

    // MARK: - locate

    func testLocateAcceptsMatchingSelectionWithDifferentWhitespace() {
        let source = TextAroundSelection(text: "one two\n three four", selection: NSRange(location: 4, length: 10)) // "two\n three"
        XCTAssertEqual(ContextExtractor.locate("two three", in: source), source)
    }

    func testLocatePicksNearestOccurrence() {
        let text = "run here. run there. run everywhere."
        let source = TextAroundSelection(text: text, selection: NSRange(location: 20, length: 3)) // " ru"
        let located = try! XCTUnwrap(ContextExtractor.locate("run", in: source))
        XCTAssertEqual(located.selection, NSRange(location: 21, length: 3))
    }

    func testLocateRejectsTextThatIsNotThere() {
        let source = TextAroundSelection(text: "nothing to see", selection: NSRange(location: 0, length: 7))
        XCTAssertNil(ContextExtractor.locate("elsewhere", in: source))
    }
}

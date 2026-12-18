import XCTest
@testable import DeepContextTranslator

final class HoldKeyStateMachineTests: XCTestCase {
    // Flag values as macOS reports them: generic bit | device bit (| 0x100, always set).
    private let base: UInt64 = 0x100
    private let rightOptionDown: UInt64 = 0x0008_0000 | 0x40 | 0x100
    private let bothOptionsDown: UInt64 = 0x0008_0000 | 0x40 | 0x20 | 0x100
    private let rightOptionAndCommand: UInt64 = 0x0008_0000 | 0x40 | 0x0010_0000 | 0x08 | 0x100
    private let commandDown: UInt64 = 0x0010_0000 | 0x08 | 0x100
    private let capsLock: UInt64 = 0x0001_0000

    private func pressRightOption(_ m: inout HoldKeyStateMachine, extra: UInt64 = 0) -> HoldKeyStateMachine.Action {
        m.handle(.flagsChanged(keyCode: 61, flags: rightOptionDown | extra))
    }

    private func releaseRightOption(_ m: inout HoldKeyStateMachine) -> HoldKeyStateMachine.Action {
        m.handle(.flagsChanged(keyCode: 61, flags: base))
    }

    func testHoldFiresAfterTimer() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        XCTAssertEqual(pressRightOption(&m), .startTimer(generation: 1))
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .fire)
        XCTAssertEqual(m.state, .spent)
        XCTAssertEqual(releaseRightOption(&m), .none)
        XCTAssertEqual(m.state, .idle)
    }

    func testFiresOnlyOncePerHold() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .fire)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
    }

    func testEarlyReleaseCancels() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        XCTAssertEqual(releaseRightOption(&m), .cancel)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
    }

    func testOtherKeyCancelsAndStaysCancelledUntilRelease() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        XCTAssertEqual(m.handle(.keyDown), .cancel)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
        // Still holding: no re-arm.
        XCTAssertEqual(m.handle(.keyDown), .none)
        _ = releaseRightOption(&m)
        XCTAssertEqual(pressRightOption(&m), .startTimer(generation: 2))
    }

    func testClickCancels() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        XCTAssertEqual(m.handle(.mouseDown), .cancel)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
    }

    func testAnotherModifierWhileHoldingCancels() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 55, flags: rightOptionAndCommand)), .cancel)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
    }

    func testOtherOptionKeyWhileHoldingCancels() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 58, flags: bothOptionsDown)), .cancel)
    }

    func testDoesNotArmWhenAnotherModifierIsAlreadyHeld() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 55, flags: commandDown)), .none)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 61, flags: rightOptionAndCommand)), .none)
        XCTAssertEqual(m.state, .idle)
    }

    func testLeftOptionDoesNotTriggerRightOption() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        let leftOptionDown: UInt64 = 0x0008_0000 | 0x20 | 0x100
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 58, flags: leftOptionDown)), .none)
        XCTAssertEqual(m.state, .idle)
    }

    func testCapsLockIsIgnored() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        XCTAssertEqual(pressRightOption(&m, extra: capsLock), .startTimer(generation: 1))
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .fire)
    }

    func testStaleTimerFromEarlierPressIsIgnored() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        _ = releaseRightOption(&m)
        XCTAssertEqual(pressRightOption(&m), .startTimer(generation: 2))
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
        XCTAssertEqual(m.handle(.timerFired(generation: 2)), .fire)
    }

    func testOtherHoldKeys() {
        var m = HoldKeyStateMachine(holdKey: .leftCommand)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 55, flags: commandDown)), .startTimer(generation: 1))
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .fire)
    }

    // MARK: Either ⌥

    private let leftOptionOnly: UInt64 = 0x0008_0000 | 0x20 | 0x100

    func testEitherOptionFiresWithLeft() {
        var m = HoldKeyStateMachine(holdKey: .eitherOption)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 58, flags: leftOptionOnly)), .startTimer(generation: 1))
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .fire)
    }

    func testEitherOptionFiresWithRight() {
        var m = HoldKeyStateMachine(holdKey: .eitherOption)
        XCTAssertEqual(pressRightOption(&m), .startTimer(generation: 1))
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .fire)
        XCTAssertEqual(releaseRightOption(&m), .none)
        XCTAssertEqual(m.state, .idle)
    }

    func testEitherOptionPressingTheOtherOptionCancels() {
        var m = HoldKeyStateMachine(holdKey: .eitherOption)
        _ = m.handle(.flagsChanged(keyCode: 58, flags: leftOptionOnly))
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 61, flags: bothOptionsDown)), .cancel)
        // Letting go of the first ⌥ while still holding the second doesn't start a new gesture.
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 58, flags: rightOptionDown)), .none)
        XCTAssertEqual(m.state, .idle)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
    }

    func testEitherOptionReleaseBeforeTimeCancels() {
        var m = HoldKeyStateMachine(holdKey: .eitherOption)
        _ = m.handle(.flagsChanged(keyCode: 58, flags: leftOptionOnly))
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 58, flags: base)), .cancel)
    }

    func testEitherOptionIgnoresCommandOption() {
        var m = HoldKeyStateMachine(holdKey: .eitherOption)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 55, flags: commandDown)), .none)
        XCTAssertEqual(m.handle(.flagsChanged(keyCode: 61, flags: rightOptionAndCommand)), .none)
    }

    func testResetReturnsToIdle() {
        var m = HoldKeyStateMachine(holdKey: .rightOption)
        _ = pressRightOption(&m)
        m.reset()
        XCTAssertEqual(m.state, .idle)
        XCTAssertEqual(m.handle(.timerFired(generation: 1)), .none)
    }
}

final class SelectionTrimmingTests: XCTestCase {
    func testTrimsTrailingSpaceAndNewline() {
        let source = TextAroundSelection(text: "She turned it down \nlater.", selection: NSRange(location: 14, length: 6))
        let trimmed = ContextExtractor.trimmingSelectionWhitespace(source)
        XCTAssertEqual(trimmed?.selection, NSRange(location: 14, length: 4))
    }

    func testTrimsLeadingSpace() {
        let source = TextAroundSelection(text: "turn  down", selection: NSRange(location: 4, length: 6))
        XCTAssertEqual(ContextExtractor.trimmingSelectionWhitespace(source)?.selection, NSRange(location: 6, length: 4))
    }

    func testWhitespaceOnlyIsNil() {
        let source = TextAroundSelection(text: "a   b", selection: NSRange(location: 1, length: 3))
        XCTAssertNil(ContextExtractor.trimmingSelectionWhitespace(source))
    }
}

final class WordUnderPointerTests: XCTestCase {
    private let text = "She turned the job offer down because the pay was too low."

    private func word(at index: Int, in text: String? = nil) -> String? {
        let t = text ?? self.text
        return ContextExtractor.wordRange(nearest: index, in: t).map { (t as NSString).substring(with: $0) }
    }

    func testIndexInsideWord() {
        XCTAssertEqual(word(at: 26), "down")   // "d|own"
        XCTAssertEqual(word(at: 25), "down")   // first letter
    }

    func testIndexJustAfterWordPicksThatWord() {
        // Pointer on the right half of the last letter reports the position after the word.
        XCTAssertEqual(word(at: 29), "down")
    }

    func testIndexOnSpaceBetweenWordsPrefersLeft() {
        let t = "turn  down"  // two spaces; index 5 is equally close to both
        XCTAssertEqual(word(at: 5, in: t), "turn")
    }

    func testIndexOnPunctuationPicksNearestWord() {
        XCTAssertEqual(word(at: (text as NSString).length - 1), "low")  // the full stop
    }

    func testIndexPastEndClamps() {
        XCTAssertEqual(word(at: 10_000), "low")
    }

    func testNoWordsReturnsNil() {
        XCTAssertNil(word(at: 2, in: "  ...  "))
        XCTAssertNil(word(at: 0, in: ""))
    }

    func testSkipsImagePlaceholders() {
        let t = "Read this \u{FFFC} now"
        XCTAssertEqual(word(at: 10, in: t), "this")
        XCTAssertNil(word(at: 0, in: "\u{FFFC}"))
    }

    func testTooFarAwayReturnsNil() {
        let t = "word" + String(repeating: " ", count: 100)
        XCTAssertNil(word(at: 90, in: t))
    }

    func testLongDocumentOnlyTokenizesNearby() {
        let filler = String(repeating: "Lorem ipsum dolor sit amet. ", count: 500)
        let t = filler + "She turned it down." + filler
        let index = (filler as NSString).length + 14  // inside "down"
        XCTAssertEqual(word(at: index, in: t), "down")
    }
}

import XCTest
@testable import DeepContextTranslator

/// Parsing Google Cloud Vision's `fullTextAnnotation` into lines (response shape from the
/// images:annotate reference: pages → blocks → paragraphs → words → symbols).
final class GoogleVisionOCRTests: XCTestCase {
    /// A word at pixel x…x+w, y…y+20, with an optional break after its last symbol.
    /// Zero coordinates are omitted, as Google does.
    private func word(_ text: String, x: Int, y: Int, w: Int, break kind: String? = "SPACE") -> String {
        func vertex(_ vx: Int, _ vy: Int) -> String {
            var parts: [String] = []
            if vx != 0 { parts.append("\"x\": \(vx)") }
            if vy != 0 { parts.append("\"y\": \(vy)") }
            return "{\(parts.joined(separator: ", "))}"
        }
        let chars = Array(text)
        let symbols = chars.enumerated().map { i, c -> String in
            let isLast = i == chars.count - 1
            let prop = isLast && kind != nil ? ", \"property\": {\"detectedBreak\": {\"type\": \"\(kind!)\"}}" : ""
            return "{\"text\": \"\(c)\"\(prop)}"
        }
        return """
        {"boundingBox": {"vertices": [\(vertex(x, y)), \(vertex(x + w, y)), \(vertex(x + w, y + 20)), \(vertex(x, y + 20))]},
         "symbols": [\(symbols.joined(separator: ", "))]}
        """
    }

    private func response(_ paragraphs: [[String]]) -> Data {
        let paras = paragraphs.map { "{\"words\": [\($0.joined(separator: ", "))]}" }.joined(separator: ", ")
        return Data("""
        {"responses": [{"fullTextAnnotation": {"pages": [{"blocks": [{"paragraphs": [\(paras)]}]}], "text": "…"}}]}
        """.utf8)
    }

    // A 1800×800 px image of a 900×400 pt region at (100, 50): pixels map to half-size points.
    private let size = CGSize(width: 1800, height: 800)
    private let region = CGRect(x: 100, y: 50, width: 900, height: 400)

    func testWordsBecomeLinesWithScreenRectangles() throws {
        let data = response([[
            word("She", x: 0, y: 0, w: 60),
            word("turned", x: 70, y: 0, w: 120, break: nil),
            word(",", x: 190, y: 0, w: 10, break: "EOL_SURE_SPACE"),
            word("it", x: 0, y: 40, w: 30),
            word("down", x: 40, y: 40, w: 80, break: "LINE_BREAK"),
        ]])
        let lines = try GoogleVisionOCR.lines(from: data, imageSize: size, region: region)
        XCTAssertEqual(lines.map(\.text), ["She turned,", "it down"])
        // Punctuation isn't a pointable word.
        XCTAssertEqual(lines[0].words.count, 2)
        // Pixel (0,0)-(60,20) → points (100,50) 30×10.
        XCTAssertEqual(lines[0].words[0].bounds, CGRect(x: 100, y: 50, width: 30, height: 10))
        XCTAssertEqual(lines[1].words[1].range, NSRange(location: 3, length: 4))
        XCTAssertEqual(lines[1].bounds, CGRect(x: 100, y: 70, width: 60, height: 10))
    }

    func testEndOfLineHyphenIsRestoredForRejoining() throws {
        let data = response([[
            word("an", x: 0, y: 0, w: 40),
            word("exam", x: 50, y: 0, w: 80, break: "HYPHEN"),
            word("ple", x: 0, y: 30, w: 60, break: "LINE_BREAK"),
        ]])
        let lines = try GoogleVisionOCR.lines(from: data, imageSize: size, region: region)
        XCTAssertEqual(lines.map(\.text), ["an exam-", "ple"])
        XCTAssertEqual(OCRLayout.page(from: lines).text, "an example")
    }

    func testParagraphsEndLinesAndFeedTheLayout() throws {
        let data = response([
            [word("Big", x: 0, y: 0, w: 60), word("Title", x: 70, y: 0, w: 100, break: nil)],
            [word("Body", x: 0, y: 200, w: 80), word("text", x: 90, y: 200, w: 70, break: nil)],
        ])
        let lines = try GoogleVisionOCR.lines(from: data, imageSize: size, region: region)
        XCTAssertEqual(lines.map(\.text), ["Big Title", "Body text"])
        // Pointer on "text": pixel x 90…160 → points 145…180, y 200…220 → 150…160.
        let reading = try XCTUnwrap(OCRLayout.reading(at: CGPoint(x: 160, y: 155), lines: lines))
        XCTAssertEqual((reading.around.text as NSString).substring(with: reading.around.selection), "text")
    }

    func testPerImageErrorIsThrown() {
        let data = Data(#"{"responses": [{"error": {"code": 7, "message": "Cloud Vision API has not been used in project 123"}}]}"#.utf8)
        XCTAssertThrowsError(try GoogleVisionOCR.lines(from: data, imageSize: size, region: region)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Cloud Vision API has not been used"))
        }
        XCTAssertEqual(GoogleVisionOCR.errorMessage(in: data), "Cloud Vision API has not been used in project 123")
    }

    func testNoTextGivesNoLines() throws {
        let lines = try GoogleVisionOCR.lines(from: Data(#"{"responses": [{}]}"#.utf8), imageSize: size, region: region)
        XCTAssertTrue(lines.isEmpty)
    }

    func testJPEGKeepsSizeUnderLimit() throws {
        let context = CGContext(data: nil, width: 1800, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let (data, size) = try XCTUnwrap(ScreenOCR.jpeg(of: context.makeImage()!))
        XCTAssertEqual(size, CGSize(width: 1800, height: 800))
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8], "JPEG magic number")
        let (_, scaled) = try XCTUnwrap(ScreenOCR.jpeg(of: context.makeImage()!, maxSide: 900))
        XCTAssertEqual(scaled, CGSize(width: 900, height: 400))
    }
}

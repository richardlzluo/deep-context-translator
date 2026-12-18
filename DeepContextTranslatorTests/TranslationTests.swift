import ImageIO
import XCTest
@testable import DeepContextTranslator

final class TranslationTests: XCTestCase {
    func testSchemaRequiresEveryFieldInStreamingOrder() throws {
        let plain = AnthropicClient.schema(withSelectedText: false)
        let properties = try XCTUnwrap(plain["properties"])
        let required = try XCTUnwrap(plain["required"]?.arrayValue).compactMap(\.stringValue)
        XCTAssertEqual(required, properties.keys)
        // The panel streams fields in this order: translation first, explanation last.
        XCTAssertEqual(properties.keys, ["translation", "ipa", "webster", "sentence_translation",
                                         "phrases", "structure", "explanation"])
        XCTAssertEqual(plain["additionalProperties"], false)

        let ocr = AnthropicClient.schema(withSelectedText: true)
        XCTAssertEqual(ocr["properties"]?.keys.first, "selected_text")
        // The schema must serialise to valid JSON, keeping its key order.
        let text = ocr.serialized()
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(text.utf8)))
        let selected = try XCTUnwrap(text.range(of: "\"selected_text\":"))
        let explanation = try XCTUnwrap(text.range(of: "\"explanation\":"))
        XCTAssertLessThan(selected.lowerBound, explanation.lowerBound)
    }

    func testRequestUsesHaikuStreaming() throws {
        let messages = PromptBuilder.Messages(system: "s", user: "u \"quoted\"\nline")
        let body = AnthropicClient.requestBody(for: messages)
        XCTAssertEqual(body["model"], "claude-haiku-5-5")
        XCTAssertNil(body["speed"])
        XCTAssertEqual(body["stream"], true)
        XCTAssertNil(body["fallbacks"])
        XCTAssertNotNil(body["output_config"]?["format"])
        let decoded = try JSONSerialization.jsonObject(with: Data(body.serialized().utf8)) as! [String: Any]
        let content = ((decoded["messages"] as! [[String: Any]])[0]["content"] as! [[String: Any]])
        XCTAssertEqual(content[0]["text"] as? String, "u \"quoted\"\nline")

        // Retrying without a schema.
        let fallback = AnthropicClient.requestBody(for: messages, options: .init(structured: false))
        XCTAssertNil(fallback["output_config"]?["format"])
    }

    func testOpusRequestAsksForServerSideFallback() {
        let messages = PromptBuilder.Messages(system: "s", user: "u")
        let body = AnthropicClient.requestBody(for: messages, model: .opus)
        XCTAssertEqual(body["model"], "claude-opus-5-5")
        XCTAssertNil(body["speed"])
        XCTAssertEqual(body["fallbacks"], "default")
        XCTAssertEqual(body["output_config"]?["effort"], "low")
    }

    func testPartialJSONClosesAnUnfinishedStringValue() {
        XCTAssertEqual(PartialJSON.complete(#"{"translation": "Hel"#), #"{"translation": "Hel"}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"translation": ""#), #"{"translation": ""}"#)
        XCTAssertEqual(PartialJSON.complete("{"), "{}")
        XCTAssertNil(PartialJSON.complete("no json yet"))
    }

    func testPartialJSONDropsAnUnfinishedKeyOrLiteral() {
        XCTAssertEqual(PartialJSON.complete(#"{"translation": "Hi", "ip"#), #"{"translation": "Hi"}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"translation": "Hi", "ipa":"#), #"{"translation": "Hi"}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"translation": "Hi", "ipa": nu"#), #"{"translation": "Hi"}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"a": null, "b": "x"#), #"{"a": null, "b": "x"}"#)
    }

    func testPartialJSONHandlesNestingAndEscapes() {
        XCTAssertEqual(PartialJSON.complete(#"{"phrases": [{"phrase": "turn do"#), #"{"phrases": [{"phrase": "turn do"}]}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"phrases": ["#), #"{"phrases": []}"#)
        // An escape cut in half is left out rather than producing invalid JSON.
        XCTAssertEqual(PartialJSON.complete(#"{"t": "a\"#), #"{"t": "a"}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"t": "a\u00"#), #"{"t": "a"}"#)
        XCTAssertEqual(PartialJSON.complete(#"{"t": "say \"hi\" to"#), #"{"t": "say \"hi\" to"}"#)
        // Brackets inside strings don't count.
        XCTAssertEqual(PartialJSON.complete(#"{"t": "a } ] {"#), #"{"t": "a } ] {"}"#)
        // A complete document is returned as is, ignoring anything after it.
        XCTAssertEqual(PartialJSON.complete(#"{"t": "x"} trailing"#), #"{"t": "x"}"#)
    }

    func testEveryPrefixOfAnAnswerParsesOrIsNil() {
        let answer = #"{"translation": "拒绝", "ipa": "/ˈtɝn ˈdaʊn/", "webster": "\\ˈtərn ˈdau̇n\\", "sentence_translation": null, "phrases": [{"phrase": "turn down", "meaning": "refuse", "usage": "x"}], "structure": "S V O", "explanation": "Because \"down\" here…"}"#
        var lastTranslation = ""
        for end in answer.indices {
            let prefix = String(answer[..<end])
            if let json = PartialJSON.complete(prefix) {
                XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(json.utf8)), "prefix: \(prefix)")
            }
            if let partial = TranslationResult.parsePartial(prefix) {
                XCTAssertTrue(partial.translation.hasPrefix(lastTranslation))
                lastTranslation = partial.translation
            }
        }
        let full = TranslationResult.parse(answer)
        XCTAssertEqual(full.ipa, "/ˈtɝn ˈdaʊn/")
        XCTAssertEqual(full.webster, #"\ˈtərn ˈdau̇n\"#)
        XCTAssertEqual(full.phrases.first?.phrase, "turn down")
    }

    func testSSEAccumulatorCollectsTextAndSkipsThinking() throws {
        var stream = SSEAccumulator()
        let lines = [
            "event: message_start",
            #"data: {"type":"message_start","message":{"model":"claude-opus-5-5","usage":{"input_tokens":120,"speed":"fast"}}}"#,
            "",
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}"#,
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"{\"translation\": \"Hel"}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"lo\"}"}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":42}}"#,
            #"data: {"type":"message_stop"}"#,
        ]
        var grew = 0
        for line in lines where try stream.consume(line: line) { grew += 1 }
        XCTAssertEqual(grew, 2)
        XCTAssertEqual(stream.text, #"{"translation": "Hello"}"#)
        XCTAssertEqual(stream.model, "claude-opus-5-5")
        XCTAssertEqual(stream.speed, "fast")
        XCTAssertEqual(stream.stopReason, "end_turn")
        XCTAssertEqual(stream.inputTokens, 120)
        XCTAssertEqual(stream.outputTokens, 42)
    }

    func testSSEOverloadedErrorIsBusy() {
        var stream = SSEAccumulator()
        XCTAssertThrowsError(try stream.consume(line: #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)) { error in
            guard case TranslationError.busy = error else { return XCTFail("expected .busy, got \(error)") }
        }
    }

    func testParsesSelectedTextFromOCRAnswer() {
        let result = TranslationResult.parse("""
        {"selected_text": "Serendipity", "translation": "机缘巧合", "sentence_translation": null,
         "structure": null, "phrases": [], "explanation": "A happy accident."}
        """)
        XCTAssertEqual(result.selectedText, "Serendipity")
        XCTAssertEqual(result.translation, "机缘巧合")
        XCTAssertNil(result.sentenceTranslation)
    }

    func testNothingAtThePointerKeepsEmptySelectedText() {
        let result = TranslationResult.parse("""
        {"selected_text": "", "translation": "", "sentence_translation": null, "structure": null, "phrases": [], "explanation": ""}
        """)
        XCTAssertEqual(result.selectedText, "")
        XCTAssertEqual(result.translation, "")
    }

    func testPlainAnswerHasNoSelectedText() {
        let result = TranslationResult.parse(#"{"translation": "拒绝", "phrases": [], "explanation": "x"}"#)
        XCTAssertNil(result.selectedText)
        XCTAssertEqual(result.translation, "拒绝")
    }

    func testScreenshotPromptAttachesImageAndUsesOnDeviceTextAsHint() {
        var target = TextTarget(text: "Serendlpity", source: .ocr)
        target.sentence = "Serendlpity is a happy accident."
        target.screenshotPNG = Data([1, 2, 3])
        let messages = PromptBuilder.messages(for: target, targetLanguage: "Chinese (Simplified)")
        XCTAssertEqual(messages.imagePNG, Data([1, 2, 3]))
        XCTAssertTrue(messages.system.contains("\"selected_text\""))
        XCTAssertTrue(messages.system.contains("red ring"))
        XCTAssertTrue(messages.user.contains("may be wrong): \"Serendlpity\""))

        let plain = PromptBuilder.messages(for: TextTarget(text: "down", source: .services), targetLanguage: "French")
        XCTAssertNil(plain.imagePNG)
        XCTAssertFalse(plain.system.contains("selected_text"))
    }

    func testMarkedScreenshotIsScaledPNG() throws {
        // A 1800×800 px capture of a 900×400 pt region (2×) fits within 1568 px.
        let context = CGContext(data: nil, width: 1800, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1800, height: 800))
        let png = try XCTUnwrap(ScreenOCR.markedPNG(of: context.makeImage()!, region: CGRect(x: 100, y: 50, width: 900, height: 400),
                                                     pointer: CGPoint(x: 550, y: 250)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1568)
        XCTAssertEqual(image.height, 697)

        // The ring is drawn around the centre (the pointer), not on it: the centre stays white,
        // a point on the ring is red.
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let i = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
            return (data[i], data[i + 1], data[i + 2])
        }
        let cx = 784, cy = 348
        XCTAssertEqual(pixel(cx, cy).1, 255, "centre stays white")
        let ringRadius = Int(16 * 1568.0 / 900.0)
        let onRing = pixel(cx + ringRadius, cy)
        XCTAssertGreaterThan(onRing.0, 200)
        XCTAssertLessThan(onRing.1, 100)
    }
}

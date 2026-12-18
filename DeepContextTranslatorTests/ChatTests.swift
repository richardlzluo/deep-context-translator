import XCTest
@testable import DeepContextTranslator

final class ChatTests: XCTestCase {
    func testChatRequestAllowsDirectWebSearchWithoutSchema() throws {
        let messages = [PromptBuilder.chatUserMessage("Why \"hedge\"?")]
        let body = AnthropicClient.chatRequestBody(system: "s", messages: messages, model: .haiku)
        XCTAssertEqual(body["model"], "claude-haiku-5-5")
        XCTAssertEqual(body["stream"], true)
        XCTAssertNil(body["fallbacks"])
        XCTAssertNil(body["output_config"]?["format"])
        XCTAssertEqual(body["output_config"]?["effort"], "low")
        let tool = try XCTUnwrap(body["tools"]?.arrayValue?.first)
        XCTAssertEqual(tool["name"], "web_search")
        XCTAssertEqual(tool["type"], "web_search_20260318")
        XCTAssertEqual(tool["allowed_callers"], ["direct"])
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(body.serialized().utf8)))

        let opus = AnthropicClient.chatRequestBody(system: "s", messages: messages, model: .opus, webSearch: false)
        XCTAssertEqual(opus["model"], "claude-opus-5-5")
        XCTAssertEqual(opus["fallbacks"], "default")
        XCTAssertNil(opus["tools"])
    }

    /// A search answer: thinking, text, a search, its results, then cited text.
    private let searchStream = [
        #"data: {"type":"message_start","message":{"model":"claude-haiku-5-5","usage":{"input_tokens":900}}}"#,
        #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Let me check."}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig123"}}"#,
        #"data: {"type":"content_block_stop","index":0}"#,
        #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"I'll look it up."}}"#,
        #"data: {"type":"content_block_stop","index":1}"#,
        #"data: {"type":"content_block_start","index":2,"content_block":{"type":"server_tool_use","id":"srvtoolu_1","name":"web_search","input":{}}}"#,
        #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"query\":"}}"#,
        #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\"hedge etymology\"}"}}"#,
        #"data: {"type":"content_block_stop","index":2}"#,
        #"data: {"type":"content_block_start","index":3,"content_block":{"type":"web_search_tool_result","tool_use_id":"srvtoolu_1","content":[{"type":"web_search_result","url":"https://example.com/hedge","title":"Hedge","encrypted_content":"ENC","page_age":null}]}}"#,
        #"data: {"type":"content_block_stop","index":3}"#,
        #"data: {"type":"content_block_start","index":4,"content_block":{"type":"text","text":""}}"#,
        #"data: {"type":"content_block_delta","index":4,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://example.com/hedge","title":"Hedge","encrypted_index":"EI","cited_text":"A hedge is..."}}}"#,
        #"data: {"type":"content_block_delta","index":4,"delta":{"type":"text_delta","text":"A **hedge** is a fence of bushes."}}"#,
        #"data: {"type":"content_block_stop","index":4}"#,
        #"data: {"type":"content_block_start","index":5,"content_block":{"type":"text","text":""}}"#,
        #"data: {"type":"content_block_stop","index":5}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":80,"server_tool_use":{"web_search_requests":1}}}"#,
        #"data: {"type":"message_stop"}"#,
    ]

    func testAccumulatorRebuildsBlocksForTheHistory() throws {
        var stream = ContentBlockAccumulator()
        for line in searchStream { _ = try stream.consume(line: line) }
        XCTAssertEqual(stream.stopReason, "end_turn")
        XCTAssertEqual(stream.webSearchRequests, 1)
        XCTAssertEqual(stream.inputTokens, 900)
        XCTAssertEqual(stream.outputTokens, 80)

        let blocks = stream.historyBlocks
        XCTAssertEqual(blocks.count, 5, "the empty text block is dropped")
        XCTAssertEqual(blocks[0]["thinking"], "Let me check.")
        XCTAssertEqual(blocks[0]["signature"], "sig123")
        XCTAssertEqual(blocks[2]["input"]?["query"], "hedge etymology")
        XCTAssertEqual(blocks[3]["content"]?.arrayValue?.first?["encrypted_content"], "ENC")
        XCTAssertEqual(blocks[4]["citations"]?.arrayValue?.first?["encrypted_index"], "EI")
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(JSONValue.array(blocks).serialized().utf8)))
    }

    func testProgressJoinsTextAroundSearchesAndListsSources() throws {
        var stream = ContentBlockAccumulator()
        for line in searchStream { _ = try stream.consume(line: line) }
        let progress = ChatProgress(blocks: stream.blocks)
        XCTAssertEqual(progress.text, "I'll look it up.\n\nA **hedge** is a fence of bushes.")
        XCTAssertEqual(progress.sources, [ChatSource(title: "Hedge", url: URL(string: "https://example.com/hedge")!)])
        XCTAssertEqual(progress.searchCount, 1)
        XCTAssertNil(progress.searchingFor)
    }

    func testProgressShowsARunningSearch() throws {
        var stream = ContentBlockAccumulator()
        // Up to the search query, before its results arrive.
        for line in searchStream.prefix(9) { _ = try stream.consume(line: line) }
        XCTAssertEqual(ChatProgress(blocks: stream.blocks).searchingFor, "")
        for line in searchStream[9..<12] { _ = try stream.consume(line: line) }
        XCTAssertEqual(ChatProgress(blocks: stream.blocks).searchingFor, "hedge etymology")
        XCTAssertEqual(ChatProgress(blocks: stream.blocks).text, "I'll look it up.")
    }

    func testAccumulatorStreamErrorIsBusy() {
        var stream = ContentBlockAccumulator()
        XCTAssertThrowsError(try stream.consume(line: #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#)) { error in
            guard case TranslationError.busy = error else { return XCTFail("expected .busy, got \(error)") }
        }
    }

    func testChatSystemIncludesTheLookupAndTheAnswer() {
        let target = TextTarget(text: "hedge our bets",
                                sentence: "We ordered from both suppliers to hedge our bets.",
                                broaderContext: "Prices were rising. We ordered from both suppliers to hedge our bets.",
                                source: .axSelection)
        var result = TranslationResult(translation: "两头下注", sentenceTranslation: "我们向两家供应商都下了订单，以留后路。",
                                       explanation: "An idiom from gambling.")
        result.ipa = "/hɛdʒ/"
        let system = PromptBuilder.chatSystem(for: target, original: target.text, result: result,
                                              targetLanguage: "Chinese (Simplified)")
        XCTAssertTrue(system.contains("whose language is Chinese (Simplified)"))
        XCTAssertTrue(system.contains("Selected text:\n\"\"\"\nhedge our bets\n\"\"\""))
        XCTAssertTrue(system.contains("Prices were rising."))
        XCTAssertTrue(system.contains("Translation: 两头下注"))
        XCTAssertTrue(system.contains("Pronunciation: /hɛdʒ/"))
        XCTAssertTrue(system.contains("Explanation: An idiom from gambling."))
        XCTAssertTrue(system.contains("search the web"))
    }

    func testJSONValueParsingKeepsBoolsApartFromNumbers() {
        let value = JSONValue(parsing: #"{"a":true,"b":1,"c":null,"d":["x"]}"#)
        XCTAssertEqual(value?["a"], .bool(true))
        XCTAssertEqual(value?["b"], .number(1))
        XCTAssertEqual(value?["c"], .null)
        XCTAssertEqual(value?["d"], ["x"])
        XCTAssertNil(JSONValue(parsing: "{"))
    }

    @MainActor
    func testAnswerStatusFollowsProgress() {
        var answer = ChatMessage(role: .assistant, text: "", status: .waiting)
        var progress = ChatProgress()
        progress.searchingFor = "hedge"
        answer.show(progress)
        XCTAssertEqual(answer.status, .searching("hedge"))
        progress.searchingFor = nil
        progress.text = "A hedge is"
        answer.show(progress)
        XCTAssertEqual(answer.status, .streaming)
        XCTAssertEqual(answer.text, "A hedge is")
    }

    /// An open drawer only keeps the panel up against outside clicks once it's being used.
    @MainActor
    func testChatIsInUseOnceSomethingIsTypedOrAsked() {
        let model = PanelModel()
        model.isChatOpen = true
        XCTAssertFalse(model.isChatInUse)
        model.chatDraft = "  "
        XCTAssertFalse(model.isChatInUse)
        model.chatDraft = "why?"
        XCTAssertTrue(model.isChatInUse)
        model.chatDraft = ""
        model.chatMessages = [ChatMessage(role: .user, text: "why?")]
        XCTAssertTrue(model.isChatInUse)
        model.isChatOpen = false
        XCTAssertFalse(model.isChatInUse)
    }
}

import Foundation

/// A web page Claude cited in a chat answer.
struct ChatSource: Equatable, Hashable, Sendable {
    let title: String
    let url: URL
}

/// What a chat answer shows so far, worked out from its content blocks.
struct ChatProgress: Equatable, Sendable {
    /// The text blocks joined. Text before and after a search becomes separate paragraphs.
    var text = ""
    /// Pages cited in the text, in the order first cited.
    var sources: [ChatSource] = []
    /// Set while a search is running: its query, or "" while the query is still being written.
    var searchingFor: String?
    /// How many searches the answer made.
    var searchCount = 0

    init() {}

    init(blocks: [JSONValue]) {
        var finished = Set<String>()
        for block in blocks where block["type"]?.stringValue == "web_search_tool_result" {
            if let id = block["tool_use_id"]?.stringValue { finished.insert(id) }
        }
        var afterNonText = false
        for block in blocks {
            switch block["type"]?.stringValue {
            case "text":
                let piece = block["text"]?.stringValue ?? ""
                guard !piece.isEmpty else { continue }
                if afterNonText, !text.isEmpty, !text.hasSuffix("\n") { text += "\n\n" }
                afterNonText = false
                text += piece
                for citation in block["citations"]?.arrayValue ?? [] {
                    guard let link = citation["url"]?.stringValue, let url = URL(string: link),
                          !sources.contains(where: { $0.url == url }) else { continue }
                    let title = citation["title"]?.stringValue ?? ""
                    sources.append(ChatSource(title: title.isEmpty ? (url.host ?? link) : title, url: url))
                }
            case "server_tool_use":
                afterNonText = true
                guard block["name"]?.stringValue == "web_search" else { continue }
                searchCount += 1
                if let id = block["id"]?.stringValue, !finished.contains(id) {
                    searchingFor = block["input"]?["query"]?.stringValue ?? ""
                }
            case "thinking", "redacted_thinking":
                continue
            default:
                afterNonText = true
            }
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Rebuilds the response's content blocks from the Messages API's server-sent events, so the
/// answer can be sent back as conversation history. Search results carry `encrypted_content`
/// that the API needs back unchanged, so every block is kept whole, not just the text.
struct ContentBlockAccumulator {
    private var blocksByIndex: [Int: JSONValue] = [:]
    /// Tool input arrives as pieces of JSON text and is parsed when its block stops.
    private var inputJSON: [Int: String] = [:]
    private(set) var model: String?
    private(set) var stopReason: String?
    private(set) var inputTokens = 0
    private(set) var outputTokens = 0
    private(set) var webSearchRequests = 0
    private(set) var sawFallback = false

    /// The blocks in order.
    var blocks: [JSONValue] {
        blocksByIndex.keys.sorted().compactMap { blocksByIndex[$0] }
    }

    /// The blocks to send back as the assistant's turn: all but empty text and fallback markers.
    var historyBlocks: [JSONValue] {
        blocks.filter { block in
            switch block["type"]?.stringValue {
            case "fallback": return false
            case "text": return !(block["text"]?.stringValue ?? "").isEmpty
            default: return true
            }
        }
    }

    /// Reads one line of the stream. Returns true if the blocks changed in a way worth showing.
    /// Throws for an `error` event.
    mutating func consume(line: String) throws -> Bool {
        guard line.hasPrefix("data:") else { return false }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)),
              case let event = JSONValue(any: object),
              let type = event["type"]?.stringValue else { return false }
        let index = event["index"].flatMap { if case .number(let n) = $0 { Int(n) } else { nil } }

        switch type {
        case "message_start":
            model = event["message"]?["model"]?.stringValue ?? model
            if let tokens = event["message"]?["usage"]?["input_tokens"], case .number(let n) = tokens {
                inputTokens = Int(n)
            }
        case "content_block_start":
            guard let index, let block = event["content_block"] else { return false }
            if block["type"]?.stringValue == "fallback" { sawFallback = true }
            if block["type"]?.stringValue == "server_tool_use" { inputJSON[index] = "" }
            blocksByIndex[index] = block
            return true
        case "content_block_delta":
            guard let index, var block = blocksByIndex[index], let delta = event["delta"] else { return false }
            switch delta["type"]?.stringValue {
            case "text_delta":
                block.set("text", .string((block["text"]?.stringValue ?? "") + (delta["text"]?.stringValue ?? "")))
            case "citations_delta":
                guard let citation = delta["citation"] else { return false }
                block.set("citations", .array((block["citations"]?.arrayValue ?? []) + [citation]))
            case "thinking_delta":
                block.set("thinking", .string((block["thinking"]?.stringValue ?? "") + (delta["thinking"]?.stringValue ?? "")))
                blocksByIndex[index] = block
                return false
            case "signature_delta":
                block.set("signature", delta["signature"] ?? .string(""))
                blocksByIndex[index] = block
                return false
            case "input_json_delta":
                inputJSON[index, default: ""] += delta["partial_json"]?.stringValue ?? ""
                return false
            default:
                return false
            }
            blocksByIndex[index] = block
            return true
        case "content_block_stop":
            guard let index, let json = inputJSON.removeValue(forKey: index), var block = blocksByIndex[index] else {
                return false
            }
            block.set("input", JSONValue(parsing: json) ?? [:])
            blocksByIndex[index] = block
            return true
        case "message_delta":
            stopReason = event["delta"]?["stop_reason"]?.stringValue ?? stopReason
            if case .number(let n)? = event["usage"]?["output_tokens"] { outputTokens = Int(n) }
            if case .number(let n)? = event["usage"]?["input_tokens"] { inputTokens = Int(n) }
            if case .number(let n)? = event["usage"]?["server_tool_use"]?["web_search_requests"] {
                webSearchRequests = Int(n)
            }
        case "error":
            let errorType = event["error"]?["type"]?.stringValue
            let message = event["error"]?["message"]?.stringValue ?? "The response stream failed."
            Log.translation.error("Anthropic stream error (\(errorType ?? "?", privacy: .public)): \(message, privacy: .public)")
            if errorType == "overloaded_error" || errorType == "rate_limit_error" { throw TranslationError.busy }
            throw TranslationError.api(message)
        default:
            break
        }
        return false
    }
}

extension AnthropicClient {
    /// The finished answer: blocks to keep in the history, and what the panel shows.
    struct ChatReply: Sendable {
        let content: [JSONValue]
        let progress: ChatProgress
    }

    typealias ChatProgressHandler = @Sendable (ChatProgress) async -> Void

    /// Claude calls the search itself (no dynamic filtering through code execution): quicker for
    /// the short lookups a learner needs, and the results come back as plain blocks.
    static let webSearchTool: JSONValue = [
        "type": "web_search_20260318",
        "name": "web_search",
        "max_uses": 3,
        "allowed_callers": ["direct"],
    ]
    /// A paused turn (long-running search) is resumed at most this many times.
    static let maxResumes = 4

    static func chatRequestBody(system: String, messages: [JSONValue], model: ClaudeModel = .default,
                                webSearch: Bool = true) -> JSONValue {
        var body: [(String, JSONValue)] = [
            ("model", .string(model.apiID)),
            ("max_tokens", 8000),
            ("stream", true),
            ("system", .string(system)),
            ("messages", .array(messages)),
        ]
        if webSearch { body.append(("tools", [webSearchTool])) }
        body.append(("output_config", ["effort": .string(effort)]))
        if model.supportsServerSideFallback { body.append(("fallbacks", "default")) }
        return .object(body)
    }

    /// One chat turn. `messages` is the conversation so far, ending with the learner's question.
    /// Streams progress to `onProgress`. If the organization has web search turned off, asks again without it.
    func chat(system: String, messages: [JSONValue],
              onProgress: @escaping ChatProgressHandler = { _ in }) async throws -> ChatReply {
        var turn: [JSONValue] = []
        var webSearch = true
        var resumes = 0
        let started = Date()
        while true {
            var request = messages
            // Resuming a paused turn: send what Claude has written so far, unchanged.
            if !turn.isEmpty { request.append(["role": "assistant", "content": .array(turn)]) }
            let body = Self.chatRequestBody(system: system, messages: request, model: model, webSearch: webSearch)
            let bytes: URLSession.AsyncBytes
            do {
                bytes = try await openStream(body, webSearch: webSearch)
            } catch TranslationError.webSearchUnavailable where webSearch {
                Log.translation.info("Web search is turned off for this organization; asking without it")
                webSearch = false
                continue
            }

            var stream = ContentBlockAccumulator()
            var lastShown: ChatProgress?
            do {
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard try stream.consume(line: line) else { continue }
                    let progress = ChatProgress(blocks: turn + stream.blocks)
                    if progress != lastShown {
                        lastShown = progress
                        await onProgress(progress)
                    }
                }
            } catch {
                throw Self.streamError(error)
            }

            turn += stream.historyBlocks
            let total = String(format: "%.2f s", Date().timeIntervalSince(started))
            Log.translation.info("Chat (\(stream.model ?? "?", privacy: .public)): \(stream.inputTokens) input, \(stream.outputTokens) output tokens, \(stream.webSearchRequests) searches, stop: \(stream.stopReason ?? "?", privacy: .public), after \(total, privacy: .public)")
            if stream.sawFallback {
                Log.translation.info("A safety classifier declined and a fallback model answered")
            }
            if stream.stopReason == "pause_turn", resumes < Self.maxResumes {
                resumes += 1
                continue
            }
            if stream.stopReason == "refusal" { throw TranslationError.refused }
            let progress = ChatProgress(blocks: turn)
            guard !progress.text.isEmpty else { throw TranslationError.emptyResponse }
            return ChatReply(content: turn, progress: progress)
        }
    }
}

import Foundation

enum TranslationError: LocalizedError {
    case missingAPIKey
    case invalidAPIKey
    case textTooLong(limit: Int)
    case network(String)
    case api(String)
    case emptyResponse
    case refused
    case nothingOnScreen
    case unsupportedResponseFormat
    /// HTTP 429 or 529, or an overloaded error mid-stream.
    case busy
    /// The organization has turned web search off. The chat then asks again without it.
    case webSearchUnavailable

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "No Anthropic API key is set. Add one in Settings."
        case .invalidAPIKey:
            return "Your Anthropic API key is invalid or unauthorized. Check it in Settings."
        case .textTooLong(let limit):
            return "The selection is too long. Select at most \(limit) characters."
        case .network(let message):
            return "Network error: \(message)"
        case .api(let message):
            return message
        case .emptyResponse:
            return "Claude returned no translation."
        case .refused:
            return "Claude declined to translate this text."
        case .nothingOnScreen:
            return "No English text found at the pointer."
        case .unsupportedResponseFormat:
            return "The model does not support structured output."
        case .busy:
            return "Claude is busy right now. Try again in a moment."
        case .webSearchUnavailable:
            return "Web search is turned off for this API key's organization."
        }
    }

    /// Whether the panel should offer an "Open Settings" button.
    var suggestsSettings: Bool {
        switch self {
        case .missingAPIKey, .invalidAPIKey: return true
        default: return false
        }
    }
}

/// Calls the Anthropic Messages API (raw HTTP: there's no official Swift SDK).
/// The only place the app talks to Anthropic.
///
/// Responses are streamed (server-sent events), and the partial JSON answer is handed to
/// `onPartial` as it grows, so the panel shows the translation before the explanation is written.
struct AnthropicClient {
    // The model is a setting (`ClaudeModel`): Haiku 5.5 by default, or Opus 5.5 at standard speed.
    static let apiVersion = "2026-10-21"
    /// With `fallbacks: "default"` (Opus only): if a safety classifier declines, the API retries
    /// on another model within the same call.
    static let fallbackBeta = "server-side-fallback-2026-07-01"
    /// Lookups should feel instant, and translating one sentence doesn't need deep thinking.
    /// At low effort the model thinks little, and often not at all.
    static let effort = "low"

    let apiKey: String
    var model: ClaudeModel = .default
    var session: URLSession = .shared

    /// Called with each new partial answer while the response streams in.
    typealias PartialHandler = @Sendable (TranslationResult) async -> Void

    struct Options {
        var structured = true
    }

    func translate(_ messages: PromptBuilder.Messages,
                   onPartial: @escaping PartialHandler = { _ in }) async throws -> TranslationResult {
        var options = Options()
        while true {
            do {
                return try await send(messages, model: model, options: options, onPartial: onPartial)
            } catch TranslationError.unsupportedResponseFormat where options.structured {
                // The prompt also asks for JSON, and TranslationResult.parse is lenient.
                Log.translation.info("Structured output rejected; retrying without a schema")
                options.structured = false
            }
        }
    }

    /// The JSON request body. Keys keep their order (see `JSONValue`).
    static func requestBody(for messages: PromptBuilder.Messages, model: ClaudeModel = .default,
                            options: Options = Options()) -> JSONValue {
        // The screenshot (OCR lookups) goes before the text that refers to it.
        var content: [JSONValue] = []
        if let png = messages.imagePNG {
            content.append([
                "type": "image",
                "source": ["type": "base64", "media_type": "image/png", "data": .string(png.base64EncodedString())],
            ])
        }
        content.append(["type": "text", "text": .string(messages.user)])

        var outputConfig: [(String, JSONValue)] = [("effort", .string(effort))]
        if options.structured {
            outputConfig.append(("format", ["type": "json_schema", "schema": schema(withSelectedText: messages.imagePNG != nil)]))
        }
        var body: [(String, JSONValue)] = [
            ("model", .string(model.apiID)),
            // Thinking is on by default and counts towards max_tokens, so leave room.
            ("max_tokens", 8000),
            ("stream", true),
            ("system", .string(messages.system)),
            ("messages", [["role": "user", "content": .array(content)]]),
            ("output_config", .object(outputConfig)),
        ]
        if model.supportsServerSideFallback { body.append(("fallbacks", "default")) }
        return .object(body)
    }

    private func send(_ messages: PromptBuilder.Messages, model: ClaudeModel, options: Options,
                      onPartial: PartialHandler) async throws -> TranslationResult {
        Log.translation.debug("System prompt:\n\(messages.system, privacy: .public)")
        Log.translation.debug("User prompt:\n\(messages.user, privacy: .public)")
        if let png = messages.imagePNG {
            Log.translation.info("Sending a \(png.count / 1024) KB screenshot with the request")
        }

        let started = Date()
        let bytes = try await openStream(Self.requestBody(for: messages, model: model, options: options),
                                         structured: options.structured)

        var stream = SSEAccumulator()
        var lastShown: TranslationResult?
        var firstTextAt: Date?
        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard try stream.consume(line: line) else { continue }
                if firstTextAt == nil { firstTextAt = Date() }
                if let partial = TranslationResult.parsePartial(stream.text), partial != lastShown {
                    lastShown = partial
                    await onPartial(partial)
                }
            }
        } catch {
            throw Self.streamError(error)
        }

        let firstText = firstTextAt.map { String(format: "%.2f s", $0.timeIntervalSince(started)) } ?? "never"
        let total = String(format: "%.2f s", Date().timeIntervalSince(started))
        Log.translation.info("Claude (\(stream.model ?? "?", privacy: .public), \(stream.speed ?? "?", privacy: .public) speed): \(stream.inputTokens) input, \(stream.outputTokens) output tokens, stop: \(stream.stopReason ?? "?", privacy: .public); first text after \(firstText, privacy: .public), done after \(total, privacy: .public)")
        if stream.sawFallback {
            Log.translation.info("A safety classifier declined and a fallback model answered")
        }
        if stream.stopReason == "refusal" { throw TranslationError.refused }
        guard !stream.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.emptyResponse
        }
        Log.translation.debug("Raw LLM output:\n\(stream.text, privacy: .public)")
        return TranslationResult.parse(stream.text)
    }

    /// Sends a request and returns the response stream, once the status says it succeeded.
    /// `structured`: a 400 about the schema becomes `.unsupportedResponseFormat`.
    /// `webSearch`: a 400 about web search (turned off for the organization) becomes `.webSearchUnavailable`.
    func openStream(_ body: JSONValue, structured: Bool = false,
                    webSearch: Bool = false) async throws -> URLSession.AsyncBytes {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        if model.supportsServerSideFallback {
            request.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = Data(body.serialized().utf8)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw TranslationError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TranslationError.network("No HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            let message = Self.apiErrorMessage(from: data) ?? "Claude request failed with status \(http.statusCode)."
            Log.translation.error("Anthropic HTTP \(http.statusCode): \(message, privacy: .public)")
            if http.statusCode == 401 { throw TranslationError.invalidAPIKey }
            if http.statusCode == 429 || http.statusCode == 529 { throw TranslationError.busy }
            if structured, http.statusCode == 400,
               message.localizedCaseInsensitiveContains("output_config")
                || message.localizedCaseInsensitiveContains("schema") {
                throw TranslationError.unsupportedResponseFormat
            }
            if webSearch, http.statusCode == 400,
               message.localizedCaseInsensitiveContains("web search")
                || message.localizedCaseInsensitiveContains("web_search") {
                throw TranslationError.webSearchUnavailable
            }
            throw TranslationError.api(message)
        }
        return bytes
    }

    /// Maps an error thrown while reading the stream.
    static func streamError(_ error: Error) -> Error {
        if error is TranslationError { return error }
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return CancellationError() }
        return TranslationError.network(error.localizedDescription)
    }

    private static func apiErrorMessage(from data: Data) -> String? {
        struct Envelope: Decodable {
            struct APIError: Decodable { let message: String? }
            let error: APIError?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.error?.message
    }

    /// Structured output schema. Every field is required; optional ones are nullable.
    /// Claude writes the fields in this order, so the ones the panel shows first come first.
    /// OCR lookups start with "selected_text": the word Claude reads at the marker in the screenshot.
    static func schema(withSelectedText: Bool) -> JSONValue {
        let nullableString: JSONValue = ["type": ["string", "null"]]
        var properties: [(String, JSONValue)] = [
            ("translation", ["type": "string"]),
            ("ipa", nullableString),
            ("webster", nullableString),
            ("sentence_translation", nullableString),
            ("phrases", [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["phrase", "meaning", "usage"],
                    "properties": [
                        "phrase": ["type": "string"],
                        "meaning": ["type": "string"],
                        "usage": ["type": "string"],
                    ],
                ],
            ]),
            ("structure", nullableString),
            ("explanation", ["type": "string"]),
        ]
        if withSelectedText {
            properties.insert(("selected_text", ["type": "string"]), at: 0)
        }
        return [
            "type": "object",
            "additionalProperties": false,
            "required": .array(properties.map { .string($0.0) }),
            "properties": .object(properties),
        ]
    }
}

/// Collects the answer text from the Messages API's server-sent events, one line at a time.
struct SSEAccumulator {
    private(set) var text = ""
    private(set) var model: String?
    private(set) var speed: String?
    private(set) var stopReason: String?
    private(set) var inputTokens = 0
    private(set) var outputTokens = 0
    /// A safety classifier declined and the API switched to a fallback model within the call.
    private(set) var sawFallback = false

    private struct Event: Decodable {
        struct Message: Decodable {
            let model: String?
            let usage: Usage?
        }
        struct Usage: Decodable {
            let input_tokens: Int?
            let output_tokens: Int?
            let speed: String?
        }
        struct Block: Decodable { let type: String }
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let stop_reason: String?
        }
        struct APIError: Decodable {
            let type: String?
            let message: String?
        }
        let type: String
        let message: Message?
        let content_block: Block?
        let delta: Delta?
        let usage: Usage?
        let error: APIError?
    }

    /// Reads one line of the stream. Returns true if the answer text grew.
    /// Throws for an `error` event (for example, overloaded part-way through).
    mutating func consume(line: String) throws -> Bool {
        guard line.hasPrefix("data:") else { return false }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let data = payload.data(using: .utf8),
              let event = try? JSONDecoder().decode(Event.self, from: data) else { return false }
        switch event.type {
        case "message_start":
            model = event.message?.model ?? model
            if let usage = event.message?.usage {
                inputTokens = usage.input_tokens ?? inputTokens
                speed = usage.speed ?? speed
            }
        case "content_block_start":
            if event.content_block?.type == "fallback" { sawFallback = true }
        case "content_block_delta":
            // Thinking deltas are skipped; the answer is in the text deltas. After a mid-stream
            // fallback the new model continues the same text, so appending stays correct.
            if event.delta?.type == "text_delta", let piece = event.delta?.text, !piece.isEmpty {
                text += piece
                return true
            }
        case "message_delta":
            stopReason = event.delta?.stop_reason ?? stopReason
            if let usage = event.usage {
                outputTokens = usage.output_tokens ?? outputTokens
                inputTokens = usage.input_tokens ?? inputTokens
                speed = usage.speed ?? speed
            }
        case "error":
            let message = event.error?.message ?? "The response stream failed."
            Log.translation.error("Anthropic stream error (\(event.error?.type ?? "?", privacy: .public)): \(message, privacy: .public)")
            if event.error?.type == "overloaded_error" || event.error?.type == "rate_limit_error" {
                throw TranslationError.busy
            }
            throw TranslationError.api(message)
        default:
            break
        }
        return false
    }
}

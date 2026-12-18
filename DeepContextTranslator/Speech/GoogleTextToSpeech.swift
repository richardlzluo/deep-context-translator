import Foundation

/// Google Cloud Text-to-Speech (`text:synthesize` and `voices`), with your own API key.
/// Uses American English voices; the voice list comes from Google, so new voices show up by themselves.
struct GoogleTextToSpeech {
    enum Failure: LocalizedError {
        case network(String)
        case api(String)

        var errorDescription: String? {
            switch self {
            case .network(let message): return "Network error: \(message)"
            case .api(let message): return message
            }
        }
    }

    struct Voice: Identifiable, Hashable, Decodable {
        let name: String
        let ssmlGender: String?

        var id: String { name }

        /// "Charon (male)" for "en-US-Chirp3-HD-Charon".
        var displayName: String {
            var short = name
            for prefix in ["\(GoogleTextToSpeech.languageCode)-Chirp3-HD-", "\(GoogleTextToSpeech.languageCode)-"]
            where short.hasPrefix(prefix) {
                short = String(short.dropFirst(prefix.count))
                break
            }
            guard let gender = ssmlGender?.lowercased(), gender == "male" || gender == "female" else { return short }
            return "\(short) (\(gender))"
        }

        /// Chirp 3 HD: Google's most natural voices.
        var isChirpHD: Bool { name.contains("-Chirp3-HD-") }
    }

    static let languageCode = "en-US"
    /// Used until you pick another voice in Settings.
    static let defaultVoice = "en-US-Chirp3-HD-Charon"

    let apiKey: String
    var session: URLSession = .shared

    /// Returns MP3 audio of `text` spoken by `voice`.
    func synthesize(_ text: String, voice: String) async throws -> Data {
        let body: [String: Any] = [
            "input": ["text": text],
            "voice": ["languageCode": Self.languageCode, "name": voice],
            "audioConfig": ["audioEncoding": "MP3"],
        ]
        var request = makeRequest("https://texttospeech.googleapis.com/v1/text:synthesize")
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data = try await send(request)
        struct Response: Decodable { let audioContent: String? }
        guard let base64 = try? JSONDecoder().decode(Response.self, from: data).audioContent,
              let audio = Data(base64Encoded: base64), !audio.isEmpty else {
            throw Failure.api("Google Text-to-Speech returned no audio.")
        }
        return audio
    }

    /// American English voices, Chirp 3 HD first, then by name.
    func voices() async throws -> [Voice] {
        let request = makeRequest("https://texttospeech.googleapis.com/v1/voices?languageCode=\(Self.languageCode)")
        return Self.sortedVoices(from: try await send(request))
    }

    // MARK: - Helpers

    private func makeRequest(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.timeoutInterval = 15
        // A header, not ?key=, so the key never appears in URLs or logs.
        request.setValue(apiKey, forHTTPHeaderField: "X-goog-api-key")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw Failure.network(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let message = Self.errorMessage(in: data) ?? "Google Text-to-Speech failed with status \(status)."
            throw Failure.api(message)
        }
        return data
    }

    // MARK: - Parsing (pure, unit tested)

    static func sortedVoices(from data: Data) -> [Voice] {
        struct Envelope: Decodable {
            struct Entry: Decodable {
                let name: String
                let ssmlGender: String?
                let languageCodes: [String]?
            }
            let voices: [Entry]?
        }
        let entries = (try? JSONDecoder().decode(Envelope.self, from: data))?.voices ?? []
        return entries
            .filter { $0.languageCodes?.contains(languageCode) ?? true }
            .map { Voice(name: $0.name, ssmlGender: $0.ssmlGender) }
            .sorted { ($0.isChirpHD ? 0 : 1, $0.name) < ($1.isChirpHD ? 0 : 1, $1.name) }
    }

    static func errorMessage(in data: Data) -> String? {
        struct Envelope: Decodable {
            struct APIError: Decodable { let message: String? }
            let error: APIError?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.error?.message
    }
}

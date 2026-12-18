import CoreGraphics
import Foundation

/// Google Cloud Vision text detection (`images:annotate`, `TEXT_DETECTION`), with your own API key.
/// Returns the same `OCRLine`s as Apple Vision, so `OCRLayout` works the same for both.
struct GoogleVisionOCR {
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

    let apiKey: String
    var session: URLSession = .shared

    /// `image` is the encoded screenshot, `imageSize` its size in pixels, and `region` the part
    /// of the screen it shows (Accessibility coordinates).
    func recognize(image: Data, imageSize: CGSize, region: CGRect) async throws -> [OCRLine] {
        var request = URLRequest(url: URL(string: "https://vision.googleapis.com/v1/images:annotate")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        // A header, not ?key=, so the key never appears in URLs or logs.
        request.setValue(apiKey, forHTTPHeaderField: "X-goog-api-key")
        let body: [String: Any] = [
            "requests": [[
                "image": ["content": image.base64EncodedString()],
                // TEXT_DETECTION suits text in photos, posters and video frames.
                // No languageHints: Google recommends leaving them out for Latin-script text.
                "features": [["type": "TEXT_DETECTION"]],
            ]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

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
            let message = Self.errorMessage(in: data) ?? "Google Cloud Vision failed with status \(status)."
            throw Failure.api(message)
        }
        return try Self.lines(from: data, imageSize: imageSize, region: region)
    }

    // MARK: - Parsing (pure, unit tested)

    private struct Envelope: Decodable {
        struct Status: Decodable { let message: String? }
        struct Response: Decodable {
            let fullTextAnnotation: Annotation?
            let error: Status?
        }
        struct Annotation: Decodable { let pages: [Page]? }
        struct Page: Decodable { let blocks: [Block]? }
        struct Block: Decodable { let paragraphs: [Paragraph]? }
        struct Paragraph: Decodable { let words: [Word]? }
        struct Word: Decodable {
            let boundingBox: Poly?
            let symbols: [Symbol]?
        }
        struct Symbol: Decodable {
            let text: String?
            let property: Property?
        }
        struct Property: Decodable { let detectedBreak: Break? }
        struct Break: Decodable { let type: String? }
        struct Poly: Decodable { let vertices: [Vertex]? }
        /// Zero coordinates are left out of the JSON.
        struct Vertex: Decodable { let x: Double?; let y: Double? }

        let responses: [Response]?
        let error: Status?
    }

    static func errorMessage(in data: Data) -> String? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { return nil }
        return envelope.error?.message ?? envelope.responses?.first?.error?.message
    }

    /// Turns the response into lines. Google groups words into paragraphs; a line ends where a
    /// word is followed by a line-wrapping break, a hyphen at the line end, or a paragraph break.
    static func lines(from data: Data, imageSize: CGSize, region: CGRect) throws -> [OCRLine] {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        if let message = envelope.responses?.first?.error?.message ?? envelope.error?.message {
            throw Failure.api(message)
        }
        guard imageSize.width > 0, imageSize.height > 0 else { return [] }
        let sx = region.width / imageSize.width, sy = region.height / imageSize.height

        func screenRect(_ poly: Envelope.Poly?) -> CGRect? {
            let points = (poly?.vertices ?? []).map { CGPoint(x: $0.x ?? 0, y: $0.y ?? 0) }
            guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                  let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
            return CGRect(x: region.minX + minX * sx, y: region.minY + minY * sy,
                          width: (maxX - minX) * sx, height: (maxY - minY) * sy)
        }

        var result: [OCRLine] = []
        var text = ""
        var words: [OCRLine.Word] = []
        var bounds = CGRect.null

        func endLine() {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty, !bounds.isNull {
                result.append(OCRLine(text: text, bounds: bounds, words: words))
            }
            text = ""; words = []; bounds = .null
        }

        let paragraphs = (envelope.responses?.first?.fullTextAnnotation?.pages ?? [])
            .flatMap { $0.blocks ?? [] }.flatMap { $0.paragraphs ?? [] }
        for paragraph in paragraphs {
            for word in paragraph.words ?? [] {
                let symbols = word.symbols ?? []
                let wordText = symbols.compactMap(\.text).joined()
                guard !wordText.isEmpty else { continue }
                let start = (text as NSString).length
                text += wordText
                if let rect = screenRect(word.boundingBox) {
                    bounds = bounds.union(rect)
                    // Punctuation comes back as separate "words"; only real words are pointable.
                    if wordText.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                        words.append(OCRLine.Word(range: NSRange(location: start, length: (wordText as NSString).length),
                                                  bounds: rect))
                    }
                }
                switch symbols.last?.property?.detectedBreak?.type {
                case "SPACE", "SURE_SPACE":
                    text += " "
                case "HYPHEN":
                    // The hyphen isn't in the text; put it back so OCRLayout can rejoin the word.
                    text += "-"
                    endLine()
                case "EOL_SURE_SPACE", "LINE_BREAK":
                    endLine()
                default:
                    break
                }
            }
            endLine()
        }
        return result
    }
}

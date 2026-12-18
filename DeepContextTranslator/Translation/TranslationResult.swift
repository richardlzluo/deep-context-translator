import Foundation

/// The model's answer. Decoding is lenient so a slightly off response still shows something.
struct TranslationResult: Decodable, Equatable, Sendable {
    struct Phrase: Decodable, Equatable, Sendable {
        var phrase: String
        var meaning: String
        var usage: String

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            phrase = try c.decode(String.self, forKey: .phrase)
            meaning = try c.decodeIfPresent(String.self, forKey: .meaning) ?? ""
            usage = try c.decodeIfPresent(String.self, forKey: .usage) ?? ""
        }

        private enum CodingKeys: String, CodingKey { case phrase, meaning, usage }
    }

    var translation: String
    /// Pronunciation of the selected English word or short phrase, in IPA (General American),
    /// e.g. "/ˈwɝ.ði/". Nil for longer selections.
    var ipa: String?
    /// The same pronunciation as a Merriam-Webster respelling, e.g. "\ˈwər-thē\".
    var webster: String?
    var sentenceTranslation: String?
    var structure: String?
    var phrases: [Phrase]
    var explanation: String?
    /// OCR lookups: the word Claude read at the pointer in the screenshot. Empty if it saw no text there.
    var selectedText: String?

    init(translation: String,
         sentenceTranslation: String? = nil,
         structure: String? = nil,
         phrases: [Phrase] = [],
         explanation: String? = nil) {
        self.translation = translation
        self.sentenceTranslation = sentenceTranslation
        self.structure = structure
        self.phrases = phrases
        self.explanation = explanation
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        translation = (try? c.decode(String.self, forKey: .translation)) ?? ""
        ipa = Self.clean(try? c.decodeIfPresent(String.self, forKey: .ipa))
        webster = Self.clean(try? c.decodeIfPresent(String.self, forKey: .webster))
        sentenceTranslation = Self.clean(try? c.decodeIfPresent(String.self, forKey: .sentenceTranslation))
        structure = Self.clean(try? c.decodeIfPresent(String.self, forKey: .structure))
        phrases = (try? c.decodeIfPresent([Phrase].self, forKey: .phrases)) ?? []
        explanation = Self.clean(try? c.decodeIfPresent(String.self, forKey: .explanation))
        selectedText = (try? c.decodeIfPresent(String.self, forKey: .selectedText))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case translation, ipa, webster
        case sentenceTranslation = "sentence_translation"
        case structure, phrases, explanation
        case selectedText = "selected_text"
    }

    private static func clean(_ value: String??) -> String? {
        guard let value = value ?? nil else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Parses an answer that is still streaming in. Nil until there's something to show.
    static func parsePartial(_ content: String) -> TranslationResult? {
        guard let json = PartialJSON.complete(content),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(TranslationResult.self, from: data)
    }

    /// Parses the model's message content. Falls back to showing the raw text
    /// as the translation, like the extension did.
    static func parse(_ content: String) -> TranslationResult {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "{"),
           let end = trimmed.lastIndex(of: "}"),
           start < end,
           let data = String(trimmed[start...end]).data(using: .utf8),
           let result = try? JSONDecoder().decode(TranslationResult.self, from: data),
           !result.translation.isEmpty || result.selectedText != nil {
            return result
        }
        return TranslationResult(translation: trimmed)
    }
}

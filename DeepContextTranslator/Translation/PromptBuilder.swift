import Foundation

/// Builds the prompt. Ported from the extension's three prompts
/// (nearby + broader context, broader context only, no context), reworked
/// for English learners: sentence structure and phrasal verbs/idioms are explicit.
/// OCR lookups get a fourth: Claude reads the word from the attached screenshot.
enum PromptBuilder {
    struct Messages {
        let system: String
        let user: String
        /// OCR lookups: the screenshot, sent before the user text.
        var imagePNG: Data? = nil
    }

    static func messages(for target: TextTarget, targetLanguage lang: String) -> Messages {
        if let png = target.screenshotPNG {
            return screenshotMessages(for: target, png: png, targetLanguage: lang)
        }

        let nearby = target.nearbyContext.nonEmpty
        let broader = target.broaderContext.nonEmpty
        let sentence = target.sentence.nonEmpty

        let situation: String
        var userParts: [String] = []

        if let nearby {
            situation = """
            You are given the nearby text (about 100 characters before and after the selection)\
            \(broader != nil ? " and a broader context" : ""). Rely mainly on the nearby text to \
            work out the exact meaning; use the broader context only as secondary support.
            """
            if let broader { userParts.append("Broader context:\n\"\"\"\n\(broader)\n\"\"\"") }
            userParts.append("Nearby text (about 100 characters before and after the selection):\n\"\"\"\n\(nearby)\n\"\"\"")
        } else if let broader {
            situation = "You are given the surrounding text it came from. Use it to work out the exact meaning."
            userParts.append("Surrounding text:\n\"\"\"\n\(broader)\n\"\"\"")
        } else {
            situation = """
            No surrounding text is available. If the selection is a full sentence, analyse it. \
            If it is a word or short phrase, translate its most likely meaning and mention other \
            common meanings in the explanation.
            """
        }

        if let sentence {
            userParts.append("Sentence containing the selection:\n\"\"\"\n\(sentence)\n\"\"\"")
        }
        userParts.append("Selected text to translate:\n\"\"\"\n\(target.text)\n\"\"\"")

        let system = """
        You are a translation tutor for English learners whose language is \(lang).
        The learner selected some English text and wants to understand it. \(situation)

        Fill in these fields:
        \(fieldInstructions(lang))
        """

        return Messages(system: system, user: userParts.joined(separator: "\n\n"))
    }

    /// OCR lookups: the learner pointed at text in an image, a video or a scanned page.
    private static func screenshotMessages(for target: TextTarget, png: Data, targetLanguage lang: String) -> Messages {
        let system = """
        You are a translation tutor for English learners whose language is \(lang).
        The learner pointed at some English text on their screen, in an image, a video or a scanned page, \
        and wants to understand it. The attached screenshot shows the area around the mouse pointer, \
        and a red ring marks where the pointer is. The text in the ring may be in an unusual or decorative font.

        First read the screenshot yourself: find the English word inside or nearest the centre of the red \
        ring, and the sentence and surrounding text it belongs to. The learner may also give you a rough \
        on-device reading of the screen. Use it only as a hint: it often misreads letters, splits or joins \
        words, or misses decorative text entirely. Trust the image.

        Fill in these fields:
        - "selected_text": the word at the red ring, spelled exactly as it appears in the image. If the ring \
        is on a fixed expression whose words only make sense together (for example a name or a compound), \
        you may give the whole expression. Use an empty string if there is no English text at the ring; \
        then leave "translation" and "explanation" empty, "phrases" empty and the other fields null.
        \(fieldInstructions(lang, selection: "the selected_text"))
        """

        var parts: [String] = []
        if let broader = target.broaderContext ?? target.nearbyContext {
            parts.append("Rough on-device reading of the text around the pointer (may contain mistakes):\n\"\"\"\n\(broader)\n\"\"\"")
        }
        if let sentence = target.sentence {
            parts.append("Rough on-device reading of the sentence at the pointer:\n\"\"\"\n\(sentence)\n\"\"\"")
        }
        if !target.text.isEmpty {
            parts.append("Word the on-device reading found at the pointer (may be wrong): \"\(target.text)\"")
        }
        parts.append("Read the word at the red ring in the screenshot and fill in the fields.")
        return Messages(system: system, user: parts.joined(separator: "\n\n"), imagePNG: png)
    }

    /// The field descriptions shared by every prompt.
    private static func fieldInstructions(_ lang: String, selection: String = "the selected text") -> String {
        """
        - "translation": \(selection) translated into \(lang), using the meaning that fits the context.
        - "ipa": if \(selection) is a word or a short phrase (up to about four words), its pronunciation in \
        American English as IPA between slashes, for example "/ˈwɝ.ði/", using the pronunciation that fits this \
        meaning (for example "record" as a noun or a verb). Use null for anything longer.
        - "webster": the same pronunciation as a Merriam-Webster style respelling between backslashes, with \
        stress marks and hyphens between syllables, for example "\\ˈwər-t͟hē\\". Use null whenever "ipa" is null.
        - "sentence_translation": the full sentence that contains the selection, translated into \(lang). \
        Use null if the selection is already a complete sentence or longer, or if you cannot see the sentence around it.
        - "structure": a short, plain-English breakdown of the grammar of that sentence (or of the selection, \
        if it is itself a sentence): the main subject, verb and object, any clauses, and what modifies what. \
        Use a few short lines. Use null if there is no sentence to analyse.
        - "phrases": every phrasal verb, idiom, fixed expression, saying or slang term in that sentence that an \
        English learner could find hard, especially those that include or touch the selected text. Phrasal verbs \
        can be split by other words (for example "turn the offer down" contains "turn down"), so look for them. \
        List each in its base form, with "phrase", "meaning" (plain English) and "usage" (how it works in this \
        sentence, plus one short new example). Use an empty array if there are none.
        - "explanation": why you chose this translation. If the selection is a single word, explain why this \
        meaning fits here. If the selection is only part of a larger phrase or phrasal verb, say so, name the \
        full phrase and explain it.

        Write "structure", "phrases" and "explanation" in simple English (around CEFR B1 level). \
        Only "translation" and "sentence_translation" are in \(lang).
        Return only a JSON object with exactly these fields.
        """
    }
}

private extension Optional where Wrapped == String {
    /// nil if the string is nil or only whitespace.
    var nonEmpty: String? {
        guard let value = self?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

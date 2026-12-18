import Foundation

/// Target languages, loaded from language_list.csv (one name per line, copied
/// from the Chrome extension). The name is passed straight into the prompt.
enum LanguageList {
    static let defaultLanguage = "Chinese (Simplified)"

    static let all: [String] = {
        guard let url = Bundle.main.url(forResource: "language_list", withExtension: "csv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return [defaultLanguage]
        }
        let names = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "English" } // source text is always English
        return names.isEmpty ? [defaultLanguage] : names
    }()
}

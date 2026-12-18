import Foundation

/// What reads English text aloud when you click the speaker button. Chosen in Settings.
enum SpeechEngine: String, CaseIterable, Identifiable {
    /// The macOS voices, on this Mac. Free and private, but less natural.
    case apple
    /// Google Cloud Text-to-Speech. The text goes to Google; uses the same Google Cloud API key as Cloud Vision.
    case googleCloud

    static let `default` = SpeechEngine.apple

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apple: return "macOS voices (on this Mac)"
        case .googleCloud: return "Google Cloud Text-to-Speech"
        }
    }
}

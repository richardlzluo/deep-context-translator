import Foundation

/// What reads text from the screen when there's nothing the Accessibility API can read
/// (images, videos, scanned PDFs). Chosen in Settings.
enum OCREngine: String, CaseIterable, Identifiable {
    /// Apple's Vision framework, on this Mac. Free, fast, private.
    case appleVision
    /// Google Cloud Vision text detection. The screenshot goes to Google; your own API key.
    case googleCloudVision
    /// Claude reads the word from the screenshot as part of the translation request. Most accurate, slowest.
    case claude

    static let `default` = OCREngine.appleVision

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appleVision: return "Apple Vision (on this Mac)"
        case .googleCloudVision: return "Google Cloud Vision"
        case .claude: return "Claude (Anthropic)"
        }
    }
}

import Foundation

/// Which Claude model translates. Chosen in Settings.
enum ClaudeModel: String, CaseIterable, Identifiable {
    /// Claude Haiku 5.5: $0.10 / $0.50 per million input/output tokens. Fast and very cheap.
    case haiku
    /// Claude Opus 5.5 at standard speed: $4 / $20 per million tokens, about 40x Haiku. Better
    /// with subtle meanings and idioms. (Fast mode, at twice that, was dropped on 2026-12-08 for cost.)
    case opus

    static let `default` = ClaudeModel.haiku

    var id: String { rawValue }

    /// The API model ID. Change it here when upgrading.
    var apiID: String {
        switch self {
        case .haiku: return "claude-haiku-5-5"
        case .opus: return "claude-opus-5-5"
        }
    }

    /// Opus can retry a safety refusal on another model within the same call
    /// (`fallbacks: "default"`); Haiku has no server-side fallback.
    var supportsServerSideFallback: Bool { self == .opus }

    var displayName: String {
        switch self {
        case .haiku: return "Claude Haiku 5.5 (fast, cheapest)"
        case .opus: return "Claude Opus 5.5 (best, ~40× the cost)"
        }
    }
}

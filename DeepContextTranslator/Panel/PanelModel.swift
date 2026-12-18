import Combine
import Foundation
import CoreGraphics

/// State shown by the translation panel.
@MainActor
final class PanelModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded(TranslationResult)
        case failed(message: String, showSettings: Bool)
    }

    @Published var original = ""
    /// True when the text was read from the screen, so recognition mistakes are possible.
    @Published var isFromOCR = false
    /// Which engine and mode read it, e.g. "Apple Vision, fast mode".
    @Published var ocrEngine: String?
    /// `.loaded` may hold a partial answer while it streams in; this is true until it's complete.
    @Published var isStreaming = false
    @Published var state: State = .loading
    @Published var showExplanation = true
    /// Reads the original text aloud.
    let speaker = Speaker()
    /// Natural height of the panel's content, measured by the view. The panel
    /// controller resizes the window to match (up to a maximum).
    @Published var contentHeight: CGFloat = 0

    var onClose: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onToggleExplanation: (Bool) -> Void = { _ in }
}

enum PanelLayout {
    static let width: CGFloat = 440
    static let minHeight: CGFloat = 60
    static let maxHeight: CGFloat = 520

    static func height(for contentHeight: CGFloat) -> CGFloat {
        min(max(contentHeight, minHeight), maxHeight)
    }
}

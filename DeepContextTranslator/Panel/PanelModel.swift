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

    // MARK: Follow-up chat

    /// The chat drawer beside the translation is open.
    @Published var isChatOpen = false
    @Published var chatMessages: [ChatMessage] = []
    @Published var chatDraft = ""
    /// Set to focus the question field (each time the drawer opens).
    @Published var chatFocusRequest = 0

    /// A chat answer is being written.
    var isChatResponding: Bool {
        chatMessages.last.map { $0.role == .assistant && $0.status.isInProgress } ?? false
    }

    /// The drawer is open and the learner has asked or started typing something. Clicks in
    /// other apps don't close the panel then, so an open but unused drawer doesn't keep it up.
    var isChatInUse: Bool {
        isChatOpen && (!chatMessages.isEmpty || !chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// The chat needs the finished translation: it's part of what Claude is told.
    var canChat: Bool {
        if case .loaded = state { return !isStreaming }
        return false
    }

    var onClose: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onToggleExplanation: (Bool) -> Void = { _ in }
    /// Opens or closes the drawer. The controller resizes the window at the same time.
    var onToggleChat: () -> Void = {}
    var onSendChat: (String) -> Void = { _ in }
    var onStopChat: () -> Void = {}
    /// Starts the conversation over (the translation stays).
    var onClearChat: () -> Void = {}

    func resetChat() {
        isChatOpen = false
        chatMessages = []
        chatDraft = ""
    }

    /// Sends the draft, or `text` (a suggestion), if nothing is being answered.
    func sendChat(_ text: String? = nil) {
        let question = (text ?? chatDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        // Asked before the translation is done: the coordinator holds it until then.
        guard !question.isEmpty, !isChatResponding else { return }
        if text == nil { chatDraft = "" }
        onSendChat(question)
    }
}

/// One message in the follow-up chat.
struct ChatMessage: Identifiable, Equatable {
    enum Role { case user, assistant }
    enum Status: Equatable {
        case done
        /// Sent; nothing has come back yet.
        case waiting
        /// Searching the web for this query ("" until the query is known).
        case searching(String)
        case streaming
        /// The learner pressed Stop.
        case stopped
        case failed(String)

        var isInProgress: Bool {
            switch self {
            case .waiting, .searching, .streaming: return true
            default: return false
            }
        }
    }

    let id = UUID()
    let role: Role
    var text: String
    var sources: [ChatSource] = []
    var status: Status = .done

    /// Shows an answer as it streams in.
    mutating func show(_ progress: ChatProgress) {
        text = progress.text
        sources = progress.sources
        if let query = progress.searchingFor {
            status = .searching(query)
        } else if !progress.text.isEmpty {
            status = .streaming
        }
    }
}

enum PanelLayout {
    static let width: CGFloat = 440
    /// The chat drawer beside the translation.
    static let chatWidth: CGFloat = 360
    static let minHeight: CGFloat = 60
    static let maxHeight: CGFloat = 520

    static func height(for contentHeight: CGFloat) -> CGFloat {
        min(max(contentHeight, minHeight), maxHeight)
    }
}

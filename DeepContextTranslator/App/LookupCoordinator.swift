import AppKit

/// Turns a TextTarget from any trigger into a translation shown in the panel.
@MainActor
final class LookupCoordinator {
    static let maxCharacters = 3000

    private let settings: SettingsStore
    private let panel = PanelController()
    private var task: Task<Void, Never>?

    // Follow-up chat about the current lookup.
    private var chatTask: Task<Void, Never>?
    /// The system prompt for the chat, set once the translation is complete.
    private var chatSystem: String?
    /// Questions and answers so far, as sent to the API. Answers keep every content block,
    /// since search results must go back unchanged.
    private var chatHistory: [JSONValue] = []
    /// A question asked before the translation was done, and the answer waiting for it.
    private var pendingQuestion: (question: String, answerID: UUID)?

    init(settings: SettingsStore, openSettings: @escaping () -> Void) {
        self.settings = settings
        panel.model.onOpenSettings = { [weak self] in
            self?.panel.close()
            openSettings()
        }
        panel.model.speaker.configuration = { [weak settings] in
            settings?.speakerConfiguration ?? Speaker.Configuration()
        }
        panel.model.onToggleExplanation = { [weak settings] isOn in
            settings?.showExplanationByDefault = isOn
        }
        panel.model.onSendChat = { [weak self] question in self?.ask(question) }
        panel.model.onStopChat = { [weak self] in self?.stopChat() }
        panel.model.onClearChat = { [weak self] in
            self?.chatTask?.cancel()
            self?.pendingQuestion = nil
            self?.chatHistory = []
            self?.panel.model.chatMessages = []
        }
        panel.onClose = { [weak self] in
            self?.task?.cancel()
            self?.task = nil
            self?.chatTask?.cancel()
            self?.chatTask = nil
            self?.pendingQuestion = nil
        }
    }

    func lookUp(_ target: TextTarget) {
        task?.cancel()
        chatTask?.cancel()
        chatSystem = nil
        chatHistory = []
        pendingQuestion = nil

        let anchor = target.anchorRect.map { NSPoint(x: $0.maxX, y: $0.minY) } ?? NSEvent.mouseLocation
        // OCR lookups: Claude reads the word from the screenshot, so the on-device guess may change.
        let original = target.text.isEmpty ? "Reading the screen…" : target.text
        panel.show(original: original, isFromOCR: target.source == .ocr, ocrEngine: target.ocrEngine, near: anchor, showExplanation: settings.showExplanationByDefault,
                   openChat: settings.opensChatAutomatically)

        guard target.text.count <= Self.maxCharacters else {
            fail(TranslationError.textTooLong(limit: Self.maxCharacters))
            return
        }
        guard let apiKey = settings.loadAPIKey(), !apiKey.isEmpty else {
            fail(TranslationError.missingAPIKey)
            return
        }

        let messages = PromptBuilder.messages(for: target, targetLanguage: settings.targetLanguage)
        let client = AnthropicClient(apiKey: apiKey, model: settings.claudeModel)
        Log.translation.info("Lookup from \(target.source.rawValue, privacy: .public): \(target.text.count) characters → \(self.settings.targetLanguage, privacy: .public) with \(client.model.apiID, privacy: .public)")

        task = Task { [weak self] in
            do {
                // Show the answer as it streams in: translation first, explanation last.
                let result = try await client.translate(messages) { partial in
                    await MainActor.run {
                        guard let self, !Task.isCancelled else { return }
                        self.showPartial(partial)
                    }
                }
                guard !Task.isCancelled else { return }
                self?.panel.model.isStreaming = false
                if let read = result.selectedText {
                    guard !read.isEmpty else { throw TranslationError.nothingOnScreen }
                    if read != target.text {
                        Log.translation.info("Claude read \"\(read, privacy: .public)\" at the pointer (on-device OCR: \"\(target.text, privacy: .public)\")")
                    }
                    self?.panel.model.original = read
                }
                guard !result.translation.isEmpty else { throw TranslationError.emptyResponse }
                guard let self else { return }
                self.panel.model.state = .loaded(result)
                self.chatSystem = PromptBuilder.chatSystem(for: target, original: self.panel.model.original,
                                                           result: result, targetLanguage: self.settings.targetLanguage)
                if let pending = self.pendingQuestion {
                    self.pendingQuestion = nil
                    self.answer(pending.question, into: pending.answerID)
                }
            } catch is CancellationError {
                // Panel closed or a new lookup started.
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error)
            }
        }
    }

    // MARK: - Follow-up chat

    /// Sends a follow-up question, with the same model as the translation and web search allowed.
    private func ask(_ question: String) {
        let model = panel.model
        model.chatMessages.append(ChatMessage(role: .user, text: question))
        model.chatMessages.append(ChatMessage(role: .assistant, text: "", status: .waiting))
        let answerID = model.chatMessages[model.chatMessages.count - 1].id
        if chatSystem == nil, case .failed = model.state {
            updateAnswer(answerID) { $0.status = .failed("There's no translation to ask about.") }
        } else if chatSystem == nil {
            // The translation is still coming; Claude needs it, so ask once it's done.
            pendingQuestion = (question, answerID)
        } else {
            answer(question, into: answerID)
        }
    }

    private func stopChat() {
        chatTask?.cancel()
        if let pending = pendingQuestion {
            pendingQuestion = nil
            updateAnswer(pending.answerID) { $0.status = .stopped }
        }
    }

    private func answer(_ question: String, into answerID: UUID) {
        guard let system = chatSystem else { return }
        guard let apiKey = settings.loadAPIKey(), !apiKey.isEmpty else {
            updateAnswer(answerID) { $0.status = .failed(TranslationError.missingAPIKey.localizedDescription) }
            return
        }
        let client = AnthropicClient(apiKey: apiKey, model: settings.claudeModel)
        let userMessage = PromptBuilder.chatUserMessage(question)
        let messages = chatHistory + [userMessage]
        Log.translation.info("Follow-up question \(self.chatHistory.count / 2 + 1) with \(client.model.apiID, privacy: .public): \(question.count) characters")
        Log.translation.debug("Chat system prompt:\n\(system, privacy: .public)")

        chatTask = Task { [weak self] in
            do {
                let reply = try await client.chat(system: system, messages: messages) { progress in
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        self?.updateAnswer(answerID) { $0.show(progress) }
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.chatHistory += [userMessage, PromptBuilder.chatAssistantMessage(reply.content)]
                self.updateAnswer(answerID) {
                    $0.show(reply.progress)
                    $0.status = .done
                }
            } catch {
                // Stopped (or the panel closed): keep what was written. The question isn't added
                // to the history, so the next one is asked as if this one hadn't been.
                let stopped = error is CancellationError || Task.isCancelled
                self?.updateAnswer(answerID) { answer in
                    if stopped {
                        answer.status = .stopped
                    } else if case TranslationError.refused = error {
                        answer.status = .failed("Claude declined to answer this question.")
                    } else {
                        answer.status = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func updateAnswer(_ id: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let i = panel.model.chatMessages.firstIndex(where: { $0.id == id }) else { return }
        change(&panel.model.chatMessages[i])
    }

    /// Shows a partial answer once its translation has started.
    private func showPartial(_ partial: TranslationResult) {
        guard !partial.translation.isEmpty else { return }
        // OCR lookups: "selected_text" comes first, so it's complete once the translation starts.
        if let read = partial.selectedText, !read.isEmpty, panel.model.original != read {
            panel.model.original = read
        }
        panel.model.isStreaming = true
        panel.model.state = .loaded(partial)
    }

    private func fail(_ error: Error) {
        panel.model.isStreaming = false
        if let pending = pendingQuestion {
            pendingQuestion = nil
            updateAnswer(pending.answerID) { $0.status = .failed("There's no translation to ask about.") }
        }
        panel.closeChatIfUnused()
        let suggestsSettings = (error as? TranslationError)?.suggestsSettings ?? false
        panel.model.state = .failed(message: error.localizedDescription, showSettings: suggestsSettings)
    }
}

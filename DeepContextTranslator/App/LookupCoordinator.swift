import AppKit

/// Turns a TextTarget from any trigger into a translation shown in the panel.
@MainActor
final class LookupCoordinator {
    static let maxCharacters = 3000

    private let settings: SettingsStore
    private let panel = PanelController()
    private var task: Task<Void, Never>?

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
        panel.onClose = { [weak self] in
            self?.task?.cancel()
            self?.task = nil
        }
    }

    func lookUp(_ target: TextTarget) {
        task?.cancel()

        let anchor = target.anchorRect.map { NSPoint(x: $0.maxX, y: $0.minY) } ?? NSEvent.mouseLocation
        // OCR lookups: Claude reads the word from the screenshot, so the on-device guess may change.
        let original = target.text.isEmpty ? "Reading the screen…" : target.text
        panel.show(original: original, isFromOCR: target.source == .ocr, ocrEngine: target.ocrEngine, near: anchor, showExplanation: settings.showExplanationByDefault)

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
                self?.panel.model.state = .loaded(result)
            } catch is CancellationError {
                // Panel closed or a new lookup started.
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(error)
            }
        }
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
        let suggestsSettings = (error as? TranslationError)?.suggestsSettings ?? false
        panel.model.state = .failed(message: error.localizedDescription, showSettings: suggestsSettings)
    }
}

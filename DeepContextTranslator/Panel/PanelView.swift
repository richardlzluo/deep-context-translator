import SwiftUI

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        ScrollView {
            content
                .padding(16)
                .frame(width: PanelLayout.width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                })
        }
        // Fill the window and keep the content pinned to the top. The window's height comes
        // from PanelController, which animates it; sizing the view here too would make the
        // content jump a frame ahead of the window.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onPreferenceChange(ContentHeightKey.self) { model.contentHeight = $0 }
    }

    /// The original is English text worth reading aloud, not the "Reading the screen…" placeholder.
    private var canSpeak: Bool {
        switch model.state {
        case .loaded: return true
        case .loading: return !model.isFromOCR
        case .failed: return !model.isFromOCR && !model.original.isEmpty
        }
    }

    /// e.g. "/ˈwɝ.ði/   \ˈwər-t͟hē\", from whichever of the two the answer has so far.
    private var pronunciation: String? {
        guard case .loaded(let result) = model.state else { return nil }
        let parts = [result.ipa, result.webster].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "   ")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(model.original)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                            .textSelection(.enabled)
                        if canSpeak {
                            SpeakButton(speaker: model.speaker, text: model.original)
                        }
                    }
                    if let pronunciation {
                        Text(pronunciation)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .help("Pronunciation: IPA (American English) and Merriam-Webster respelling")
                    }
                    if model.isFromOCR {
                        Label("Read from screen (OCR)", systemImage: "text.viewfinder")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("Read from the screen by \(model.ocrEngine ?? "OCR"), so it may contain mistakes.")
                    }
                }
                Spacer(minLength: 0)
                // Up here rather than under the result, so it doesn't change the height when it goes.
                if model.isStreaming {
                    ProgressView()
                        .controlSize(.mini)
                        .help("Still writing…")
                }
                Button(action: model.onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close (Esc)")
            }

            switch model.state {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Translating…").foregroundStyle(.secondary)
                }
            case .failed(let message, let showSettings):
                VStack(alignment: .leading, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    if showSettings {
                        Button("Open Settings", action: model.onOpenSettings)
                    }
                }
            case .loaded(let result):
                ResultView(result: result, showExplanation: $model.showExplanation)
            }
        }
        .onChange(of: model.showExplanation) { _, newValue in
            model.onToggleExplanation(newValue)
        }
    }
}

private struct ResultView: View {
    let result: TranslationResult
    @Binding var showExplanation: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(result.translation)
                .font(.title3.weight(.semibold))
                .textSelection(.enabled)

            if let sentence = result.sentenceTranslation {
                Section(title: "Sentence") {
                    Text(sentence).textSelection(.enabled)
                }
            }

            if !result.phrases.isEmpty {
                Section(title: "Phrases & idioms") {
                    ForEach(Array(result.phrases.enumerated()), id: \.offset) { _, phrase in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(phrase.phrase).fontWeight(.semibold)
                            if !phrase.meaning.isEmpty { Text(phrase.meaning) }
                            if !phrase.usage.isEmpty {
                                Text(phrase.usage)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }

            if result.structure != nil || result.explanation != nil {
                DisclosureGroup(isExpanded: $showExplanation) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let structure = result.structure {
                            Section(title: "Structure") {
                                Text(structure).textSelection(.enabled)
                            }
                        }
                        if let explanation = result.explanation {
                            Section(title: "Explanation") {
                                Text(explanation).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Structure & explanation")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Speaker button: reads the text aloud, or stops if it's already speaking.
private struct SpeakButton: View {
    @ObservedObject var speaker: Speaker
    let text: String

    var body: some View {
        Button { speaker.toggle(text) } label: {
            if speaker.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: speaker.isSpeaking ? "stop.circle" : "speaker.wave.2")
                    .font(.system(size: 12))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(speaker.isSpeaking || speaker.isLoading ? "Stop" : "Read aloud")
    }
}

/// A small titled group. Named to avoid clashing with SwiftUI.Section.
private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

import AppKit
import SwiftUI

/// Colours taken from the app icon: white on orange.
enum Brand {
    /// The chat drawer: a little lighter than the panel body.
    static let drawer = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.21, green: 0.14, blue: 0.10, alpha: 1)
            : NSColor(srgbRed: 1.0, green: 0.965, blue: 0.937, alpha: 1)
    })
    /// The icon's orange, used for the arc motif.
    static let orange = Color(red: 252 / 255, green: 123 / 255, blue: 39 / 255)
    /// A deeper orange for the header band, dark enough for white text on it.
    static let band = Color(red: 227 / 255, green: 98 / 255, blue: 28 / 255)
    /// The panel body: a light peach under the orange header; a deep warm brown in dark mode.
    static let paper = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.17, green: 0.11, blue: 0.08, alpha: 1)
            : NSColor(srgbRed: 1.0, green: 0.925, blue: 0.865, alpha: 1)
    })
    /// Orange for small text and rules on the panel body; adapts to light and dark mode.
    static let ink = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.60, blue: 0.36, alpha: 1)
            : NSColor(srgbRed: 0.72, green: 0.29, blue: 0.07, alpha: 1)
    })
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    @State private var headerHeight: CGFloat = 0
    @State private var bodyHeight: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            translationColumn
            if model.isChatOpen {
                drawerRule
                ChatDrawer(model: model)
            }
        }
        // Fill the window and keep the content pinned to the top. The window's size comes
        // from PanelController, which animates it; sizing the view here too would make the
        // content jump a frame ahead of the window.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Brand.paper)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .tint(Brand.ink)
        .onPreferenceChange(HeaderHeightKey.self) { headerHeight = $0; updateHeight() }
        .onPreferenceChange(ContentHeightKey.self) { bodyHeight = $0; updateHeight() }
    }

    private var drawerRule: some View {
        Rectangle().fill(Brand.ink.opacity(0.2)).frame(width: 1)
    }

    private var translationColumn: some View {
        VStack(spacing: 0) {
            // The header stays put while a long answer scrolls under it.
            header
                .frame(width: PanelLayout.width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: HeaderHeightKey.self, value: proxy.size.height)
                })
            ScrollView {
                content
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 18)
                    .frame(width: PanelLayout.width, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                    })
            }
        }
        .frame(width: PanelLayout.width)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func updateHeight() {
        model.contentHeight = headerHeight + bodyHeight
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

    // MARK: - Header

    /// White on orange, like the icon: the text being looked up, how to say it, and the controls.
    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.original)
                        .font(Self.originalFont(for: model.original))
                        .foregroundStyle(.white)
                        .lineLimit(4)
                        .textSelection(.enabled)
                    if canSpeak {
                        SpeakButton(speaker: model.speaker, text: model.original)
                    }
                }
                if let pronunciation {
                    Text(pronunciation)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .textSelection(.enabled)
                        .help("Pronunciation: IPA (American English) and Merriam-Webster respelling")
                }
                if model.isFromOCR {
                    Label("Read from screen", systemImage: "text.viewfinder")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                        .padding(.top, 4)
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
            if model.canChat || model.isChatOpen {
                ChatToggle(isOpen: model.isChatOpen, action: model.onToggleChat)
            }
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.white.opacity(0.18), in: Circle())
                .clickable("Close", action: model.onClose)
                .help("Close (Esc)")
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 13)
        .background(alignment: .trailing) { ArcMark() }
        .background(Brand.band)
        .clipped()
        // White spinner and selection highlight on the orange.
        .environment(\.colorScheme, .dark)
        .tint(.white)
    }

    /// Big for a word or short phrase, smaller for a sentence.
    private static func originalFont(for text: String) -> Font {
        text.count <= 32 ? .system(size: 20, weight: .semibold) : .system(size: 14, weight: .medium)
    }

    // MARK: - Body

    private var content: some View {
        Group {
            switch model.state {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Translating…").foregroundStyle(.secondary)
                }
            case .failed(let message, let showSettings):
                VStack(alignment: .leading, spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    if showSettings {
                        Text("Open Settings")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Brand.band, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .clickable("Open Settings", action: model.onOpenSettings)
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

/// The icon's open "C", drawn faintly and cut off by the header's right edge.
private struct ArcMark: View {
    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.9)
            .stroke(.white.opacity(0.16), style: StrokeStyle(lineWidth: 11, lineCap: .butt))
            .frame(width: 128, height: 128)
            .offset(x: 52)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct ResultView: View {
    let result: TranslationResult
    @Binding var showExplanation: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(result.translation)
                .font(result.translation.count <= 24
                      ? .system(size: 22, weight: .bold)
                      : .system(size: 16, weight: .semibold))
                .textSelection(.enabled)

            if let sentence = result.sentenceTranslation {
                Section(title: "In this sentence") {
                    Text(sentence).textSelection(.enabled)
                }
            }

            if !result.phrases.isEmpty {
                Section(title: "Phrases and idioms") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(result.phrases.enumerated()), id: \.offset) { _, phrase in
                            PhraseRow(phrase: phrase)
                        }
                    }
                }
            }

            if result.structure != nil || result.explanation != nil {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(showExplanation ? 90 : 0))
                        Text("Structure and explanation")
                            .font(.callout.weight(.semibold))
                    }
                    .foregroundStyle(Brand.ink)
                    .clickable("Structure and explanation") { showExplanation.toggle() }
                    .accessibilityValue(showExplanation ? "Expanded" : "Collapsed")

                    if showExplanation {
                        VStack(alignment: .leading, spacing: 12) {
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
                    }
                }
                .padding(.top, 2)
            }
        }
    }
}

/// A phrase with an orange rule down its side, like a stroke of the icon's "C".
private struct PhraseRow: View {
    let phrase: TranslationResult.Phrase

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Capsule()
                .fill(Brand.orange)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(phrase.phrase).fontWeight(.semibold)
                if !phrase.meaning.isEmpty { Text(phrase.meaning) }
                if !phrase.usage.isEmpty {
                    Text(phrase.usage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                }
            }
            .textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Speaker button: reads the text aloud, or stops if it's already speaking.
private struct SpeakButton: View {
    @ObservedObject var speaker: Speaker
    let text: String

    var body: some View {
        Group {
            if speaker.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: speaker.isSpeaking ? "stop.circle.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .clickable(speaker.isSpeaking || speaker.isLoading ? "Stop" : "Read aloud") { speaker.toggle(text) }
        .help(speaker.isSpeaking || speaker.isLoading ? "Stop" : "Read aloud")
    }
}

/// A small titled group. Named to avoid clashing with SwiftUI.Section.
private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.ink)
            content
        }
    }
}

private struct HeaderHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// A click target that is not a SwiftUI `Button`. The panel is key (so Esc works), and
    /// SwiftUI then focuses its buttons, drawing a ring and putting them in the Tab order,
    /// even with `.focusable(false)`. A tap gesture never takes focus. VoiceOver still sees a button.
    func clickable(_ label: String, action: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

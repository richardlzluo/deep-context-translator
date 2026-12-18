import AppKit
import SwiftUI

/// The header button that opens and closes the chat drawer.
struct ChatToggle: View {
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 10, weight: .semibold))
            Text("Ask")
                .font(.system(size: 11, weight: .bold))
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .foregroundStyle(isOpen ? Brand.band : .white)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(isOpen ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.18)), in: Capsule())
        .clickable(isOpen ? "Hide follow-up chat" : "Ask a follow-up question", action: action)
        .help(isOpen ? "Hide the follow-up chat" : "Ask Claude about this translation")
    }
}

/// Follow-up questions about the translation, in a drawer beside it.
struct ChatDrawer: View {
    @ObservedObject var model: PanelModel
    @FocusState private var fieldFocused: Bool

    static let suggestions = [
        "Give me more examples",
        "Are there other meanings?",
        "Is it formal or casual?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("FOLLOW-UP")
                    .font(.caption.weight(.semibold))
                    .kerning(0.6)
                    .foregroundStyle(Brand.ink)
                Spacer()
                if !model.chatMessages.isEmpty {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(width: 20, height: 20)
                        .clickable("Start over", action: model.onClearChat)
                        .help("Start the conversation over")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            Rectangle().fill(Brand.ink.opacity(0.15)).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if model.chatMessages.isEmpty {
                            emptyState
                        }
                        ForEach(model.chatMessages) { message in
                            ChatBubble(message: message).id(message.id)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.chatMessages) { _, messages in
                    guard let last = messages.last else { return }
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }

            inputBar
        }
        // Takes whatever width the panel has beyond the translation, when the learner widens it.
        .frame(minWidth: PanelLayout.chatWidth, maxWidth: .infinity, maxHeight: .infinity)
        .background(Brand.drawer)
        .onAppear { fieldFocused = true }
        .onChange(of: model.chatFocusRequest) { _, _ in fieldFocused = true }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask anything about this translation. Claude can search the web when it needs to.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Self.suggestions, id: \.self) { suggestion in
                Text(suggestion)
                    .font(.callout)
                    .foregroundStyle(Brand.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(Brand.ink.opacity(0.4), lineWidth: 1))
                    .clickable(suggestion) { model.sendChat(suggestion) }
            }
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask a question…", text: $model.chatDraft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(1...5)
                .focused($fieldFocused)
                .onSubmit { model.sendChat() }
                .padding(.vertical, 4)
            if model.isChatResponding {
                Image(systemName: "stop.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Brand.ink)
                    .clickable("Stop", action: model.onStopChat)
                    .help("Stop the answer")
            } else {
                let isEmpty = model.chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Brand.band.opacity(isEmpty ? 0.35 : 1))
                    .clickable("Send") { model.sendChat() }
                    .help("Send (Return)")
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Brand.ink.opacity(0.3), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

private struct ChatBubble: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Brand.band, in: UnevenRoundedRectangle(
                        topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4,
                        topTrailingRadius: 14, style: .continuous))
                    .environment(\.colorScheme, .dark)
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    Text(Self.markdown(message.text))
                        .font(.callout)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                status
                if !message.sources.isEmpty {
                    SourceList(sources: message.sources)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var status: some View {
        switch message.status {
        case .waiting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Thinking…").font(.caption).foregroundStyle(.secondary)
            }
        case .searching(let query):
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(query.isEmpty ? "Searching the web…" : "Searching the web for “\(query)”…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        case .stopped:
            Text("Stopped").font(.caption).foregroundStyle(.secondary)
        case .failed(let error):
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        case .done, .streaming:
            EmptyView()
        }
    }

    /// **Bold**, *italics* and links; line breaks kept.
    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// The pages an answer cited. Shown with every answer that used web search.
private struct SourceList: View {
    let sources: [ChatSource]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Sources")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Brand.ink)
            ForEach(sources, id: \.self) { source in
                HStack(spacing: 4) {
                    Image(systemName: "link").font(.system(size: 9))
                    Text(source.title).lineLimit(1).truncationMode(.tail)
                }
                .font(.caption)
                .foregroundStyle(Brand.ink)
                .clickable("Open \(source.title)") { NSWorkspace.shared.open(source.url) }
                .help(source.url.absoluteString)
            }
        }
    }
}

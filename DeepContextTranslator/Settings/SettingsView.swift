import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var updater: Updater

    @State private var apiKeyDraft = ""
    @State private var googleKeyDraft = ""
    @State private var googleKeyStatus: Status?
    @State private var status: Status?
    @State private var accessibilityTrusted = Permissions.isAccessibilityTrusted
    @State private var screenRecordingAllowed = Permissions.isScreenRecordingAllowed
    @State private var loginItemState = LoginItem.state
    @State private var loginItemError: String?
    @State private var googleVoices: [GoogleTextToSpeech.Voice] = []
    @State private var loadingVoices = false
    @State private var voicesError: String?
    @StateObject private var previewSpeaker = Speaker()

    private enum Status {
        case saved
        case removed
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                SecureField("API key",
                            text: $apiKeyDraft,
                            prompt: Text(settings.hasAPIKey ? "Saved. Paste a new key to replace it" : "sk-ant-…"))
                    .onSubmit(saveKey)

                HStack {
                    Button("Save Key", action: saveKey)
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if settings.hasAPIKey {
                        Button("Remove Key", role: .destructive, action: removeKey)
                    }
                    Spacer()
                    statusLabel(status)
                }
            } header: {
                Text("Anthropic")
            } footer: {
                Text("Create a key at console.anthropic.com. It's stored in the macOS Keychain and only sent to api.anthropic.com. For text read from the screen, a screenshot of the area around the pointer is sent too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                SecureField("Google API key",
                            text: $googleKeyDraft,
                            prompt: Text(settings.hasGoogleVisionKey ? "Saved. Paste a new key to replace it" : "AIza…"))
                    .onSubmit(saveGoogleKey)
                HStack {
                    Button("Save Key", action: saveGoogleKey)
                        .disabled(googleKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if settings.hasGoogleVisionKey {
                        Button("Remove Key", role: .destructive) {
                            do { try settings.removeGoogleVisionKey(); googleKeyStatus = .removed }
                            catch { googleKeyStatus = .failed(error.localizedDescription) }
                            googleVoices = []
                        }
                    }
                    Spacer()
                    statusLabel(googleKeyStatus)
                }
            } header: {
                Text("Google Cloud (optional)")
            } footer: {
                Text("Only needed if you choose Google Cloud Vision for OCR or Google Cloud for Speech below. One key covers both. Create it at console.cloud.google.com → APIs & Services → Credentials, and enable each API you use in the API Library. It's stored in the macOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { loginItemState != .off },
                    set: { isOn in
                        do {
                            try LoginItem.setEnabled(isOn)
                            loginItemError = nil
                        } catch {
                            loginItemError = error.localizedDescription
                        }
                        loginItemState = LoginItem.state
                    }))
                if loginItemState == .needsApproval {
                    HStack {
                        Label("Allow it in System Settings → General → Login Items.", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open…", action: LoginItem.openSystemSettings)
                    }
                }
                if let loginItemError {
                    Label(loginItemError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            } header: {
                Text("General")
            } footer: {
                Text("The app lives in the menu bar (top right of the screen), not the Dock. Open Settings from its menu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Check for updates automatically", isOn: $settings.automaticallyChecksForUpdates)
                HStack {
                    Text("Version \(UpdateInstaller.currentVersionString)")
                    Spacer()
                    updateStatusLabel
                    Button("Check Now") { updater.checkForUpdates(userInitiated: true) }
                        .disabled(updater.isBusy)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("New versions come from the releases of github.com/\(GitHubReleases.repository). The app checks once a day, asks before installing, then replaces itself and relaunches.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Translate into", selection: $settings.targetLanguage) {
                    ForEach(LanguageList.all, id: \.self) { language in
                        Text(language).tag(language)
                    }
                }
                Picker("Model", selection: $settings.claudeModel) {
                    ForEach(ClaudeModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                Toggle("Show explanation by default", isOn: $settings.showExplanationByDefault)
                Toggle("Open the follow-up chat with every lookup", isOn: $settings.opensChatAutomatically)
                    .help("Opens the Ask drawer beside the translation, so you can type a question at once. "
                          + "When it's off, click Ask in the panel's header.")
            } header: {
                Text("Translation")
            } footer: {
                Text(modelFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Key to hold", selection: $settings.holdKey) {
                    ForEach(HoldKey.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }
                LabeledContent("Hold for") {
                    HStack {
                        Slider(value: $settings.holdTimeMilliseconds, in: SettingsStore.holdTimeRange, step: 50)
                        Text("\(Int(settings.holdTimeMilliseconds)) ms")
                            .monospacedDigit()
                            .frame(width: 60, alignment: .trailing)
                    }
                }
            } header: {
                Text("Hold Key")
            } footer: {
                Text("Point at a word in any app and hold the key to translate it. To translate a phrase, select it and point at the selection. Pressing another key or clicking before then cancels. Needs Accessibility access. Pause it from the menu bar icon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Engine", selection: $settings.ocrEngine) {
                    ForEach(OCREngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                if settings.ocrEngine == .appleVision {
                    LabeledContent("Mode") {
                        if ScreenOCR.isVirtualMachine {
                            Label("Fast (this Mac is a virtual machine)", systemImage: "hare")
                                .foregroundStyle(.orange)
                        } else {
                            Label("Accurate", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                    .help("Apple Vision's accurate mode needs the Neural Engine, which virtual machines don't have.")
                }
            } header: {
                Text("Reading Text from the Screen (OCR)")
            } footer: {
                Text(ocrFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker("Voice engine", selection: $settings.speechEngine) {
                    ForEach(SpeechEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                if settings.speechEngine == .googleCloud {
                    if googleVoices.isEmpty {
                        LabeledContent("Voice") {
                            HStack {
                                Text(settings.googleVoice).foregroundStyle(.secondary)
                                if loadingVoices { ProgressView().controlSize(.small) }
                            }
                        }
                    } else {
                        Picker("Voice", selection: $settings.googleVoice) {
                            ForEach(googleVoices) { voice in
                                Text(voice.displayName).tag(voice.name)
                            }
                            if !googleVoices.contains(where: { $0.name == settings.googleVoice }) {
                                Text(settings.googleVoice).tag(settings.googleVoice)
                            }
                        }
                    }
                    if let voicesError {
                        Label(voicesError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .lineLimit(4)
                    }
                }
                HStack {
                    Spacer()
                    Button(previewSpeaker.isSpeaking || previewSpeaker.isLoading ? "Stop" : "Play Sample") {
                        previewSpeaker.toggle("Hold the key to translate a word. The panel shows what it means here.")
                    }
                }
            } header: {
                Text("Speech")
            } footer: {
                Text(speechFooter)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }


            Section {
                HStack {
                    Label(accessibilityTrusted ? "Accessibility: allowed" : "Accessibility: not allowed",
                          systemImage: accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(accessibilityTrusted ? Color.green : Color.orange)
                    Spacer()
                    if !accessibilityTrusted {
                        Button("Allow…") {
                            Permissions.requestAccessibility()
                            Permissions.openAccessibilitySettings()
                        }
                    }
                }
                HStack {
                    Label(screenRecordingAllowed ? "Screen Recording: allowed" : "Screen Recording: not allowed",
                          systemImage: screenRecordingAllowed ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(screenRecordingAllowed ? Color.green : Color.orange)
                    Spacer()
                    if !screenRecordingAllowed {
                        Button("Allow…") {
                            Permissions.requestScreenRecording()
                            Permissions.openScreenRecordingSettings()
                        }
                    }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("Accessibility lets the app read the text around your selection, so it can pick the right meaning, and watch for the hold key. Without it, the Services menu translates the selected text alone and the hold key is off.\n\nScreen Recording is optional. It lets the app read text it can't get any other way, such as words in images, videos and scanned PDFs (OCR). macOS may ask you to quit and reopen the app after you turn it on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            refreshPermissions()
            // The settings store lives as long as the app, so a strong reference is fine.
            let store = settings
            previewSpeaker.configuration = { store.speakerConfiguration }
        }
        .onDisappear { previewSpeaker.stop() }
        // Load Google's voice list when Google speech is chosen and a key is saved.
        .task(id: "\(settings.speechEngine.rawValue) \(settings.hasGoogleVisionKey)") { await loadGoogleVoices() }
        // macOS doesn't announce permission changes, so check again every second while Settings is open.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            refreshPermissions()
        }
        .formStyle(.grouped)
        // The form scrolls, so the window can be shorter than its content.
        // SettingsWindowController fits the window to the screen.
        .frame(width: 480)
        .frame(minHeight: 320, maxHeight: .infinity)
    }

    private var modelFooter: String {
        switch settings.claudeModel {
        case .haiku:
            return "Haiku costs $0.10 / $0.50 per million input/output tokens: a lookup costs about a tenth of a cent."
        case .opus:
            return "Opus is better with subtle meanings and idioms, at $4 / $20 per million input/output tokens: a lookup costs about a cent, and answers take a little longer."
        }
    }

    private var ocrFooter: String {
        let common = "Used for text the app can't read directly: images, videos, scanned PDFs."
        switch settings.ocrEngine {
        case .appleVision:
            return "\(common) Apple Vision runs on this Mac: free, fast, and nothing leaves your Mac. Unusual or decorative fonts may be misread, especially in fast mode, which is all a virtual machine can run."
        case .googleCloudVision:
            return "\(common) A screenshot of the area around the pointer is sent to Google. Fast and good with decorative fonts. Needs a Google Cloud API key with the Cloud Vision API enabled; the first 1,000 images a month are free. If Google fails, Apple Vision is used."
        case .claude:
            return "\(common) A screenshot of the area around the pointer goes to Claude with the translation request. The most accurate, especially with decorative fonts, but lookups take several seconds."
        }
    }

    private var speechFooter: String {
        switch settings.speechEngine {
        case .apple:
            return "The speaker button in the panel reads the English text aloud. macOS voices run on this Mac: free and private. For more natural ones, download an English (US) \"Enhanced\" or \"Premium\" voice in System Settings → Accessibility → Spoken Content → System Voice → Manage Voices."
        case .googleCloud:
            return "The text you play is sent to Google. Chirp 3 HD voices sound the most natural. Needs the Cloud Text-to-Speech API enabled for your Google Cloud key; Google has a monthly free allowance (see its pricing page). If Google fails, the macOS voice is used."
        }
    }

    private func loadGoogleVoices() async {
        voicesError = nil
        guard settings.speechEngine == .googleCloud else { return }
        guard let key = settings.loadGoogleVisionKey(), !key.isEmpty else {
            googleVoices = []
            voicesError = "Save a Google Cloud API key at the top of Settings, under Anthropic, to choose a voice."
            return
        }
        loadingVoices = true
        defer { loadingVoices = false }
        do {
            googleVoices = try await GoogleTextToSpeech(apiKey: key).voices()
            Log.speech.info("Google Text-to-Speech: \(googleVoices.count) en-US voices")
        } catch is CancellationError {
        } catch {
            googleVoices = []
            voicesError = "Couldn't load Google's voices: \(error.localizedDescription)"
            Log.speech.error("Couldn't load Google voices: \(error.localizedDescription, privacy: .public)")
        }
    }

    @ViewBuilder
    private var updateStatusLabel: some View {
        switch updater.status {
        case .checking:
            ProgressView().controlSize(.small)
        case .installing(let version):
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("Installing \(version)…").foregroundStyle(.secondary)
            }
        case .available(let version):
            Label("\(version) available", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.blue)
        case .failed(let message):
            Label("Check failed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .help(message)
        case .upToDate, .idle:
            if let last = settings.lastUpdateCheck {
                Text("Checked \(last.formatted(.relative(presentation: .named)))")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func saveGoogleKey() {
        do {
            try settings.saveGoogleVisionKey(googleKeyDraft)
            googleKeyDraft = ""
            googleKeyStatus = .saved
            Task { await loadGoogleVoices() }
        } catch {
            googleKeyStatus = .failed(error.localizedDescription)
        }
    }

    @ViewBuilder
    private func statusLabel(_ status: Status?) -> some View {
        switch status {
        case .saved:
            Label("Saved", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .removed:
            Label("Removed", systemImage: "trash")
                .foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .lineLimit(2)
        case nil:
            EmptyView()
        }
    }

    private func refreshPermissions() {
        accessibilityTrusted = Permissions.isAccessibilityTrusted
        screenRecordingAllowed = Permissions.isScreenRecordingAllowed
        loginItemState = LoginItem.state
    }

    private func saveKey() {
        do {
            try settings.saveAPIKey(apiKeyDraft)
            apiKeyDraft = ""
            status = .saved
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func removeKey() {
        do {
            try settings.removeAPIKey()
            status = .removed
        } catch {
            status = .failed(error.localizedDescription)
        }
    }
}

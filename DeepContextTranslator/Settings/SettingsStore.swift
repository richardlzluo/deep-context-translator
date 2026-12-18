import Combine
import Foundation

/// App settings. Ordinary preferences live in UserDefaults; the API key lives
/// in the Keychain and is never kept in memory longer than needed.
@MainActor
final class SettingsStore: ObservableObject {
    private enum Keys {
        static let targetLanguage = "targetLanguage"
        static let showExplanationByDefault = "showExplanationByDefault"
        static let opensChatAutomatically = "opensChatAutomatically"
        static let holdKey = "holdKey"
        static let holdTimeMilliseconds = "holdTimeMilliseconds"
        static let ocrEngine = "ocrEngine"
        static let claudeModel = "claudeModel"
        static let speechEngine = "speechEngine"
        static let googleVoice = "googleVoice"
        static let automaticallyChecksForUpdates = "automaticallyChecksForUpdates"
        static let skippedUpdateVersion = "skippedUpdateVersion"
        static let lastUpdateCheck = "lastUpdateCheck"
    }

    private static let keychainService = "com.richardluo.DeepContextTranslator"
    private static let apiKeyAccount = "anthropic_api_key"
    private static let googleVisionKeyAccount = "google_vision_api_key"

    private let defaults: UserDefaults
    private let keychain: KeychainStore

    @Published var targetLanguage: String {
        didSet { defaults.set(targetLanguage, forKey: Keys.targetLanguage) }
    }

    @Published var showExplanationByDefault: Bool {
        didSet { defaults.set(showExplanationByDefault, forKey: Keys.showExplanationByDefault) }
    }
    /// Open the follow-up chat drawer with every lookup.
    @Published var opensChatAutomatically: Bool {
        didSet { defaults.set(opensChatAutomatically, forKey: Keys.opensChatAutomatically) }
    }

    /// The modifier key to hold for a lookup (SPEC §3.2).
    @Published var holdKey: HoldKey {
        didSet { defaults.set(holdKey.rawValue, forKey: Keys.holdKey) }
    }

    /// How long the key must be held, 200–1000 ms.
    @Published var holdTimeMilliseconds: Double {
        didSet { defaults.set(holdTimeMilliseconds, forKey: Keys.holdTimeMilliseconds) }
    }

    static let holdTimeRange: ClosedRange<Double> = 200...1000
    static let defaultHoldTimeMilliseconds: Double = 400

    var holdTime: TimeInterval { holdTimeMilliseconds / 1000 }

    /// Which Claude model translates.
    @Published var claudeModel: ClaudeModel {
        didSet { defaults.set(claudeModel.rawValue, forKey: Keys.claudeModel) }
    }

    /// What reads text from the screen (OCR).
    @Published var ocrEngine: OCREngine {
        didSet { defaults.set(ocrEngine.rawValue, forKey: Keys.ocrEngine) }
    }

    /// What reads text aloud from the speaker button.
    @Published var speechEngine: SpeechEngine {
        didSet { defaults.set(speechEngine.rawValue, forKey: Keys.speechEngine) }
    }

    /// The Google Cloud Text-to-Speech voice, e.g. "en-US-Chirp3-HD-Charon".
    @Published var googleVoice: String {
        didSet { defaults.set(googleVoice, forKey: Keys.googleVoice) }
    }

    /// What the speaker button needs. Reads the Google key from the Keychain each time.
    var speakerConfiguration: Speaker.Configuration {
        Speaker.Configuration(engine: speechEngine,
                              googleAPIKey: speechEngine == .googleCloud ? loadGoogleVisionKey() : nil,
                              googleVoice: googleVoice)
    }

    /// Check GitHub for a new release once a day.
    @Published var automaticallyChecksForUpdates: Bool {
        didSet { defaults.set(automaticallyChecksForUpdates, forKey: Keys.automaticallyChecksForUpdates) }
    }

    /// The version you chose "Skip This Version" for; automatic checks don't offer it again.
    var skippedUpdateVersion: String? {
        get { defaults.string(forKey: Keys.skippedUpdateVersion) }
        set { defaults.set(newValue, forKey: Keys.skippedUpdateVersion) }
    }

    @Published var lastUpdateCheck: Date? {
        didSet { defaults.set(lastUpdateCheck, forKey: Keys.lastUpdateCheck) }
    }

    @Published private(set) var hasAPIKey: Bool
    @Published private(set) var hasGoogleVisionKey: Bool

    init(defaults: UserDefaults = .standard) {
        let keychain = KeychainStore(service: Self.keychainService)
        self.defaults = defaults
        self.keychain = keychain
        targetLanguage = defaults.string(forKey: Keys.targetLanguage) ?? LanguageList.defaultLanguage
        showExplanationByDefault = defaults.object(forKey: Keys.showExplanationByDefault) as? Bool ?? true
        opensChatAutomatically = defaults.object(forKey: Keys.opensChatAutomatically) as? Bool ?? true
        holdKey = defaults.string(forKey: Keys.holdKey).flatMap(HoldKey.init(rawValue:)) ?? .default
        let storedHoldTime = defaults.object(forKey: Keys.holdTimeMilliseconds) as? Double ?? Self.defaultHoldTimeMilliseconds
        holdTimeMilliseconds = min(max(storedHoldTime, Self.holdTimeRange.lowerBound), Self.holdTimeRange.upperBound)

        claudeModel = defaults.string(forKey: Keys.claudeModel).flatMap(ClaudeModel.init(rawValue:)) ?? .default
        ocrEngine = defaults.string(forKey: Keys.ocrEngine).flatMap(OCREngine.init(rawValue:)) ?? .default
        speechEngine = defaults.string(forKey: Keys.speechEngine).flatMap(SpeechEngine.init(rawValue:)) ?? .default
        googleVoice = defaults.string(forKey: Keys.googleVoice) ?? GoogleTextToSpeech.defaultVoice
        automaticallyChecksForUpdates = defaults.object(forKey: Keys.automaticallyChecksForUpdates) as? Bool ?? true
        lastUpdateCheck = defaults.object(forKey: Keys.lastUpdateCheck) as? Date

        hasAPIKey = !((try? keychain.read(account: Self.apiKeyAccount)) ?? nil ?? "").isEmpty
        hasGoogleVisionKey = !((try? keychain.read(account: Self.googleVisionKeyAccount)) ?? nil ?? "").isEmpty
    }

    // MARK: - Google Cloud Vision key

    func loadGoogleVisionKey() -> String? {
        (try? keychain.read(account: Self.googleVisionKeyAccount)) ?? nil
    }

    /// Saves the key, or removes it if `key` is blank.
    func saveGoogleVisionKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try removeGoogleVisionKey()
        } else {
            try keychain.save(trimmed, account: Self.googleVisionKeyAccount)
            hasGoogleVisionKey = true
        }
    }

    func removeGoogleVisionKey() throws {
        try keychain.delete(account: Self.googleVisionKeyAccount)
        hasGoogleVisionKey = false
    }

    // MARK: - Anthropic key

    /// Reads the API key from the Keychain. Returns nil if none is saved.
    func loadAPIKey() -> String? {
        do {
            return try keychain.read(account: Self.apiKeyAccount)
        } catch {
            return nil
        }
    }

    /// Saves the key, or removes it if `key` is blank.
    func saveAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try removeAPIKey()
        } else {
            try keychain.save(trimmed, account: Self.apiKeyAccount)
            hasAPIKey = true
        }
    }

    func removeAPIKey() throws {
        try keychain.delete(account: Self.apiKeyAccount)
        hasAPIKey = false
    }
}

import AVFoundation
import Combine

/// Reads English text aloud, with the macOS voices or Google Cloud Text-to-Speech (Settings → Speech).
/// If Google fails, it speaks with the macOS voice instead and logs why.
@MainActor
final class Speaker: NSObject, ObservableObject {
    struct Configuration {
        var engine: SpeechEngine = .apple
        var googleAPIKey: String?
        var googleVoice: String = GoogleTextToSpeech.defaultVoice
    }

    /// Fetching audio from Google.
    @Published private(set) var isLoading = false
    @Published private(set) var isSpeaking = false

    /// Read at every click, so changes in Settings apply straight away.
    var configuration: () -> Configuration = { Configuration() }

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var fetchTask: Task<Void, Never>?
    /// Recent Google audio, so clicking again doesn't pay for the same audio twice.
    private var cache: [String: Data] = [:]
    private var cacheOrder: [String] = []
    private static let cacheLimit = 30

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Speaks `text`, or stops if it's already speaking or loading.
    func toggle(_ text: String) {
        if isSpeaking || isLoading {
            stop()
        } else {
            speak(text)
        }
    }

    func speak(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stop()
        let config = configuration()
        if config.engine == .googleCloud, let key = config.googleAPIKey, !key.isEmpty {
            speakWithGoogle(text, key: key, voice: config.googleVoice)
        } else {
            if config.engine == .googleCloud {
                Log.speech.info("Google Text-to-Speech is selected but no Google Cloud API key is saved; using the macOS voice")
            }
            speakWithApple(text)
        }
    }

    func stop() {
        fetchTask?.cancel()
        fetchTask = nil
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
        isLoading = false
        isSpeaking = false
    }

    // MARK: - Google

    private func speakWithGoogle(_ text: String, key: String, voice: String) {
        let cacheKey = voice + "\n" + text
        if let audio = cache[cacheKey] {
            play(audio, fallbackText: text)
            return
        }
        isLoading = true
        let client = GoogleTextToSpeech(apiKey: key)
        fetchTask = Task { [weak self] in
            do {
                let started = Date()
                let audio = try await client.synthesize(text, voice: voice)
                guard let self, !Task.isCancelled else { return }
                Log.speech.info("Google Text-to-Speech (\(voice, privacy: .public)): \(text.count) characters, \(audio.count / 1024) KB in \(String(format: "%.2f s", Date().timeIntervalSince(started)), privacy: .public)")
                self.remember(audio, for: cacheKey)
                self.isLoading = false
                self.play(audio, fallbackText: text)
            } catch is CancellationError {
            } catch {
                guard let self, !Task.isCancelled else { return }
                Log.speech.error("Google Text-to-Speech failed (\(error.localizedDescription, privacy: .public)); using the macOS voice")
                self.isLoading = false
                self.speakWithApple(text)
            }
        }
    }

    private func play(_ audio: Data, fallbackText: String) {
        do {
            let player = try AVAudioPlayer(data: audio)
            player.delegate = self
            self.player = player
            isSpeaking = player.play()
            if !isSpeaking { speakWithApple(fallbackText) }
        } catch {
            Log.speech.error("Couldn't play Google's audio (\(error.localizedDescription, privacy: .public)); using the macOS voice")
            speakWithApple(fallbackText)
        }
    }

    private func remember(_ audio: Data, for key: String) {
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = audio
        while cacheOrder.count > Self.cacheLimit {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    // MARK: - macOS voices

    private func speakWithApple(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.appleVoice
        // A little slower than normal, for learners.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
        isSpeaking = true
        Log.speech.info("Speaking \(text.count) characters with \(utterance.voice?.name ?? "the default voice", privacy: .public)")
    }

    /// The best installed American English voice: premium, then enhanced, then the default.
    private static var appleVoice: AVSpeechSynthesisVoice? {
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
        return english.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    private func finished() {
        isSpeaking = synthesizer.isSpeaking || (player?.isPlaying ?? false)
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished() }
    }
}

extension Speaker: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finished() }
    }
}

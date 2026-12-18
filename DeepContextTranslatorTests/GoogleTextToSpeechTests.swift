import XCTest
@testable import DeepContextTranslator

final class GoogleTextToSpeechTests: XCTestCase {
    func testVoicesAreEnglishWithChirpHDFirst() {
        let json = """
        {"voices": [
          {"languageCodes": ["en-US"], "name": "en-US-Standard-B", "ssmlGender": "MALE", "naturalSampleRateHertz": 24000},
          {"languageCodes": ["en-US"], "name": "en-US-Chirp3-HD-Kore", "ssmlGender": "FEMALE", "naturalSampleRateHertz": 24000},
          {"languageCodes": ["en-GB"], "name": "en-GB-Chirp3-HD-Puck", "ssmlGender": "MALE"},
          {"languageCodes": ["en-US"], "name": "en-US-Chirp3-HD-Charon", "ssmlGender": "MALE"}
        ]}
        """
        let voices = GoogleTextToSpeech.sortedVoices(from: Data(json.utf8))
        XCTAssertEqual(voices.map(\.name), ["en-US-Chirp3-HD-Charon", "en-US-Chirp3-HD-Kore", "en-US-Standard-B"])
        XCTAssertEqual(voices.map(\.displayName), ["Charon (male)", "Kore (female)", "Standard-B (male)"])
    }

    func testBadVoiceListIsEmpty() {
        XCTAssertTrue(GoogleTextToSpeech.sortedVoices(from: Data("nope".utf8)).isEmpty)
    }

    func testErrorMessage() {
        let json = #"{"error": {"code": 403, "message": "Cloud Text-to-Speech API has not been used in project 1 before or it is disabled.", "status": "PERMISSION_DENIED"}}"#
        XCTAssertEqual(GoogleTextToSpeech.errorMessage(in: Data(json.utf8)),
                       "Cloud Text-to-Speech API has not been used in project 1 before or it is disabled.")
    }
}

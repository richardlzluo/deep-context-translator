import os

/// Logs show in Xcode's console while running from Xcode, and in Console.app
/// (filter by subsystem "com.richardluo.DeepContextTranslator").
enum Log {
    static let translation = Logger(subsystem: "com.richardluo.DeepContextTranslator", category: "translation")
    static let acquisition = Logger(subsystem: "com.richardluo.DeepContextTranslator", category: "acquisition")
    static let services = Logger(subsystem: "com.richardluo.DeepContextTranslator", category: "services")
    static let holdKey = Logger(subsystem: "com.richardluo.DeepContextTranslator", category: "holdKey")
    static let speech = Logger(subsystem: "com.richardluo.DeepContextTranslator", category: "speech")
    static let updates = Logger(subsystem: "com.richardluo.DeepContextTranslator", category: "updates")
}

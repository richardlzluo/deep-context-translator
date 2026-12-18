import AppKit

/// Handles Services menu → "Deep Context Translate".
/// The menu item is declared under NSServices in project.yml; NSMessage
/// "translateSelection" maps to the method below (selector translateSelection:userData:error:).
@MainActor
final class ServicesProvider: NSObject {
    private let onText: (String) -> Void

    init(onText: @escaping (String) -> Void) {
        self.onText = onText
    }

    @objc func translateSelection(_ pboard: NSPasteboard,
                                  userData: String?,
                                  error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let text = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        Log.services.info("Service invoked with \(text.count) characters")
        guard !text.isEmpty else {
            error.pointee = "No text was selected." as NSString
            return
        }
        onText(text)
    }
}

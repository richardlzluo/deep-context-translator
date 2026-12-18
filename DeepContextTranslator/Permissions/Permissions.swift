import AppKit
import ApplicationServices

/// Status of the macOS privacy permissions the app uses.
enum Permissions {
    /// Accessibility: needed to read text around the selection and for the hold key's event tap.
    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt that adds this app to the Accessibility list, if it isn't trusted yet.
    static func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Screen Recording: needed only for OCR, the fallback that reads text from the screen.
    static var isScreenRecordingAllowed: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Shows the system prompt that adds this app to the Screen Recording list, if it isn't allowed yet.
    /// macOS only shows it once per app; after that it does nothing.
    static func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

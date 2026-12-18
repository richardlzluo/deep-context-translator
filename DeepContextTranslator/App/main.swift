import AppKit

// Plain AppKit entry point. A SwiftUI `App` would make the Settings window
// awkward to open from a menu bar item on macOS 14, so the app manages its own windows.
// main.swift always runs on the main thread; assumeIsolated tells the compiler so.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate() // app.delegate is weak; this local lives until run() returns
    app.delegate = delegate
    app.run()
}

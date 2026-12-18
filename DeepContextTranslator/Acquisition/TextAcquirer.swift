import AppKit

/// Turns a trigger into a TextTarget: finds where the text came from and reads
/// the surrounding text (§5 of the spec): the Accessibility API first, then OCR (M5).
@MainActor
final class TextAcquirer {
    private let reader = AXReader()
    private let ocr = ScreenOCR()
    private let settings: SettingsStore
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    /// The most recent app other than this one to become active.
    private var lastOtherApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?

    init(settings: SettingsStore) {
        self.settings = settings
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastOtherApp = front
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app, app.processIdentifier != self.ownPID else { return }
                self.lastOtherApp = app
                self.prepareIfTrusted(app)
            }
        }
    }

    private static func sourceApp(_ app: NSRunningApplication) -> SourceApp {
        SourceApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                  bundleURL: app.bundleURL, name: app.localizedName)
    }

    /// Switches on Chromium/Electron accessibility early (see AXReader.prepare).
    private func prepareIfTrusted(_ app: NSRunningApplication) {
        guard Permissions.isAccessibilityTrusted else { return }
        let source = Self.sourceApp(app)
        Task { [reader] in await reader.prepare(source) }
    }

    /// The app the user is reading in. Invoking a service can make macOS report this app as
    /// frontmost, so in that case use the last other app that was active.
    private func sourceApp() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ownPID { return front }
        Log.acquisition.info("Frontmost app is \(front?.localizedName ?? "none", privacy: .public); using the last other app, \(self.lastOtherApp?.localizedName ?? "none", privacy: .public)")
        guard let last = lastOtherApp, !last.isTerminated else { return nil }
        return last
    }

    /// Services menu: macOS hands us only the selected string. We read the source app's
    /// focused element to find the text around the selection.
    func target(forServicesText text: String) async -> TextTarget {
        var target = TextTarget(text: text, source: .services)

        guard let app = sourceApp() else {
            Log.acquisition.info("No source app found: translating without surrounding text")
            return target
        }
        target.appBundleID = app.bundleIdentifier

        let source = Self.sourceApp(app)
        let started = Date()
        if Permissions.isAccessibilityTrusted {
            Log.acquisition.info("Reading surrounding text from \(source.name ?? "?", privacy: .public) (\(source.bundleID ?? "?", privacy: .public))")
            if let reading = await reader.readSelection(in: source) {
                if let located = ContextExtractor.locate(text, in: reading.around) {
                    fill(&target, from: located, bounds: reading.bounds, via: reading.method.rawValue,
                         appName: source.name, started: started)
                    return target
                }
                Log.acquisition.info("Selection read from \(source.name ?? "?", privacy: .public) doesn't match the Services text; ignoring it")
            }
        } else {
            Log.acquisition.info("Accessibility access not granted: can't read the text around the selection")
        }

        // OCR: look for the selected text on screen around the pointer (SPEC §5.3).
        let point = ScreenGeometry.axPoint(fromCocoa: NSEvent.mouseLocation)
        if let result = await ocr.recognize(around: point, with: recognizer()) {
            if let located = OCRLayout.locate(text, near: point, lines: result.lines) {
                fill(&target, from: located.around, bounds: located.bounds, via: "OCR", appName: source.name, started: started)
                return target
            }
            Log.acquisition.info("OCR: the selected text isn't on screen around the pointer")
        }
        Log.acquisition.info("Translating without surrounding text")
        return target
    }

    /// Hold key (SPEC §5.1–5.2): the word closest to the mouse pointer, or the selection if
    /// the pointer is on it. If nothing readable is under the pointer, falls back to the
    /// frontmost app's selection, then to reading the screen (OCR). Nil if none of them works.
    func targetForHoldKey() async -> TextTarget? {
        guard Permissions.isAccessibilityTrusted else {
            Log.acquisition.info("Hold key: Accessibility access not granted")
            return nil
        }
        let started = Date()

        // 1. Under the pointer.
        let point = ScreenGeometry.axPoint(fromCocoa: NSEvent.mouseLocation)
        if let reading = await reader.readUnderPointer(at: point),
           let trimmed = ContextExtractor.trimmingSelectionWhitespace(reading.around) {
            let text = (trimmed.text as NSString).substring(with: trimmed.selection)
            var target = TextTarget(text: text, source: reading.isSelection ? .axSelection : .axUnderCursor,
                                    appBundleID: reading.source.bundleID)
            Log.acquisition.info("Hold key: \(reading.isSelection ? "selection under the pointer" : "word under the pointer", privacy: .public) in \(reading.source.name ?? "?", privacy: .public)")
            fill(&target, from: trimmed, bounds: reading.bounds, via: reading.method.rawValue,
                 appName: reading.source.name, started: started)
            return target
        }

        // 2. and 3.
        if let target = await frontmostSelection(near: point, started: started) { return target }
        return await ocrTarget(at: point, started: started)
    }

    /// Hold key, step 2: the frontmost app's selection.
    private func frontmostSelection(near point: CGPoint, started: Date) async -> TextTarget? {
        // 2. The frontmost app's selection, for apps that can't report positions. A selection
        //    whose position is known counts only if the pointer is on it: otherwise holding the
        //    key over an image in Chrome would translate the address bar ("bsky.app"), which
        //    keeps its text selected, instead of reading the image (OCR).
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ownPID else {
            Log.acquisition.info("Hold key: nothing under the pointer, and no other app is frontmost")
            return nil
        }
        let source = Self.sourceApp(app)
        Log.acquisition.info("Hold key: nothing readable under the pointer; trying the selection in \(source.name ?? "?", privacy: .public)")
        guard let reading = await reader.readSelection(in: source),
              let trimmed = ContextExtractor.trimmingSelectionWhitespace(reading.around) else {
            Log.acquisition.info("Hold key: no selection in \(source.name ?? "?", privacy: .public) either")
            return nil
        }
        if let bounds = reading.bounds, bounds.width > 0 || bounds.height > 0,
           !AXReader.isNear(point, bounds.insetBy(dx: -2, dy: -2)) {
            Log.acquisition.info("Hold key: the selection in \(source.name ?? "?", privacy: .public) (\(trimmed.selection.length) characters) isn't under the pointer; ignoring it")
            return nil
        }
        let text = (trimmed.text as NSString).substring(with: trimmed.selection)
        var target = TextTarget(text: text, source: .axSelection, appBundleID: app.bundleIdentifier)
        fill(&target, from: trimmed, bounds: reading.bounds, via: reading.method.rawValue, appName: source.name, started: started)
        return target
    }

    /// Which engine recognises the text, from Settings. Claude lookups use Apple Vision for the
    /// first reading and the anchor, then Claude reads the screenshot itself.
    private func recognizer() -> ScreenOCR.Recognizer {
        guard settings.ocrEngine == .googleCloudVision else { return .apple }
        guard let key = settings.loadGoogleVisionKey(), !key.isEmpty else {
            Log.acquisition.info("OCR: Google Cloud Vision is selected but has no API key (Settings); using Apple Vision")
            return .apple
        }
        return .google(apiKey: key)
    }

    /// Hold key, step 3: read the screen around the pointer (SPEC §3.3) with the engine chosen
    /// in Settings.
    private func ocrTarget(at point: CGPoint, started: Date) async -> TextTarget? {
        let app = ScreenOCR.appAt(point)
        let engine = settings.ocrEngine
        Log.acquisition.info("Hold key: trying OCR (\(engine.rawValue, privacy: .public)) under the pointer in \(app?.localizedName ?? "?", privacy: .public)")
        guard let result = await ocr.recognize(around: point, with: recognizer()) else { return nil }

        guard engine == .claude else {
            // Apple or Google: the recognised word is the target.
            guard let reading = OCRLayout.reading(at: point, lines: result.lines) else {
                Log.acquisition.info("OCR: no recognised word under the pointer; nothing to look up")
                return nil
            }
            let text = (reading.around.text as NSString).substring(with: reading.around.selection)
            var target = TextTarget(text: text, source: .ocr, appBundleID: app?.bundleIdentifier)
            target.ocrEngine = result.engine
            Log.acquisition.info("Hold key: OCR word under the pointer")
            fill(&target, from: reading.around, bounds: reading.bounds, via: "OCR", appName: app?.localizedName, started: started)
            return target
        }

        // Claude: on-device OCR gives a first reading and the anchor; the marked screenshot goes
        // to Claude, which reads the word itself, since on-device OCR misreads decorative fonts.
        guard let png = ScreenOCR.markedPNG(of: result.image, region: result.region, pointer: point) else {
            Log.acquisition.error("OCR: couldn't encode the screenshot")
            return nil
        }

        var target = TextTarget(text: "", source: .ocr, appBundleID: app?.bundleIdentifier)
        target.screenshotPNG = png
        target.ocrEngine = "Claude, from a screenshot (first guess by \(result.engine))"
        if let reading = OCRLayout.reading(at: point, lines: result.lines) {
            target.text = (reading.around.text as NSString).substring(with: reading.around.selection)
            Log.acquisition.info("Hold key: on-device OCR word under the pointer; Claude will check it against the screenshot")
            fill(&target, from: reading.around, bounds: reading.bounds, via: "OCR", appName: app?.localizedName, started: started)
        } else {
            // Decorative text is exactly what on-device OCR misses, so let Claude look anyway.
            Log.acquisition.info("Hold key: on-device OCR found no word under the pointer; Claude will read the screenshot")
        }
        return target
    }

    /// Adds the sentence, nearby and broader context and the anchor rectangle.
    private func fill(_ target: inout TextTarget, from located: TextAroundSelection, bounds: CGRect?,
                      via method: String, appName: String?, started: Date) {
        let context = ContextExtractor.context(in: located)
        target.sentence = context.sentence
        target.nearbyContext = context.nearby
        target.broaderContext = context.broader
        target.anchorRect = bounds.flatMap(ScreenGeometry.cocoaRect(fromAX:))

        let ms = Int(Date().timeIntervalSince(started) * 1000)
        Log.acquisition.info("""
            Context from \(appName ?? "?", privacy: .public) via \(method, privacy: .public) in \(ms) ms: \
            sentence \(context.sentence?.count ?? 0), nearby \(context.nearby?.count ?? 0), \
            broader \(context.broader?.count ?? 0) characters
            """)
    }
}

enum ScreenGeometry {
    /// Converts a Cocoa screen point (origin bottom left) to Accessibility coordinates (origin top left of the main display).
    @MainActor
    static func axPoint(fromCocoa point: CGPoint) -> CGPoint {
        guard let main = NSScreen.screens.first else { return point }
        return CGPoint(x: point.x, y: main.frame.maxY - point.y)
    }

    /// Converts an Accessibility rectangle (origin top left of the main display, y down)
    /// to Cocoa screen coordinates (origin bottom left, y up). Nil if it's empty or off screen.
    @MainActor
    static func cocoaRect(fromAX rect: CGRect) -> CGRect? {
        guard rect.width > 0 || rect.height > 0, let main = NSScreen.screens.first else { return nil }
        let converted = CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        guard NSScreen.screens.contains(where: { $0.frame.intersects(converted) }) else { return nil }
        return converted
    }
}

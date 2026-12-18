import AppKit
import ApplicationServices

/// The app a lookup came from. Plain values, so it can cross into the AXReader actor.
struct SourceApp: Sendable {
    var pid: pid_t
    var bundleID: String?
    var bundleURL: URL?
    var name: String?
}

/// Result of reading the selection through the Accessibility API.
struct AXSelectionReading: Sendable {
    enum Method: String, Sendable {
        /// The focused element's whole text (`AXValue`) plus `AXSelectedTextRange`: TextEdit, Notes, text fields.
        case value
        /// WebKit/Chromium text markers: Safari pages, Mail messages, Chrome.
        case textMarkers
    }

    var around: TextAroundSelection
    /// Screen rectangle of the selection in Accessibility coordinates (origin top left of the main display).
    var bounds: CGRect?
    var method: Method
}

/// Result of reading the text under the mouse pointer (hold key).
struct AXPointerReading: Sendable {
    /// `around.selection` is the word under the pointer, or the user's selection if the pointer is on it.
    var around: TextAroundSelection
    var isSelection: Bool
    /// Screen rectangle of the word or selection, in Accessibility coordinates, if the app reports it.
    var bounds: CGRect?
    var method: AXSelectionReading.Method
    var source: SourceApp
}

/// Reads the selection and the text around it from another app.
/// An actor, so the (blocking, cross-process) Accessibility calls stay off the main thread.
actor AXReader {
    /// Chromium-based browsers only build their accessibility tree when asked to.
    private static let chromiumBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera", "company.thebrowser.Browser",
    ]

    /// Electron apps already switched into full accessibility mode, by process ID.
    private var electronPIDs: Set<pid_t> = []

    /// Called when an app becomes active, so Chromium/Electron apps have built their
    /// accessibility tree by the time the user looks something up.
    func prepare(_ source: SourceApp) {
        enableWebAccessibilityIfNeeded(AXUIElementCreateApplication(source.pid), source: source)
    }

    func readSelection(in source: SourceApp) async -> AXSelectionReading? {
        let app = AXUIElementCreateApplication(source.pid)
        // A hung app shouldn't hang the lookup. Applies to every call on elements of this app.
        // Web content (Safari, Mail) lives in a helper process and can answer more slowly.
        AXUIElementSetMessagingTimeout(app, 0.5)
        let justEnabled = enableWebAccessibilityIfNeeded(app, source: source)

        if let reading = readSelection(app: app, source: source) { return reading }
        guard justEnabled else { return nil }

        // The app is building its accessibility tree right now (Chrome takes a second or two).
        // Poll for up to 2.5 s.
        Log.acquisition.info("Waiting for \(source.name ?? "?", privacy: .public) to build its accessibility tree")
        let started = Date()
        while Date().timeIntervalSince(started) < 2.5 {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return nil }
            if let reading = readSelection(app: app, source: source) {
                Log.acquisition.info("Tree ready after \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                return reading
            }
        }
        Log.acquisition.info("Gave up waiting for the accessibility tree")
        return nil
    }

    private func readSelection(app: AXUIElement, source: SourceApp) -> AXSelectionReading? {

        // 1. The focused element: works for TextEdit, Notes, text fields, Safari pages.
        //    Chrome may not report focus on its app element while another app is active,
        //    so also ask the system-wide element, as long as it belongs to the same app.
        var focused = AX.element(app, "AXFocusedUIElement")
        if focused == nil {
            var rawFocused: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(app, "AXFocusedUIElement" as CFString, &rawFocused)
            Log.acquisition.info("App element has no focused element (AXError \(error.rawValue)); trying the system-wide element")
            let systemWide = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(systemWide, 0.5)
            if let candidate = AX.element(systemWide, "AXFocusedUIElement") {
                var pid: pid_t = 0
                AXUIElementGetPid(candidate, &pid)
                if pid == source.pid {
                    focused = candidate
                } else {
                    Log.acquisition.info("System-wide focused element belongs to another process (pid \(pid))")
                }
            }
        }
        if let focused {
            Log.acquisition.debug("Focused element: \(Self.describe(focused), privacy: .public)")
            if let reading = read(focused) { return reading }

            // 2. Its ancestors: the selection may belong to the web area that contains it.
            var ancestor = AX.element(focused, "AXParent")
            for _ in 0..<12 {
                guard let current = ancestor else { break }
                if let reading = readFromTextMarkers(current) {
                    Log.acquisition.debug("Selection found on ancestor \(Self.describe(current), privacy: .public)")
                    return reading
                }
                ancestor = AX.element(current, "AXParent")
            }
        } else {
            Log.acquisition.info("No focused element in \(source.name ?? "?", privacy: .public)")
        }

        // 3. Search the front window. In Mail, focus often stays on the message list (or a
        //    container) while the selection is in the message body's web view.
        if let window = AX.element(app, "AXFocusedWindow") ?? AX.element(app, "AXMainWindow"),
           let reading = searchForSelection(in: window) {
            return reading
        }

        Log.acquisition.info("No selection found in \(source.name ?? "?", privacy: .public) (focused: \(focused.map(Self.describe) ?? "none", privacy: .public))")
        return nil
    }

    private func read(_ element: AXUIElement) -> AXSelectionReading? {
        readFromValue(element) ?? readFromTextMarkers(element)
    }

    /// Breadth-first search for a text element or web area holding a non-empty selection.
    /// Doesn't descend into web areas (their insides are huge) and stops after a time budget.
    private func searchForSelection(in root: AXUIElement) -> AXSelectionReading? {
        let textRoles: Set<String> = ["AXWebArea", "AXTextArea", "AXTextField"]
        let deadline = Date().addingTimeInterval(0.6)
        var queue: [AXUIElement] = [root]
        var visited = 0

        while !queue.isEmpty, visited < 3000, Date() < deadline {
            let element = queue.removeFirst()
            visited += 1
            let role = AX.string(element, "AXRole") ?? ""
            if textRoles.contains(role) {
                if let reading = read(element) {
                    Log.acquisition.debug("Selection found by searching the window: \(Self.describe(element), privacy: .public) after \(visited) elements")
                    return reading
                }
                if role == "AXWebArea" {
                    let children = (AX.raw(element, "AXChildren") as? [AXUIElement])?.count ?? -1
                    Log.acquisition.info("Window search: web area without a readable selection (\(children) children)")
                    continue
                }
            }
            if let children = AX.raw(element, "AXChildren") as? [AXUIElement] {
                queue.append(contentsOf: children)
            }
        }
        Log.acquisition.debug("Window search visited \(visited) elements without finding a selection")
        return nil
    }

    private static func attributeNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    private static func describe(_ element: AXUIElement) -> String {
        let role = AX.string(element, "AXRole") ?? "?"
        let subrole = AX.string(element, "AXSubrole").map { "/\($0)" } ?? ""
        return role + subrole
    }

    // MARK: - Plain text elements

    private func readFromValue(_ element: AXUIElement) -> AXSelectionReading? {
        guard let value = AX.string(element, "AXValue"), !value.isEmpty,
              let range = AX.range(element, "AXSelectedTextRange"), range.length > 0,
              range.location >= 0, range.location + range.length <= (value as NSString).length
        else { return nil }

        return AXSelectionReading(
            around: TextAroundSelection(text: value, selection: NSRange(location: range.location, length: range.length)),
            bounds: AX.bounds(element, forRange: range),
            method: .value
        )
    }

    // MARK: - Web content (text markers)

    /// Web pages don't expose one big string. Instead, positions in the page are opaque
    /// "text markers". We take the selection's markers, widen them paragraph by paragraph,
    /// and ask for the text between them.
    private func readFromTextMarkers(_ element: AXUIElement) -> AXSelectionReading? {
        // Web areas should support all of this. When one doesn't, log which step failed and why.
        let isWebArea = AX.string(element, "AXRole") == "AXWebArea"
        func fail(_ step: String) -> AXSelectionReading? {
            if isWebArea { Log.acquisition.info("Web area: \(step, privacy: .public)") }
            return nil
        }

        var rawSelected: CFTypeRef?
        let selectedError = AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &rawSelected)
        guard selectedError == .success, let selected = rawSelected else {
            if isWebArea {
                let plain = AX.string(element, "AXSelectedText")
                Log.acquisition.info("""
                    Web area: AXSelectedTextMarkerRange failed (AXError \(selectedError.rawValue)). \
                    Supports it: \(Self.attributeNames(element).contains("AXSelectedTextMarkerRange")). \
                    AXSelectedText: \(plain.map { "\($0.count) characters" } ?? "none", privacy: .public)
                    """)
            }
            return nil
        }
        guard let selStart = AX.marker(of: selected, atStart: true, element: element) else {
            return fail("couldn't get the selection's start marker")
        }
        guard let selEnd = AX.marker(of: selected, atStart: false, element: element) else {
            return fail("couldn't get the selection's end marker")
        }
        guard let selectedText = AX.raw(element, "AXStringForTextMarkerRange", parameter: selected) as? String else {
            return fail("AXStringForTextMarkerRange failed")
        }
        guard !selectedText.isEmpty else {
            return fail("selection is empty (selected text: \(AX.string(element, "AXSelectedText")?.count ?? 0) characters)")
        }

        let (before, after, _, _) = widen(element, from: selStart, to: selEnd)
        Log.acquisition.info("Text markers: \(before.utf16.count) characters before the selection, \(after.utf16.count) after")
        let bounds = AX.axValue(AX.raw(element, "AXBoundsForTextMarkerRange", parameter: selected)).flatMap(AX.rect(of:))
        return AXSelectionReading(
            around: TextAroundSelection(
                text: before + selectedText + after,
                selection: NSRange(location: before.utf16.count, length: selectedText.utf16.count)
            ),
            bounds: bounds,
            method: .textMarkers
        )
    }

    /// The text before `selStart` and after `selEnd`, widened paragraph by paragraph up to
    /// about the broader-context limit on each side.
    private func widen(_ element: AXUIElement, from selStart: CFTypeRef, to selEnd: CFTypeRef)
        -> (before: String, after: String, start: CFTypeRef, end: CFTypeRef) {
        // How far to widen on each side. ContextExtractor trims it down afterwards.
        let target = ContextExtractor.broaderLimit
        var start = paragraphEdge(element, of: selStart, atStart: true) ?? selStart
        var end = paragraphEdge(element, of: selEnd, atStart: false) ?? selEnd
        var before = text(element, from: start, to: selStart) ?? ""
        var after = text(element, from: selEnd, to: end) ?? ""

        widening: for _ in 0..<15 where before.utf16.count < target {
            var probe = start
            // Step back a few positions in case one lands on a boundary inside the same paragraph.
            for _ in 0..<3 {
                guard let previous = marker(element, "AXPreviousTextMarkerForTextMarker", probe) else { break widening }
                probe = previous
                if let newStart = paragraphEdge(element, of: previous, atStart: true),
                   let newBefore = text(element, from: newStart, to: selStart),
                   newBefore.utf16.count > before.utf16.count {
                    start = newStart
                    before = newBefore
                    continue widening
                }
            }
            break
        }

        widening: for _ in 0..<15 where after.utf16.count < target {
            var probe = end
            for _ in 0..<3 {
                guard let next = marker(element, "AXNextTextMarkerForTextMarker", probe) else { break widening }
                probe = next
                if let newEnd = paragraphEdge(element, of: next, atStart: false),
                   let newAfter = text(element, from: selEnd, to: newEnd),
                   newAfter.utf16.count > after.utf16.count {
                    end = newEnd
                    after = newAfter
                    continue widening
                }
            }
            break
        }
        return (before, after, start, end)
    }

    private func marker(_ element: AXUIElement, _ attribute: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        AX.raw(element, attribute, parameter: parameter)
    }

    /// Start or end marker of the paragraph containing `marker`.
    private func paragraphEdge(_ element: AXUIElement, of marker: CFTypeRef, atStart: Bool) -> CFTypeRef? {
        guard let paragraph = self.marker(element, "AXParagraphTextMarkerRangeForTextMarker", marker) else { return nil }
        return AX.marker(of: paragraph, atStart: atStart, element: element)
    }

    private func text(_ element: AXUIElement, from start: CFTypeRef, to end: CFTypeRef) -> String? {
        guard let range = AX.markerRange(from: start, to: end, element: element) else { return nil }
        return AX.raw(element, "AXStringForTextMarkerRange", parameter: range) as? String
    }

    // MARK: - Under the mouse pointer (hold key)

    /// Finds the app and element under `point` (Accessibility coordinates) and reads the word
    /// there, or the selection if the pointer is on it. Works in background windows too.
    /// `onlyInApp` limits the hit test to one app's windows (for probing apps behind others).
    func readUnderPointer(at point: CGPoint, onlyInApp pid: pid_t? = nil) async -> AXPointerReading? {
        let systemWide = pid.map(AXUIElementCreateApplication) ?? AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.5)

        guard let (element, source) = elementAndApp(at: point, systemWide: systemWide) else { return nil }
        let app = AXUIElementCreateApplication(source.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let justEnabled = enableWebAccessibilityIfNeeded(app, source: source)

        if let reading = readAtPointer(element, point: point, source: source) { return reading }
        guard justEnabled else {
            Log.acquisition.info("No text under the pointer in \(source.name ?? "?", privacy: .public) (element: \(Self.describe(element), privacy: .public))")
            return nil
        }

        // Chrome/Electron is building its accessibility tree; the element under the pointer will change.
        Log.acquisition.info("Waiting for \(source.name ?? "?", privacy: .public) to build its accessibility tree")
        let started = Date()
        while Date().timeIntervalSince(started) < 2.5 {
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return nil }
            if let (element, _) = elementAndApp(at: point, systemWide: systemWide),
               let reading = readAtPointer(element, point: point, source: source) {
                Log.acquisition.info("Tree ready after \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                return reading
            }
        }
        Log.acquisition.info("Gave up waiting for the accessibility tree")
        return nil
    }

    private func elementAndApp(at point: CGPoint, systemWide: AXUIElement) -> (AXUIElement, SourceApp)? {
        var found: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &found)
        guard error == .success, let element = found else {
            Log.acquisition.info("No accessibility element under the pointer (AXError \(error.rawValue))")
            return nil
        }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard pid != ProcessInfo.processInfo.processIdentifier else {
            Log.acquisition.info("The pointer is over this app's own window")
            return nil
        }
        let running = NSRunningApplication(processIdentifier: pid)
        let source = SourceApp(pid: pid, bundleID: running?.bundleIdentifier,
                               bundleURL: running?.bundleURL, name: running?.localizedName)
        return (element, source)
    }

    /// Tries the element under the pointer, then its ancestors: web text markers first
    /// (they give the whole page's text), then a plain text value.
    private func readAtPointer(_ element: AXUIElement, point: CGPoint, source: SourceApp) -> AXPointerReading? {
        var p = point
        guard let pointValue = AXValueCreate(.cgPoint, &p) else { return nil }
        Log.acquisition.debug("Element under the pointer: \(Self.describe(element), privacy: .public)")

        var current: AXUIElement? = element
        for depth in 0..<15 {
            guard let candidate = current else { break }
            if let reading = readMarkersAtPointer(candidate, point: point, pointValue: pointValue, source: source)
                ?? readValueAtPointer(candidate, point: point, pointValue: pointValue, source: source) {
                if depth > 0 {
                    Log.acquisition.debug("Text under the pointer found on ancestor \(Self.describe(candidate), privacy: .public) (\(depth) up)")
                }
                return reading
            }
            let role = AX.string(candidate, "AXRole")
            if role == "AXWindow" || role == "AXApplication" { break }
            current = AX.element(candidate, "AXParent")
        }
        return nil
    }

    /// Elements with a text value: TextEdit, Notes and text fields, and also the text nodes
    /// of Chrome pages (which don't answer `AXTextMarkerForPosition`).
    private func readValueAtPointer(_ element: AXUIElement, point: CGPoint, pointValue: AXValue,
                                    source: SourceApp) -> AXPointerReading? {
        guard let value = AX.string(element, "AXValue"), !value.isEmpty,
              let index = characterIndex(at: point, pointValue: pointValue, in: element, length: (value as NSString).length)
        else { return nil }
        let length = (value as NSString).length

        // The user's selection, if the pointer is on it.
        if let reading = selectionUnderPointer(element, point: point, source: source) { return reading }
        if let sel = AX.range(element, "AXSelectedTextRange"), sel.length > 0,
           sel.location >= 0, sel.location + sel.length <= length,
           index >= sel.location, index <= sel.location + sel.length {
            let selection = NSRange(location: sel.location, length: sel.length)
            return AXPointerReading(around: TextAroundSelection(text: value, selection: selection), isSelection: true,
                                    bounds: AX.bounds(element, forRange: sel), method: .value, source: source)
        }

        guard let word = ContextExtractor.wordRange(nearest: index, in: value) else { return nil }
        let bounds = AX.bounds(element, forRange: CFRange(location: word.location, length: word.length))
        if let bounds, !Self.isNear(point, bounds) {
            Log.acquisition.info("Closest word is \(Self.distanceDescription(point, bounds), privacy: .public) from the pointer: not text under the pointer")
            return nil
        }

        // A text node in a web page holds only a line or a paragraph. Widen with text markers.
        if let nodeRange = AX.raw(element, "AXTextMarkerRangeForUIElement", parameter: element),
           let nodeStart = AX.marker(of: nodeRange, atStart: true, element: element),
           let nodeEnd = AX.marker(of: nodeRange, atStart: false, element: element),
           let nodeText = AX.raw(element, "AXStringForTextMarkerRange", parameter: nodeRange) as? String,
           nodeText == value {
            let (before, after, _, _) = widen(element, from: nodeStart, to: nodeEnd)
            let offset = before.utf16.count
            Log.acquisition.info("Text markers: \(offset) characters before the text node, \(after.utf16.count) after")
            return AXPointerReading(
                around: TextAroundSelection(text: before + value + after,
                                            selection: NSRange(location: word.location + offset, length: word.length)),
                isSelection: false, bounds: bounds, method: .textMarkers, source: source)
        }

        return AXPointerReading(around: TextAroundSelection(text: value, selection: word), isSelection: false,
                                bounds: bounds, method: .value, source: source)
    }

    /// The character under `point`, or the nearest position in reading order if the point is
    /// between characters (past a line's end, between lines).
    /// Uses `AXRangeForPosition` when its answer checks out. Chrome always answers 0, so
    /// otherwise binary-search the characters' rectangles (`AXBoundsForRange`).
    private func characterIndex(at point: CGPoint, pointValue: AXValue, in element: AXUIElement, length: Int) -> Int? {
        func rect(_ i: Int) -> CGRect? { AX.bounds(element, forRange: CFRange(location: i, length: 1)) }

        if let range = AX.axValue(AX.raw(element, "AXRangeForPosition", parameter: pointValue)).flatMap(AX.range(of:)),
           range.location >= 0, range.location < length,
           let r = rect(range.location), r.insetBy(dx: -1, dy: -1).contains(point) {
            return range.location
        }

        // Characters run left to right, line by line, so (line, x) order is monotonic.
        var lo = 0, hi = length - 1, calls = 0
        while lo <= hi, calls < 40 {
            calls += 1
            let mid = (lo + hi) / 2
            guard let r = rect(mid) else { return calls == 1 ? nil : lo }
            if point.y < r.minY || (point.y < r.maxY && point.x < r.minX) {
                hi = mid - 1
            } else if point.y >= r.maxY || point.x >= r.maxX {
                lo = mid + 1
            } else {
                return mid
            }
        }
        return min(lo, length)
    }

    /// Web content: if the page has a selection and the pointer is on it, read that.
    private func selectionUnderPointer(_ element: AXUIElement, point: CGPoint, source: SourceApp) -> AXPointerReading? {
        guard let selected = AX.raw(element, "AXSelectedTextMarkerRange"),
              let selBounds = AX.axValue(AX.raw(element, "AXBoundsForTextMarkerRange", parameter: selected)).flatMap(AX.rect(of:)),
              selBounds.width > 0, selBounds.insetBy(dx: -2, dy: -2).contains(point),
              let reading = readFromTextMarkers(element)
        else { return nil }
        return AXPointerReading(around: reading.around, isSelection: true, bounds: reading.bounds,
                                method: .textMarkers, source: source)
    }

    /// Web content (Safari, Mail, Chrome): `AXTextMarkerForPosition` gives a position in the page.
    private func readMarkersAtPointer(_ element: AXUIElement, point: CGPoint, pointValue: AXValue,
                                      source: SourceApp) -> AXPointerReading? {
        guard let marker = AX.raw(element, "AXTextMarkerForPosition", parameter: pointValue) else { return nil }

        if let reading = selectionUnderPointer(element, point: point, source: source) { return reading }

        // Over an image or empty space, WebKit snaps to the nearest text, which can be far away,
        // or to the image's own blank line. Check that the marker's line has words at the pointer.
        if let line = AX.raw(element, "AXLineTextMarkerRangeForTextMarker", parameter: marker) {
            let lineText = AX.raw(element, "AXStringForTextMarkerRange", parameter: line) as? String ?? ""
            let lineBounds = AX.axValue(AX.raw(element, "AXBoundsForTextMarkerRange", parameter: line)).flatMap(AX.rect(of:))
            if !lineText.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                Log.acquisition.info("The line under the pointer has no words (an image or empty space): not text under the pointer")
                return nil
            }
            if let lineBounds, lineBounds.height > 0, !Self.isNear(point, lineBounds) {
                Log.acquisition.info("Nearest text line is \(Self.distanceDescription(point, lineBounds), privacy: .public) from the pointer: not text under the pointer")
                return nil
            }
        }

        // Treat the pointer position as an empty selection, read around it, then pick the word locally.
        let (before, after, start, end) = widen(element, from: marker, to: marker)
        // Read the whole range in one go: splitting at a line wrap drops the space there
        // ("down" + "because"). The split is still right for finding the pointer's index.
        var text = before + after
        if let whole = self.text(element, from: start, to: end), whole.hasPrefix(before) {
            text = whole
        }
        guard !text.isEmpty,
              let word = ContextExtractor.wordRange(nearest: before.utf16.count, in: text) else {
            Log.acquisition.debug("Text marker under the pointer, but no word near it (\(text.utf16.count) characters read)")
            return nil
        }
        Log.acquisition.info("Text markers: \(before.utf16.count) characters before the pointer, \(after.utf16.count) after")
        // The word's own rectangle would need markers at its edges; the pointer is close enough.
        return AXPointerReading(around: TextAroundSelection(text: text, selection: word), isSelection: false,
                                bounds: nil, method: .textMarkers, source: source)
    }

    /// Whether `point` is on the text in `rect`, or close beside it on the same line:
    /// pointing just past a word or a line's end still counts, an image or a gap doesn't.
    static func isNear(_ point: CGPoint, _ rect: CGRect) -> Bool {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        // Capped, so a tall rectangle (a whole paragraph or an image) doesn't stretch it.
        let height = min(rect.height, 40)
        return dy <= max(4, height * 0.5) && dx <= max(40, height * 3)
    }

    private static func distanceDescription(_ point: CGPoint, _ rect: CGRect) -> String {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return "\(Int(dx)) pt across, \(Int(dy)) pt down"
    }

    // MARK: - Chromium and Electron

    /// Chrome and Electron apps hide their web content from the Accessibility API until a
    /// client asks for it. The first lookup in such an app may still come back empty while
    /// the app builds its tree; later ones work.
    /// Returns true if this call switched the app's accessibility on (it was off).
    /// Checked on every call: Chrome drops the setting if it's set while Chrome is still launching.
    @discardableResult
    private func enableWebAccessibilityIfNeeded(_ app: AXUIElement, source: SourceApp) -> Bool {
        if let id = source.bundleID, Self.chromiumBundleIDs.contains(id) {
            // Chrome answers the set with "not implemented" but still applies it, so read the value back.
            guard (AX.raw(app, "AXEnhancedUserInterface") as? Bool) != true else { return false }
            AX.set(app, "AXEnhancedUserInterface", kCFBooleanTrue)
            let isOn = (AX.raw(app, "AXEnhancedUserInterface") as? Bool) == true
            Log.acquisition.info("Switched on accessibility for Chromium app \(id, privacy: .public) (now on: \(isOn))")
            return true
        }

        guard !electronPIDs.contains(source.pid) else { return false }
        if let url = source.bundleURL,
           FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path) {
            electronPIDs.insert(source.pid)
            AX.set(app, "AXManualAccessibility", kCFBooleanTrue)
            Log.acquisition.info("Switched on accessibility for Electron app \(source.bundleID ?? "?", privacy: .public)")
            return true
        }
        return false
    }
}

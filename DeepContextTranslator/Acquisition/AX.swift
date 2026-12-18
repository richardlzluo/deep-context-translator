import ApplicationServices
import Foundation

/// Small typed wrappers around the C Accessibility API.
/// Every call talks to another process, so each one can fail or time out; all return nil on failure.
enum AX {
    static func raw(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func raw(_ element: AXUIElement, _ attribute: String, parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, parameter, &value) == .success else {
            return nil
        }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        raw(element, attribute) as? String
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = raw(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func range(_ element: AXUIElement, _ attribute: String) -> CFRange? {
        axValue(raw(element, attribute)).flatMap(range(of:))
    }

    /// Screen rectangle of a character range, in Accessibility coordinates (origin at the top left of the main display).
    static func bounds(_ element: AXUIElement, forRange range: CFRange) -> CGRect? {
        var r = range
        guard let param = AXValueCreate(.cfRange, &r) else { return nil }
        return axValue(raw(element, "AXBoundsForRange", parameter: param)).flatMap(rect(of:))
    }

    @discardableResult
    static func set(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }

    // MARK: - Text markers

    /// macOS functions for taking text marker ranges apart and building them, done locally
    /// without asking the other app. WebKit (Safari, Mail) doesn't answer the
    /// "AXStartTextMarkerForTextMarkerRange"-style requests, so these are needed there.
    /// Looked up at run time so the build doesn't depend on the SDK headers declaring them.
    private typealias CopyMarkerFn = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias CreateRangeFn = @convention(c) (CFAllocator?, CFTypeRef, CFTypeRef) -> Unmanaged<CFTypeRef>?

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        // RTLD_DEFAULT: search every loaded image (ApplicationServices is already loaded).
        guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    private static let copyStartMarker = symbol("AXTextMarkerRangeCopyStartMarker", as: CopyMarkerFn.self)
    private static let copyEndMarker = symbol("AXTextMarkerRangeCopyEndMarker", as: CopyMarkerFn.self)
    private static let createRange = symbol("AXTextMarkerRangeCreate", as: CreateRangeFn.self)

    /// Start (or end) marker of a text marker range.
    static func marker(of range: CFTypeRef, atStart: Bool, element: AXUIElement) -> CFTypeRef? {
        if let fn = atStart ? copyStartMarker : copyEndMarker, let marker = fn(range)?.takeRetainedValue() {
            return marker
        }
        // Chromium answers this request.
        return raw(element,
                   atStart ? "AXStartTextMarkerForTextMarkerRange" : "AXEndTextMarkerForTextMarkerRange",
                   parameter: range)
    }

    /// A text marker range from two markers.
    static func markerRange(from start: CFTypeRef, to end: CFTypeRef, element: AXUIElement) -> CFTypeRef? {
        if let range = raw(element, "AXTextMarkerRangeForUnorderedTextMarkers", parameter: [start, end] as CFArray) {
            return range
        }
        return createRange?(kCFAllocatorDefault, start, end)?.takeRetainedValue()
    }

    // MARK: - AXValue

    static func axValue(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    static func range(of value: AXValue) -> CFRange? {
        var r = CFRange()
        return AXValueGetValue(value, .cfRange, &r) ? r : nil
    }

    static func rect(of value: AXValue) -> CGRect? {
        var r = CGRect.zero
        return AXValueGetValue(value, .cgRect, &r) ? r : nil
    }
}

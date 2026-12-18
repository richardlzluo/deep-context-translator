import CoreGraphics
import Foundation

/// The text to translate, plus whatever surrounding text could be found.
/// Services and hold-key lookups fill the context through TextAcquirer.
struct TextTarget {
    enum Source: String {
        case services
        case clipboard
        case axSelection
        case axUnderCursor
        case ocr
    }

    var text: String
    var sentence: String? = nil
    /// About 100 characters on each side of the selection.
    var nearbyContext: String? = nil
    /// Up to about 3000 characters (the paragraph or visible text).
    var broaderContext: String? = nil
    /// Screen rectangle of the target, in Cocoa coordinates (origin bottom-left).
    var anchorRect: CGRect? = nil
    var source: Source
    /// OCR lookups: the captured screen region as PNG, with the pointer marked by a red ring.
    /// Claude reads the word from it, since on-device OCR can misread unusual fonts.
    var screenshotPNG: Data? = nil
    /// OCR lookups: which engine and mode read the text, shown in the panel badge's tooltip.
    var ocrEngine: String? = nil
    var appBundleID: String? = nil
}

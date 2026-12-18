import AppKit
import NaturalLanguage
import ScreenCaptureKit
import Vision

/// Reads text from the screen around a point (SPEC §5.4): ScreenCaptureKit takes a picture
/// of the region, then Vision recognises the text in it. Needs the Screen Recording permission.
/// An actor, so capture and recognition (a few hundred milliseconds) stay off the main thread.
actor ScreenOCR {
    /// Size of the region captured around the point, in points.
    static let captureSize = CGSize(width: 900, height: 400)

    struct Result: Sendable {
        var lines: [OCRLine]
        var image: CGImage
        /// The region captured, in Accessibility coordinates.
        var region: CGRect
        var milliseconds: Int
        /// Which engine and mode read the text, for the panel's tooltip, e.g. "Apple Vision, accurate mode".
        var engine: String
    }

    /// "Apple Vision, accurate mode" or "Apple Vision, fast mode".
    static var appleVisionDescription: String {
        "Apple Vision, \(isVirtualMachine ? "fast" : "accurate") mode"
    }

    /// Where the recognition runs.
    enum Recognizer: Sendable {
        case apple
        case google(apiKey: String)
    }

    /// Captures and recognises the text around `point` (Accessibility coordinates).
    /// Word rectangles are worked out only for lines near the point (Apple) or for every word (Google).
    /// If Google fails, falls back to Apple Vision. Nil if Screen Recording isn't allowed or
    /// the capture fails (logged).
    func recognize(around point: CGPoint, with recognizer: Recognizer = .apple) async -> Result? {
        guard Permissions.isScreenRecordingAllowed else {
            Log.acquisition.info("OCR skipped: Screen Recording isn't allowed (System Settings → Privacy & Security → Screen Recording)")
            return nil
        }
        let started = Date()
        guard let (image, region) = await capture(around: point) else { return nil }
        let captureMS = Int(Date().timeIntervalSince(started) * 1000)

        var engine = Self.appleVisionDescription
        var lines: [OCRLine]?
        if case .google(let apiKey) = recognizer {
            engine = "Google Cloud Vision"
            lines = await recognizeWithGoogle(image: image, region: region, apiKey: apiKey)
            if lines == nil { engine = "\(Self.appleVisionDescription) (Google Cloud Vision failed)" }
        }
        if lines == nil {
            lines = Self.recognizeLines(in: image, region: region, wordsNear: point)
        }
        guard let lines else { return nil }

        let ms = Int(Date().timeIntervalSince(started) * 1000)
        Log.acquisition.info("""
            OCR (\(engine, privacy: .public)): \(lines.count) lines in a \(Int(region.width), privacy: .public)×\(Int(region.height), privacy: .public) pt region \
            (capture \(captureMS) ms, total \(ms) ms)
            """)
        return Result(lines: lines, image: image, region: region, milliseconds: ms, engine: engine)
    }

    private func recognizeWithGoogle(image: CGImage, region: CGRect, apiKey: String) async -> [OCRLine]? {
        guard let (jpeg, size) = Self.jpeg(of: image) else {
            Log.acquisition.error("OCR: couldn't encode the screenshot for Google Cloud Vision")
            return nil
        }
        do {
            let lines = try await GoogleVisionOCR(apiKey: apiKey).recognize(image: jpeg, imageSize: size, region: region)
            Log.acquisition.debug("Google Cloud Vision: \(jpeg.count / 1024) KB sent, \(lines.count) lines back")
            return lines
        } catch is CancellationError {
            return nil
        } catch {
            Log.acquisition.error("OCR: Google Cloud Vision failed (\(error.localizedDescription, privacy: .public)); using Apple Vision instead")
            return nil
        }
    }

    // MARK: - Capture

    private func capture(around point: CGPoint) async -> (CGImage, CGRect)? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            // SCDisplay.frame uses the same coordinates as Accessibility (origin top left of the main display).
            guard let display = content.displays.first(where: { $0.frame.contains(point) }) else {
                Log.acquisition.info("OCR: no display under the point \(Int(point.x)), \(Int(point.y))")
                return nil
            }
            // Leave out this app's own windows, e.g. the panel from the previous lookup.
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let own = content.applications.filter { $0.processID == ownPID }
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])

            let region = Self.region(around: point, in: display.frame)
            let config = SCStreamConfiguration()
            // sourceRect is relative to the display's top-left corner, in points.
            config.sourceRect = region.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            let scale = CGFloat(filter.pointPixelScale)
            config.width = Int((region.width * scale).rounded())
            config.height = Int((region.height * scale).rounded())
            config.showsCursor = false
            config.captureResolution = .best

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return (image, region)
        } catch {
            Log.acquisition.error("OCR: screen capture failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// A `captureSize` region centred on the point, moved (and if need be cut) to fit the display.
    static func region(around point: CGPoint, in display: CGRect) -> CGRect {
        var rect = CGRect(x: point.x - captureSize.width / 2, y: point.y - captureSize.height / 2,
                          width: captureSize.width, height: captureSize.height)
        rect.origin.x = min(max(rect.minX, display.minX), display.maxX - rect.width)
        rect.origin.y = min(max(rect.minY, display.minY), display.maxY - rect.height)
        return rect.intersection(display).integral
    }

    // MARK: - Recognition

    /// True when running in a virtual machine (macOS sets `kern.hv_vmm_present`). Vision's
    /// accurate model needs the Neural Engine, which virtual machines don't have.
    static let isVirtualMachine: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let found = sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 && value == 1
        Log.acquisition.info("Apple Vision will use \(found ? "fast mode (running in a virtual machine)" : "accurate mode", privacy: .public)")
        return found
    }()

    /// Recognises the lines of text in `image`, which shows `region` of the screen.
    static func recognizeLines(in image: CGImage, region: CGRect, wordsNear point: CGPoint) -> [OCRLine]? {
        func perform(_ level: VNRequestTextRecognitionLevel) throws -> VNRecognizeTextRequest {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = level
            request.recognitionLanguages = ["en-US"]
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request
        }

        let request: VNRecognizeTextRequest
        do {
            if Self.isVirtualMachine {
                // The accurate model can't load in a virtual machine (no Neural Engine); don't try it.
                request = try perform(.fast)
            } else {
                do {
                    request = try perform(.accurate)
                } catch {
                    // Not expected on a real Mac, but fast recognition is better than none.
                    Log.acquisition.error("OCR: accurate recognition failed (\(error.localizedDescription, privacy: .public)); trying fast recognition")
                    request = try perform(.fast)
                }
            }
        } catch {
            Log.acquisition.error("OCR: text recognition failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }

        // Vision's rectangles are normalised (0…1) with the origin at the image's bottom left.
        func toScreen(_ box: CGRect) -> CGRect {
            CGRect(x: region.minX + box.minX * region.width,
                   y: region.minY + (1 - box.maxY) * region.height,
                   width: box.width * region.width,
                   height: box.height * region.height)
        }

        return (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { return nil }
            let bounds = toScreen(observation.boundingBox)
            var line = OCRLine(text: candidate.string, bounds: bounds)
            let height = max(bounds.height, 4)
            let near = point.y >= bounds.minY - 2 * height && point.y <= bounds.maxY + 2 * height
            if near {
                line.words = words(of: candidate, lineBounds: bounds, toScreen: toScreen)
            }
            return line
        }
    }

    /// The words of a recognised line with their rectangles.
    private static func words(of candidate: VNRecognizedText, lineBounds: CGRect,
                       toScreen: (CGRect) -> CGRect) -> [OCRLine.Word] {
        let text = candidate.string
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.setLanguage(.english)
        var ranges: [Range<String.Index>] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if text[range].unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                ranges.append(range)
            }
            return true
        }
        let nsRanges = ranges.map { NSRange($0, in: text) }
        var boxes = ranges.map { range in
            (try? candidate.boundingBox(for: range)).map { toScreen($0.boundingBox) } ?? .null
        }

        // Vision sometimes answers with the whole line for every word. Then estimate.
        let unusable = boxes.contains { $0.isNull || $0.width <= 0 }
            || (boxes.count > 1 && boxes.allSatisfy { $0.width >= lineBounds.width * 0.9 })
        if unusable {
            boxes = OCRLayout.estimatedWordBounds(nsRanges, in: text, lineBounds: lineBounds)
        }
        return zip(nsRanges, boxes).map { OCRLine.Word(range: $0, bounds: $1) }
    }

    // MARK: - Screenshot for Claude

    /// Longest side of the image sent to Claude. Larger images are scaled down by the API anyway.
    static let maxImageSide: CGFloat = 1568

    /// The captured image as PNG, scaled to fit `maxImageSide`, with a red ring around
    /// `pointer` (Accessibility coordinates inside `region`) so Claude knows which word is meant.
    static func markedPNG(of image: CGImage, region: CGRect, pointer: CGPoint) -> Data? {
        let scale = min(1, maxImageSide / CGFloat(max(image.width, image.height)))
        let width = Int((CGFloat(image.width) * scale).rounded())
        let height = Int((CGFloat(image.height) * scale).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Pointer in image pixels. CGContext's origin is bottom left; Accessibility's is top left.
        let x = (pointer.x - region.minX) / region.width * CGFloat(width)
        let y = CGFloat(height) - (pointer.y - region.minY) / region.height * CGFloat(height)
        let pixelsPerPoint = CGFloat(width) / region.width
        let radius = 16 * pixelsPerPoint
        context.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.9))
        context.setLineWidth(max(2, 2 * pixelsPerPoint))
        context.strokeEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))

        guard let marked = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, marked, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// The capture as JPEG for upload: much smaller than PNG, so it uploads faster.
    /// Keeps full resolution up to 2048 px, enough for small text. Returns the data and its pixel size.
    static func jpeg(of image: CGImage, maxSide: CGFloat = 2048) -> (Data, CGSize)? {
        let scale = min(1, maxSide / CGFloat(max(image.width, image.height)))
        var source = image
        if scale < 1 {
            let width = Int((CGFloat(image.width) * scale).rounded()), height = Int((CGFloat(image.height) * scale).rounded())
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let scaled = context.makeImage() else { return nil }
            source = scaled
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, source, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (data as Data, CGSize(width: source.width, height: source.height))
    }

    // MARK: - Which app

    /// The app whose window is at `point` (Accessibility coordinates), not counting this app.
    /// Window owners and bounds don't need any permission.
    nonisolated static func appAt(_ point: CGPoint) -> NSRunningApplication? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Front to back.
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.contains(point) else { continue }
            return NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }
}

import AppKit
import CoreText
import Vision

/// Lets the person drag a box on screen, then reads the text in it on this Mac.
enum ScreenTextReader {
    /// Shows macOS's own crosshair and returns the picture, or nil if the person pressed Esc.
    /// `area` skips the crosshair and captures that rectangle (only for the self-test).
    static func pickArea(area: CGRect? = nil) async throws -> CGImage? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lingo-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }

        // -i interactive crosshair, -x no camera sound.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        if let area {
            process.arguments = ["-x", "-R\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", file.path]
        } else {
            process.arguments = ["-i", "-x", file.path]
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }

        guard FileManager.default.fileExists(atPath: file.path),
              let image = NSImage(contentsOf: file) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Reads the text in a picture, away from the main thread so the notch stays responsive.
    static func read(_ image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try recognizeText(in: image)
        }.value
    }

    /// The first read loads Apple's text recognition models, which can take many seconds.
    /// Doing it once at launch, on a tiny picture, makes the first real snip quick.
    static func warmUp() {
        let width = 320, height = 64
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
        let text = NSAttributedString(string: "Selamat pagi", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ])
        context.textPosition = CGPoint(x: 12, y: 20)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        if let image = context.makeImage() {
            _ = try? recognizeText(in: image)
        }
    }

    static func recognizeText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    }
}

// Draws Lingo's logo: a speech bubble dropping out of a MacBook notch, on a blue rounded square.
// The bubble holds a gray line (what was said) and blue lines (the translation).
// Writes Resources/AppIcon.icns and docs/logo.png.  Run from the project folder: swift scripts/make-icon.swift
import AppKit

func drawLogo(in ctx: CGContext, size: CGFloat) {
    let s = size / 1024 // everything below is drawn on a 1024 grid
    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)

    // The rounded square, on Apple's macOS icon grid (824 pt body, 100 pt margin), with a soft shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    // Shadows ignore the scale above, so size them by hand.
    ctx.setShadow(offset: CGSize(width: 0, height: -12 * s), blur: 28 * s, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(bodyPath)
    ctx.setFillColor(CGColor(red: 0.13, green: 0.40, blue: 0.93, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    let blue = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        CGColor(red: 0.36, green: 0.64, blue: 1.00, alpha: 1),
        CGColor(red: 0.10, green: 0.36, blue: 0.90, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(blue, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // The notch: black, hanging from the top edge, with rounded bottom corners and curved "ears".
    let notchW: CGFloat = 340, notchH: CGFloat = 118, ear: CGFloat = 30, round: CGFloat = 56
    let left = 512 - notchW / 2, right = 512 + notchW / 2, top = body.maxY, bottom = body.maxY - notchH
    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: left - ear, y: top))
    notch.addQuadCurve(to: CGPoint(x: left, y: top - ear), control: CGPoint(x: left, y: top))
    notch.addLine(to: CGPoint(x: left, y: bottom + round))
    notch.addQuadCurve(to: CGPoint(x: left + round, y: bottom), control: CGPoint(x: left, y: bottom))
    notch.addLine(to: CGPoint(x: right - round, y: bottom))
    notch.addQuadCurve(to: CGPoint(x: right, y: bottom + round), control: CGPoint(x: right, y: bottom))
    notch.addLine(to: CGPoint(x: right, y: top - ear))
    notch.addQuadCurve(to: CGPoint(x: right + ear, y: top), control: CGPoint(x: right, y: top))
    notch.closeSubpath()
    ctx.addPath(notch)
    ctx.setFillColor(CGColor(gray: 0.02, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // The speech bubble, its tail pointing up at the notch it came from.
    let bubble = CGRect(x: 512 - 300, y: 250, width: 600, height: 380)
    let tailTop = bubble.maxY + 66
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 30 * s, color: CGColor(red: 0, green: 0.1, blue: 0.4, alpha: 0.35))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil) // one shadow for bubble and tail together
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(CGPath(roundedRect: bubble, cornerWidth: 124, cornerHeight: 124, transform: nil))
    ctx.fillPath()
    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: 512 - 96, y: bubble.maxY - 30))
    tail.addQuadCurve(to: CGPoint(x: 512 - 16, y: tailTop - 6), control: CGPoint(x: 512 - 36, y: bubble.maxY + 4))
    tail.addQuadCurve(to: CGPoint(x: 512 + 16, y: tailTop - 6), control: CGPoint(x: 512, y: tailTop + 14))
    tail.addQuadCurve(to: CGPoint(x: 512 + 96, y: bubble.maxY - 30), control: CGPoint(x: 512 + 36, y: bubble.maxY + 4))
    tail.closeSubpath()
    ctx.addPath(tail)
    ctx.fillPath()
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // "Text" inside: one gray line (the original), two blue lines (the translation).
    func line(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ color: CGColor) {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y - 22, width: w, height: 44), cornerWidth: 22, cornerHeight: 22, transform: nil))
        ctx.setFillColor(color)
        ctx.fillPath()
    }
    let gray = CGColor(red: 0.78, green: 0.80, blue: 0.85, alpha: 1)
    let ink = CGColor(red: 0.13, green: 0.42, blue: 0.96, alpha: 1)
    line(bubble.minX + 88, bubble.maxY - 100, 310, gray)
    line(bubble.minX + 88, bubble.midY - 4, 424, ink)
    line(bubble.minX + 88, bubble.minY + 92, 270, ink)

    ctx.restoreGState()
}

func png(_ px: Int) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    drawLogo(in: ctx, size: CGFloat(px))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try task.run()
task.waitUntilExit()
try fm.createDirectory(atPath: "docs", withIntermediateDirectories: true)
try png(512).write(to: URL(fileURLWithPath: "docs/logo.png"))
print(task.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and docs/logo.png" : "iconutil failed")

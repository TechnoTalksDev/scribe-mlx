// Draws the DMG window's background: white, an arrow from the app to Applications and one line of instructions.
// Usage: swift scripts/dmg-background.swift <out-dir>  → background.png and background@2x.png
// Icon positions must match scripts/dmg.py.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let size = CGSize(width: 640, height: 380)
let iconY: CGFloat = 170  // from the top, as Finder measures
let appX: CGFloat = 180, applicationsX: CGFloat = 460
let clearance: CGFloat = 64 + 28  // half a 128pt icon plus air
let blue = NSColor(displayP3Red: 0.20, green: 0.40, blue: 1.00, alpha: 1)  // the app icon's gradient

func draw() {
    NSColor.white.setFill()
    CGRect(origin: .zero, size: size).fill()

    let y = size.height - iconY
    let start = appX + clearance, end = applicationsX - clearance
    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: start, y: y))
    arrow.line(to: CGPoint(x: end, y: y))
    arrow.move(to: CGPoint(x: end - 8, y: y + 8))
    arrow.line(to: CGPoint(x: end, y: y))
    arrow.line(to: CGPoint(x: end - 8, y: y - 8))
    arrow.lineWidth = 2
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    blue.withAlphaComponent(0.6).setStroke()
    arrow.stroke()

    let text = NSAttributedString(string: "Drag Scribe into Applications, then close this window", attributes: [
        .font: NSFont.systemFont(ofSize: 13),
        .foregroundColor: NSColor(white: 0.5, alpha: 1),
    ])
    let box = text.size()
    text.draw(at: CGPoint(x: (size.width - box.width) / 2, y: size.height - 305 - box.height / 2))
}

for (scale, name) in [(1, "background.png"), (2, "background@2x.png")] {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}

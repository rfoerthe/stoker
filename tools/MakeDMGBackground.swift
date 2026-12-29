// Draws the background of the DMG window: a light surface with the app name, an
// arrow from the app icon to the Applications folder and a hint. Finder places the
// two icons on top (see build.sh).
// Usage: swift tools/MakeDMGBackground.swift <output.png>
import AppKit

// The window is 600 × 400 pt. Render at 2× for Retina.
let scale: CGFloat = 2
let widthPt: CGFloat = 600, heightPt: CGFloat = 400
let px = Int(widthPt * scale), py = Int(heightPt * scale)

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dmg-background.png"

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: py,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0),
      let ctx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
rep.size = NSSize(width: widthPt, height: heightPt)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx
ctx.cgContext.scaleBy(x: scale, y: scale)   // draw in points, output at 2×

let full = NSRect(x: 0, y: 0, width: widthPt, height: heightPt)

// Soft, light gradient from top to bottom.
NSGradient(colors: [
    NSColor(calibratedWhite: 0.99, alpha: 1),
    NSColor(calibratedWhite: 0.94, alpha: 1),
])?.draw(in: full, angle: -90)

// Title. The origin is at the bottom left, so a large y is at the top.
let title = "Stoker"
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 26, weight: .bold),
    .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1),
]
let titleSize = title.size(withAttributes: titleAttrs)
title.draw(at: NSPoint(x: (widthPt - titleSize.width) / 2, y: heightPt - 70), withAttributes: titleAttrs)

// Hint at the bottom.
let subtitle = "Drag Stoker to the Applications folder"
let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 12, weight: .regular),
    .foregroundColor: NSColor(calibratedWhite: 0.45, alpha: 1),
]
let subSize = subtitle.size(withAttributes: subAttrs)
subtitle.draw(at: NSPoint(x: (widthPt - subSize.width) / 2, y: 54), withAttributes: subAttrs)

// Arrow between the icons, whose centers are at x ≈ 150 and x ≈ 450, y ≈ 200.
let arrowY: CGFloat = heightPt - 200
let arrow = NSBezierPath()
arrow.lineWidth = 9
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 250, y: arrowY))
arrow.line(to: NSPoint(x: 348, y: arrowY))
arrow.move(to: NSPoint(x: 330, y: arrowY + 16))
arrow.line(to: NSPoint(x: 350, y: arrowY))
arrow.line(to: NSPoint(x: 330, y: arrowY - 16))
NSColor(calibratedRed: 0.24, green: 0.40, blue: 0.90, alpha: 0.9).setStroke()
arrow.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
do {
    try data.write(to: URL(fileURLWithPath: out))
} catch {
    FileHandle.standardError.write("Could not write the DMG background: \(error)\n".data(using: .utf8)!)
    exit(1)
}

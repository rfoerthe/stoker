// Regenerate from the project root using swift Artwork/CreateIcon.swift
// All raster intermediates remain in the build folder.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = project.appendingPathComponent("target/debug/Artwork/Stoker.iconset", isDirectory: true)
let output = project.appendingPathComponent("Stoker.icns")
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ opacity: CGFloat = 1) -> CGColor {
    let rgb = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: srgb, components: rgb + [opacity])!
}

func tile(_ margin: CGFloat) -> CGPath {
    let lo = margin, hi = 1024 - margin, radius = (hi - lo) * 0.314
    let handle = radius * 0.725
    let p = CGMutablePath()
    p.move(to: CGPoint(x: lo + radius, y: lo))
    p.addLine(to: CGPoint(x: hi - radius, y: lo))
    p.addCurve(to: CGPoint(x: hi, y: lo + radius),
               control1: CGPoint(x: hi - radius + handle, y: lo),
               control2: CGPoint(x: hi, y: lo + radius - handle))
    p.addLine(to: CGPoint(x: hi, y: hi - radius))
    p.addCurve(to: CGPoint(x: hi - radius, y: hi),
               control1: CGPoint(x: hi, y: hi - radius + handle),
               control2: CGPoint(x: hi - radius + handle, y: hi))
    p.addLine(to: CGPoint(x: lo + radius, y: hi))
    p.addCurve(to: CGPoint(x: lo, y: hi - radius),
               control1: CGPoint(x: lo + radius - handle, y: hi),
               control2: CGPoint(x: lo, y: hi - radius + handle))
    p.addLine(to: CGPoint(x: lo, y: lo + radius))
    p.addCurve(to: CGPoint(x: lo + radius, y: lo),
               control1: CGPoint(x: lo, y: lo + radius - handle),
               control2: CGPoint(x: lo + radius - handle, y: lo))
    p.closeSubpath()
    return p
}

// BrandMark in Workspace.swift draws the same curves. Keep both in sync.
func curves(from start: (CGFloat, CGFloat), _ parts: [[CGFloat]]) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: start.0, y: start.1))
    for v in parts {
        p.addCurve(to: CGPoint(x: v[4], y: v[5]), control1: CGPoint(x: v[0], y: v[1]), control2: CGPoint(x: v[2], y: v[3]))
    }
    p.closeSubpath()
    return p
}

let flame = curves(from: (556, 822), [
    [574, 690, 752, 610, 752, 446], [752, 304, 650, 206, 512, 206], [374, 206, 272, 304, 272, 440],
    [272, 530, 322, 588, 366, 652], [374, 600, 402, 562, 446, 556], [530, 610, 560, 716, 556, 822]
])
let core = curves(from: (528, 520), [
    [540, 456, 626, 426, 626, 352], [626, 288, 576, 246, 512, 246],
    [448, 246, 398, 288, 398, 350], [398, 424, 504, 446, 528, 520]
])

enum IconError: Error { case bitmap, png, conversion }

func draw(at size: Int) throws -> CGImage {
    let scale = CGFloat(size) / 1024
    guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: size * 4, space: srgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw IconError.bitmap }
    c.scaleBy(x: scale, y: scale)
    c.setShouldAntialias(true)
    let background = tile(100)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -19 * scale), blur: 30 * scale, color: color(0x0C1738, 0.27))
    c.addPath(background)
    c.setFillColor(color(0x2839AD))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(background)
    c.clip()
    let tones = [color(0x45A8FF), color(0x2A65F2), color(0x4345DF), color(0x473EB8)]
    let base = CGGradient(colorsSpace: srgb, colors: tones as CFArray, locations: [0, 0.48, 0.80, 1])!
    c.drawLinearGradient(base, start: CGPoint(x: 186, y: 910), end: CGPoint(x: 815, y: 103),
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let shine = CGGradient(colorsSpace: srgb, colors: [color(0xADF7FF, 0.24), color(0x87E5FF, 0)] as CFArray, locations: nil)!
    let light = CGPoint(x: 166, y: 942)
    c.drawRadialGradient(shine, startCenter: light, startRadius: 0, endCenter: light, endRadius: 486, options: [])
    if size >= 64 {
        c.addPath(tile(103))
        c.setStrokeColor(color(0xFFFFFF, 0.20))
        c.setLineWidth(4)
        c.strokePath()
    }
    c.restoreGState()

    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 18 * scale, color: color(0x132785, 0.35))
    c.addPath(flame)
    c.setFillColor(color(0xFF5A36))
    c.fillPath()
    c.restoreGState()
    // Like real fire, both parts are brightest at the bottom.
    for (path, tones) in [(flame, [color(0xFFD65C), color(0xFF9A2E), color(0xFF5A36)]),
                          (core, [color(0xFFFDF0), color(0xFFE590)])] {
        let bounds = path.boundingBoxOfPath
        let glow = CGGradient(colorsSpace: srgb, colors: tones as CFArray, locations: nil)!
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(glow, start: CGPoint(x: 512, y: bounds.minY), end: CGPoint(x: 512, y: bounds.maxY), options: [])
        c.restoreGState()
    }
    guard let icon = c.makeImage() else { throw IconError.bitmap }
    return icon
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 1 ? "" : "@2x"
        let file = iconset.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
        guard let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw IconError.png }
        CGImageDestinationAddImage(dest, try draw(at: base * multiplier), nil)
        if !CGImageDestinationFinalize(dest) { throw IconError.png }
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", "-o", output.path, iconset.path]
try tool.run()
tool.waitUntilExit()
if tool.terminationStatus != 0 { throw IconError.conversion }

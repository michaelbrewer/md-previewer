#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a macOS HIG-proportioned squircle Markdown app icon into an .iconset
// and compiles it to Resources/AppIcon.icns using `iconutil`.

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let s = size / 1024.0
    ctx.scaleBy(x: s, y: s)

    // Apple HIG macOS icon grid: ~824x824 squircle centered in 1024x1024 canvas.
    let inset: CGFloat = 100.0
    let box = CGRect(x: inset, y: inset, width: 1024.0 - inset * 2, height: 1024.0 - inset * 2)
    let cornerRadius: CGFloat = 186.0
    let squircle = CGPath(roundedRect: box, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft ambient shadow beneath squircle.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.11, blue: 0.19, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for background gradients and highlights.
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Rich deep slate-indigo vertical gradient.
    let bgColors = [
        CGColor(red: 0.16, green: 0.22, blue: 0.36, alpha: 1.0), // top
        CGColor(red: 0.09, green: 0.13, blue: 0.23, alpha: 1.0), // mid
        CGColor(red: 0.06, green: 0.08, blue: 0.15, alpha: 1.0), // bottom
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: 512, y: box.maxY),
            end: CGPoint(x: 512, y: box.minY),
            options: []
        )
    }

    // Subtle luminous indigo/cyan glow from upper-left.
    let glowColors = [
        CGColor(red: 0.28, green: 0.56, blue: 0.98, alpha: 0.36),
        CGColor(red: 0.28, green: 0.56, blue: 0.98, alpha: 0.0),
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 340, y: 760),
            startRadius: 0,
            endCenter: CGPoint(x: 340, y: 760),
            endRadius: 560,
            options: []
        )
    }

    // Subtle glass inner border ring.
    ctx.addPath(squircle)
    ctx.setLineWidth(4.0)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.strokePath()

    // Markdown rounded badge frame (classic iconic proportions).
    let badgeRect = CGRect(x: 208, y: 316, width: 608, height: 392)
    let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 58, cornerHeight: 58, transform: nil)

    // Subtle translucent glass fill inside the badge.
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.06))
    ctx.fillPath()
    ctx.setLineWidth(30.0)
    ctx.setStrokeColor(CGColor(red: 0.94, green: 0.97, blue: 1.0, alpha: 0.92))
    ctx.addPath(badgePath)
    ctx.strokePath()
    ctx.restoreGState()

    // Bold geometric "M" on the left inside the badge.
    let mPath = CGMutablePath()
    let mLeft: CGFloat = 290
    let mRight: CGFloat = 534
    let mMidX: CGFloat = (mLeft + mRight) / 2.0
    let mBottom: CGFloat = 406
    let mTop: CGFloat = 618
    let mValley: CGFloat = 492

    mPath.move(to: CGPoint(x: mLeft, y: mBottom))
    mPath.addLine(to: CGPoint(x: mLeft, y: mTop))
    mPath.addLine(to: CGPoint(x: mMidX, y: mValley))
    mPath.addLine(to: CGPoint(x: mRight, y: mTop))
    mPath.addLine(to: CGPoint(x: mRight, y: mBottom))

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    ctx.addPath(mPath)
    ctx.setLineWidth(44.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp sky-cyan downward arrow "↓" on the right inside the badge.
    let arrowX: CGFloat = 668
    let arrowTop: CGFloat = 618
    let arrowBottom: CGFloat = 408
    let headSpread: CGFloat = 62
    let headHeight: CGFloat = 64

    let arrowPath = CGMutablePath()
    arrowPath.move(to: CGPoint(x: arrowX, y: arrowTop))
    arrowPath.addLine(to: CGPoint(x: arrowX, y: arrowBottom + 8))
    arrowPath.move(to: CGPoint(x: arrowX - headSpread, y: arrowBottom + headHeight))
    arrowPath.addLine(to: CGPoint(x: arrowX, y: arrowBottom))
    arrowPath.addLine(to: CGPoint(x: arrowX + headSpread, y: arrowBottom + headHeight))

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 18, color: CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.55))
    ctx.addPath(arrowPath)
    ctx.setLineWidth(44.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(CGColor(red: 0.32, green: 0.80, blue: 1.0, alpha: 1.0))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState()
    image.unlockFocus()
    return image
}

func savePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    try data.write(to: url)
}

let args = CommandLine.arguments
let outputICNS = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let previewPNG = args.count > 2 ? args[2] : nil

let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let master = drawIcon(size: 1024)
if let previewPNG {
    try savePNG(master, pixels: 1024, to: URL(fileURLWithPath: previewPNG))
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in entries {
    try savePNG(master, pixels: px, to: tempDir.appendingPathComponent(name))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tempDir.path, "-o", outputICNS]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
print("Generated \(outputICNS)")

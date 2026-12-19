#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Builds an Apple-spec macOS AppIcon.iconset from Resources/AppIcon-Master.png:
// - Standard macOS Big Sur / Sonoma / Tahoe safe inset (~9.76% per side -> 824px inside 1024px)
// - Smooth continuous squircle mask (22.37% corner radius)
// - Subtle physical Dock drop shadow + crisp inner glass edge rim
// - Exact pixel-accurate PNG outputs for all 10 required .iconset slots + optional 512px preview PNG

let args = CommandLine.arguments
let outputDir = args.count > 1 ? args[1] : "build/AppIcon.iconset"
let masterPath = args.count > 2 ? args[2] : "Resources/AppIcon-Master.png"
let previewPath = args.count > 3 ? args[3] : nil

let fm = FileManager.default
try fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

guard let masterImage = NSImage(contentsOfFile: masterPath),
      let masterCG = masterImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
else {
    fputs("Error: could not load master icon artwork at \(masterPath)\n", stderr)
    exit(1)
}

func renderSquircleIcon(pixels px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    let gfx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = gfx
    let ctx = gfx.cgContext

    let size = CGFloat(px)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // Apple macOS icon grid spec: ~824x824 squircle centered inside 1024x1024 canvas
    let inset = size * 0.09765625
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.2237
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Physical Dock ambient shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.014),
        blur: size * 0.028,
        color: NSColor(calibratedWhite: 0.0, alpha: 0.36).cgColor
    )
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.10, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle and draw master artwork cleanly scaled
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    ctx.draw(masterCG, in: rect)

    // Subtle specular glass inner border for native macOS tactility
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.15).cgColor)
    ctx.setLineWidth(max(1.0, size * 0.0055))
    ctx.strokePath()
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let rep = renderSquircleIcon(pixels: px)
    if let png = rep.representation(using: .png, properties: [:]) {
        let url = URL(fileURLWithPath: outputDir).appendingPathComponent(filename)
        try png.write(to: url)
    }
}

if let previewPath {
    let rep = renderSquircleIcon(pixels: 512)
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: previewPath))
    }
}

print("Generated Apple-spec iconset at \(outputDir) from \(masterPath)")

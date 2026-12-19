#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders a polished native macOS app icon for Trace:
// Deep obsidian-slate squircle, subtle radar/origin arcs, luminous cyan-amber breadcrumb trail leading to a crisp file beacon.

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.iconset"
let fm = FileManager.default
try fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS icon safe inset (~10% padding for standard squircle proportions)
    let inset = size * 0.095
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225

    // Drop shadow behind squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.042,
        color: NSColor(calibratedWhite: 0, alpha: 0.34).cgColor
    )
    let squircle = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.11, blue: 0.16, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for internal layers
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Rich vertical gradient background (deep midnight slate -> ink indigo)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.14, green: 0.17, blue: 0.24, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.07, green: 0.09, blue: 0.14, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle radial aurora glow in upper-right origin point
    let originPoint = CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.73)
    let glowColors = [
        NSColor(calibratedRed: 0.24, green: 0.76, blue: 0.96, alpha: 0.30).cgColor,
        NSColor(calibratedRed: 0.24, green: 0.76, blue: 0.96, alpha: 0.0).cgColor
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: originPoint,
            startRadius: 0,
            endCenter: originPoint,
            endRadius: rect.width * 0.58,
            options: []
        )
    }

    // Fine concentric origin rings around the source node
    let ringRadii: [CGFloat] = [0.16, 0.30, 0.45, 0.62]
    for (idx, factor) in ringRadii.enumerated() {
        let r = rect.width * factor
        let ringRect = CGRect(x: originPoint.x - r, y: originPoint.y - r, width: r * 2, height: r * 2)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.56, green: 0.80, blue: 0.98, alpha: 0.14 - Double(idx) * 0.025).cgColor)
        ctx.setLineWidth(max(1.0, size * 0.0045))
        ctx.strokeEllipse(in: ringRect)
    }

    // Curved provenance trail from originPoint (top-right) to file destination (bottom-left)
    let destPoint = CGPoint(x: rect.minX + rect.width * 0.30, y: rect.minY + rect.height * 0.29)
    let ctrl1 = CGPoint(x: rect.minX + rect.width * 0.68, y: rect.minY + rect.height * 0.34)
    let ctrl2 = CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.64)

    let trailPath = CGMutablePath()
    trailPath.move(to: originPoint)
    trailPath.addCurve(to: destPoint, control1: ctrl1, control2: ctrl2)

    // Soft outer glow under trail
    ctx.saveGState()
    ctx.addPath(trailPath)
    ctx.setLineCap(.round)
    ctx.setLineWidth(size * 0.062)
    ctx.setStrokeColor(NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 0.22).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp gradient-stroked trail path
    ctx.saveGState()
    ctx.addPath(trailPath)
    ctx.setLineCap(.round)
    ctx.setLineWidth(size * 0.028)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let trailColors = [
        NSColor(calibratedRed: 0.32, green: 0.86, blue: 1.0, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.45, green: 0.64, blue: 1.0, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.98, green: 0.76, blue: 0.34, alpha: 1.0).cgColor
    ] as CFArray
    if let trailGrad = CGGradient(colorsSpace: colorSpace, colors: trailColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(trailGrad, start: originPoint, end: destPoint, options: [])
    }
    ctx.restoreGState()

    // Origin beacon (top-right globe/source node)
    let originOuterR = rect.width * 0.095
    let originInnerR = rect.width * 0.048
    ctx.setFillColor(NSColor(calibratedRed: 0.26, green: 0.84, blue: 1.0, alpha: 0.26).cgColor)
    ctx.fillEllipse(in: CGRect(x: originPoint.x - originOuterR, y: originPoint.y - originOuterR, width: originOuterR * 2, height: originOuterR * 2))
    ctx.setFillColor(NSColor(calibratedRed: 0.66, green: 0.95, blue: 1.0, alpha: 1.0).cgColor)
    ctx.fillEllipse(in: CGRect(x: originPoint.x - originInnerR, y: originPoint.y - originInnerR, width: originInnerR * 2, height: originInnerR * 2))

    // Destination document card (bottom-left crisp glass-like file sheet)
    let docW = rect.width * 0.27
    let docH = rect.height * 0.32
    let docRect = CGRect(x: destPoint.x - docW * 0.5, y: destPoint.y - docH * 0.5, width: docW, height: docH)
    let docCorner = docW * 0.18
    let docPath = CGPath(roundedRect: docRect, cornerWidth: docCorner, cornerHeight: docCorner, transform: nil)

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.012),
        blur: size * 0.03,
        color: NSColor(calibratedWhite: 0, alpha: 0.45).cgColor
    )
    ctx.addPath(docPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.96).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle document lines + warm amber provenance pin
    let lineX = docRect.minX + docW * 0.20
    let lineH = max(1.0, size * 0.016)
    let lineColor = NSColor(calibratedRed: 0.18, green: 0.22, blue: 0.32, alpha: 0.24).cgColor
    ctx.setFillColor(lineColor)
    for row in 0..<3 {
        let wFactor: CGFloat = row == 2 ? 0.42 : 0.60
        let y = docRect.minY + docH * (0.24 + CGFloat(row) * 0.17)
        let lr = CGRect(x: lineX, y: y, width: docW * wFactor, height: lineH)
        let lp = CGPath(roundedRect: lr, cornerWidth: lineH * 0.5, cornerHeight: lineH * 0.5, transform: nil)
        ctx.addPath(lp)
        ctx.fillPath()
    }

    // Amber verification dot on the document header
    let dotR = docW * 0.11
    let dotCenter = CGPoint(x: docRect.minX + docW * 0.28, y: docRect.maxY - docH * 0.22)
    ctx.setFillColor(NSColor(calibratedRed: 0.98, green: 0.68, blue: 0.22, alpha: 1.0).cgColor)
    ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2))

    // Top inner rim highlight for macOS tactile glass edge
    ctx.addPath(squircle)
    ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor)
    ctx.setLineWidth(max(1.0, size * 0.008))
    ctx.strokePath()

    ctx.restoreGState()
    image.unlockFocus()
    return image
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
    let img = drawIcon(size: CGFloat(px))

    // Ensure exact pixel dimensions (avoid Retina 2x scaling mismatch)
    let targetRep = NSBitmapImageRep(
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
    targetRep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: targetRep)
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()

    if let png = targetRep.representation(using: .png, properties: [:]) {
        let url = URL(fileURLWithPath: outputDir).appendingPathComponent(filename)
        try png.write(to: url)
    }
}
print("Generated iconset at \(outputDir)")

#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-AppIcon.icns>\n", stderr)
    exit(1)
}

let icnsURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderIcon(size: Int, dpi: Int) -> Data? {
    let s = CGFloat(size)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS squircle background inset (approx 9.5% padding)
    let inset = s * 0.09
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Outer subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.035, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.055, green: 0.067, blue: 0.102, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for gradient & artwork
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    // Deep obsidian to midnight indigo linear gradient
    let bgColors = [
        CGColor(red: 0.055, green: 0.067, blue: 0.106, alpha: 1.0),
        CGColor(red: 0.098, green: 0.118, blue: 0.188, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }

    // Ambient indigo/cyan glow in upper-left & center
    let glowColors = [
        CGColor(red: 0.48, green: 0.54, blue: 0.98, alpha: 0.36),
        CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 0.10),
        CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: s * 0.46, y: s * 0.54),
            startRadius: s * 0.02,
            endCenter: CGPoint(x: s * 0.46, y: s * 0.54),
            endRadius: s * 0.42,
            options: []
        )
    }

    // Subtle node-graph lines (ComfyUI motif)
    ctx.setLineWidth(max(1.5, s * 0.016))
    ctx.setStrokeColor(CGColor(red: 0.506, green: 0.549, blue: 0.973, alpha: 0.35))
    let p1 = CGPoint(x: s * 0.24, y: s * 0.67)
    let p2 = CGPoint(x: s * 0.46, y: s * 0.52)
    let p3 = CGPoint(x: s * 0.27, y: s * 0.36)
    let p4 = CGPoint(x: s * 0.72, y: s * 0.32)

    ctx.move(to: p1)
    ctx.addCurve(to: p2, control1: CGPoint(x: s * 0.36, y: s * 0.67), control2: CGPoint(x: s * 0.36, y: s * 0.52))
    ctx.strokePath()

    ctx.move(to: p3)
    ctx.addCurve(to: p2, control1: CGPoint(x: s * 0.37, y: s * 0.36), control2: CGPoint(x: s * 0.37, y: s * 0.52))
    ctx.strokePath()

    ctx.move(to: p2)
    ctx.addCurve(to: p4, control1: CGPoint(x: s * 0.60, y: s * 0.52), control2: CGPoint(x: s * 0.60, y: s * 0.32))
    ctx.strokePath()

    // Glowing node sockets
    for (pt, col) in [
        (p1, CGColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 0.95)),
        (p3, CGColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 0.95)),
        (p4, CGColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 0.95))
    ] {
        let r = s * 0.036
        ctx.setFillColor(col)
        ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
    }

    // Magnifying lens / scope ring
    let lensCenter = CGPoint(x: s * 0.48, y: s * 0.53)
    let lensRadius = s * 0.205
    let lensRect = CGRect(
        x: lensCenter.x - lensRadius,
        y: lensCenter.y - lensRadius,
        width: lensRadius * 2,
        height: lensRadius * 2
    )

    // Lens glass fill
    ctx.setFillColor(CGColor(red: 0.10, green: 0.13, blue: 0.22, alpha: 0.78))
    ctx.fillEllipse(in: lensRect)

    // Lens handle
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineWidth(s * 0.068)
    ctx.setStrokeColor(CGColor(red: 0.647, green: 0.706, blue: 0.988, alpha: 0.95))
    ctx.move(to: CGPoint(x: lensCenter.x + lensRadius * 0.72, y: lensCenter.y - lensRadius * 0.72))
    ctx.addLine(to: CGPoint(x: s * 0.76, y: s * 0.25))
    ctx.strokePath()
    ctx.restoreGState()

    // Lens outer ring
    ctx.setLineWidth(s * 0.046)
    ctx.setStrokeColor(CGColor(red: 0.647, green: 0.706, blue: 0.988, alpha: 1.0))
    ctx.strokeEllipse(in: lensRect)

    // Four-point AI sparkle inside lens
    let sparkR = s * 0.095
    let sparkInner = s * 0.025
    let sparkPath = CGMutablePath()
    sparkPath.move(to: CGPoint(x: lensCenter.x, y: lensCenter.y + sparkR))
    sparkPath.addQuadCurve(to: CGPoint(x: lensCenter.x + sparkR, y: lensCenter.y), control: CGPoint(x: lensCenter.x + sparkInner, y: lensCenter.y + sparkInner))
    sparkPath.addQuadCurve(to: CGPoint(x: lensCenter.x, y: lensCenter.y - sparkR), control: CGPoint(x: lensCenter.x + sparkInner, y: lensCenter.y - sparkInner))
    sparkPath.addQuadCurve(to: CGPoint(x: lensCenter.x - sparkR, y: lensCenter.y), control: CGPoint(x: lensCenter.x - sparkInner, y: lensCenter.y - sparkInner))
    sparkPath.addQuadCurve(to: CGPoint(x: lensCenter.x, y: lensCenter.y + sparkR), control: CGPoint(x: lensCenter.x - sparkInner, y: lensCenter.y + sparkInner))
    sparkPath.closeSubpath()

    ctx.setFillColor(CGColor(red: 0.95, green: 0.97, blue: 1.0, alpha: 0.96))
    ctx.addPath(sparkPath)
    ctx.fillPath()

    // Inner squircle luminous hairline border
    ctx.addPath(bgPath)
    ctx.setLineWidth(max(1.5, s * 0.012))
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14))
    ctx.strokePath()

    ctx.restoreGState()

    guard let image = ctx.makeImage() else { return nil }
    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return mutableData as Data
}

let icnsEntries: [(fourCC: String, px: Int, dpi: Int)] = [
    ("icp4", 16, 72),
    ("ic11", 32, 144),
    ("icp5", 32, 72),
    ("ic12", 64, 144),
    ("ic07", 128, 72),
    ("ic13", 256, 144),
    ("ic08", 256, 72),
    ("ic14", 512, 144),
    ("ic09", 512, 72),
    ("ic10", 1024, 144)
]

var body = Data()
for entry in icnsEntries {
    guard let pngData = renderIcon(size: entry.px, dpi: entry.dpi) else {
        fputs("Failed to render \(entry.fourCC) (\(entry.px)px)\n", stderr)
        exit(1)
    }
    body.append(Data(entry.fourCC.utf8))
    var chunkSize = UInt32(pngData.count + 8).bigEndian
    body.append(Data(bytes: &chunkSize, count: 4))
    body.append(pngData)
}

var icns = Data("icns".utf8)
var totalSize = UInt32(body.count + 8).bigEndian
icns.append(Data(bytes: &totalSize, count: 4))
icns.append(body)

try icns.write(to: icnsURL)
print("Generated macOS icon at \(icnsURL.path) (\(icns.count) bytes)")

#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

/// Generates a minimalist, Apple-style squircle macOS app icon (`Resources/kkTool.icns`)
/// featuring a subtle `kk` typographic mark and a warm terracotta precision dot.

let outputPath: String = {
    if CommandLine.arguments.count > 1 {
        return CommandLine.arguments[1]
    }
    return "Resources/kkTool.icns"
}()

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS HIG icon canvas inset (~9.7% margin around squircle)
    let inset = s * 0.097
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225

    // Subtle elevation shadow
    ctx.saveGState()
    let squirclePath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.042,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.22)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.96, blue: 0.945, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Porcelain off-white subtle vertical surface gradient
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.985, green: 0.984, blue: 0.976, alpha: 1.0),
        CGColor(red: 0.918, green: 0.916, blue: 0.902, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: s / 2, y: rect.maxY),
        end: CGPoint(x: s / 2, y: rect.minY),
        options: []
    )

    // Subtle top inner rim light
    let rimPath = CGPath(
        roundedRect: rect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004)),
        cornerWidth: radius * 0.98,
        cornerHeight: radius * 0.98,
        transform: nil
    )
    ctx.addPath(rimPath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.85))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()
    ctx.restoreGState()

    // Crisp outer hairline border
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.09))
    ctx.setLineWidth(max(0.75, s * 0.006))
    ctx.strokePath()
    ctx.restoreGState()

    // Draw custom geometric "kk" mark in deep ink charcoal (#1C1C1E)
    // Drawn with vector geometry for razor-sharp rendering at every pixel size (16px..1024px)
    let ink = CGColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
    let strokeW = rect.width * 0.088

    func drawLowercaseK(originX: CGFloat, baseY: CGFloat, stemHeight: CGFloat, armWidth: CGFloat) {
        ctx.saveGState()
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(strokeW)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Vertical stem
        ctx.beginPath()
        ctx.move(to: CGPoint(x: originX, y: baseY))
        ctx.addLine(to: CGPoint(x: originX, y: baseY + stemHeight))
        ctx.strokePath()

        // Diagonal upper & lower arms meeting slightly right of stem
        let midY = baseY + stemHeight * 0.36
        let topArmY = baseY + stemHeight * 0.62
        let jointX = originX + strokeW * 0.24

        ctx.beginPath()
        ctx.move(to: CGPoint(x: originX + armWidth, y: topArmY))
        ctx.addLine(to: CGPoint(x: jointX, y: midY))
        ctx.addLine(to: CGPoint(x: originX + armWidth * 1.04, y: baseY))
        ctx.strokePath()

        ctx.restoreGState()
    }

    let stemH = rect.height * 0.46
    let armW = rect.width * 0.185
    let baseY = rect.minY + rect.height * 0.27
    let firstX = rect.minX + rect.width * 0.225
    let secondX = rect.minX + rect.width * 0.515

    drawLowercaseK(originX: firstX, baseY: baseY, stemHeight: stemH, armWidth: armW)
    drawLowercaseK(originX: secondX, baseY: baseY, stemHeight: stemH, armWidth: armW)

    // Minimalist playful terracotta-coral accent dot at top-right of the second 'k'
    let dotRadius = rect.width * 0.052
    let dotCenter = CGPoint(
        x: secondX + armW * 0.96,
        y: baseY + stemH - dotRadius * 0.35
    )
    ctx.saveGState()
    ctx.setFillColor(CGColor(red: 0.878, green: 0.353, blue: 0.278, alpha: 1.0)) // #E05A47
    ctx.fillEllipse(in: CGRect(
        x: dotCenter.x - dotRadius,
        y: dotCenter.y - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2
    ))
    ctx.restoreGState()

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("kkTool-\(UUID().uuidString).iconset", isDirectory: true)
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let specs: [(name: String, pixels: Int)] = [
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

for spec in specs {
    let png = renderIcon(size: spec.pixels)
    try png.write(to: tmpDir.appendingPathComponent(spec.name))
}

let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpDir.path, "-o", outURL.path]
try proc.run()
proc.waitUntilExit()

guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with exit code \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}

print("Generated icon: \(outURL.path)")

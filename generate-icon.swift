import AppKit
import CoreGraphics
import Foundation

func renderLunaNotchIcon(size: CGFloat) -> CGImage? {
    let width = Int(size)
    let height = Int(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS Big Sur+ standard squircle padding (~10% outer margin so shadow breathes cleanly)
    let inset = size * 0.095
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let squirclePath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // 1. Soft outer drop shadow under the squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.018),
        blur: size * 0.045,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.045, blue: 0.07, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip everything inside the obsidian squircle
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // 2. Deep obsidian glass base gradient
    let baseColors = [
        CGColor(red: 0.09, green: 0.10, blue: 0.15, alpha: 1.0),
        CGColor(red: 0.035, green: 0.038, blue: 0.06, alpha: 1.0),
        CGColor(red: 0.015, green: 0.017, blue: 0.028, alpha: 1.0)
    ] as CFArray
    if let baseGrad = CGGradient(colorsSpace: colorSpace, colors: baseColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            baseGrad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // 3. Soft luminous ambient LunaNotch glow behind the Dynamic Island pill (indigo -> cyan -> violet)
    let leftGlowColors = [
        CGColor(red: 0.36, green: 0.24, blue: 0.95, alpha: 0.58),
        CGColor(red: 0.22, green: 0.16, blue: 0.72, alpha: 0.22),
        CGColor(red: 0.10, green: 0.08, blue: 0.35, alpha: 0.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: leftGlowColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawRadialGradient(
            grad,
            startCenter: CGPoint(x: rect.midX - rect.width * 0.16, y: rect.midY + rect.height * 0.04),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX - rect.width * 0.16, y: rect.midY + rect.height * 0.04),
            endRadius: rect.width * 0.48,
            options: []
        )
    }

    let rightGlowColors = [
        CGColor(red: 0.14, green: 0.76, blue: 0.96, alpha: 0.54),
        CGColor(red: 0.10, green: 0.50, blue: 0.85, alpha: 0.20),
        CGColor(red: 0.05, green: 0.20, blue: 0.45, alpha: 0.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: rightGlowColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawRadialGradient(
            grad,
            startCenter: CGPoint(x: rect.midX + rect.width * 0.16, y: rect.midY - rect.height * 0.04),
            startRadius: 0,
            endCenter: CGPoint(x: rect.midX + rect.width * 0.16, y: rect.midY - rect.height * 0.04),
            endRadius: rect.width * 0.46,
            options: []
        )
    }

    // Subtle top glass sheen highlight
    let sheenColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.02),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
    ] as CFArray
    if let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 0.38, 1.0]) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.midY),
            options: []
        )
    }

    // 4. Floating Obsidian Dynamic Island Pill in the center
    let pillW = rect.width * 0.68
    let pillH = rect.height * 0.295
    let pillRect = CGRect(
        x: rect.midX - pillW / 2,
        y: rect.midY - pillH / 2,
        width: pillW,
        height: pillH
    )
    let pillRadius = pillH / 2
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillRadius, cornerHeight: pillRadius, transform: nil)

    // Pill shadow + pure obsidian fill
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.012),
        blur: size * 0.036,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.72)
    )
    ctx.addPath(pillPath)
    ctx.setFillColor(CGColor(red: 0.02, green: 0.022, blue: 0.03, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    // Pill luminous glass rim stroke
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setLineWidth(size * 0.0045)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.24))
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Crisp Luminous 5-Bar Soundwave Motif inside the Pill
    let barHeights: [CGFloat] = [0.30, 0.58, 0.80, 0.52, 0.26]
    let barW = pillW * 0.056
    let barSpacing = pillW * 0.068
    let totalBarsW = CGFloat(barHeights.count) * barW + CGFloat(barHeights.count - 1) * barSpacing
    let startX = pillRect.midX - totalBarsW / 2

    let waveColors = [
        CGColor(red: 0.96, green: 0.99, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.62, green: 0.92, blue: 1.0, alpha: 1.0)
    ] as CFArray
    let waveGrad = CGGradient(colorsSpace: colorSpace, colors: waveColors, locations: [0.0, 1.0])

    for (idx, factor) in barHeights.enumerated() {
        let h = pillH * 0.68 * factor
        let x = startX + CGFloat(idx) * (barW + barSpacing)
        let y = pillRect.midY - h / 2
        let barRect = CGRect(x: x, y: y, width: barW, height: h)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)

        // Soft cyan-white bloom behind each bar
        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: size * 0.022,
            color: CGColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 0.65)
        )
        ctx.addPath(barPath)
        ctx.setFillColor(CGColor(red: 0.85, green: 0.96, blue: 1.0, alpha: 1.0))
        ctx.fillPath()
        ctx.restoreGState()

        // Crisp vertical gradient fill
        ctx.saveGState()
        ctx.addPath(barPath)
        ctx.clip()
        if let waveGrad {
            ctx.drawLinearGradient(
                waveGrad,
                start: CGPoint(x: barRect.midX, y: barRect.maxY),
                end: CGPoint(x: barRect.midX, y: barRect.minY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    // 6. Subtle inner glass rim border on the squircle
    ctx.addPath(squirclePath)
    ctx.setLineWidth(size * 0.0055)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
    ctx.strokePath()

    ctx.restoreGState()
    return ctx.makeImage()
}

func savePNG(_ cgImage: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: cgImage)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 1)
    }
    try data.write(to: url)
}

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assetsDir = cwd.appendingPathComponent("Assets", isDirectory: true)
let iconsetDir = assetsDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let specs: [(String, CGFloat)] = [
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
    guard let img = renderLunaNotchIcon(size: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try savePNG(img, to: iconsetDir.appendingPathComponent(filename))
    if px == 1024 {
        try savePNG(img, to: assetsDir.appendingPathComponent("AppIcon.png"))
    }
}

print("Generated AppIcon.iconset and AppIcon.png")

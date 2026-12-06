import AppKit
import CoreGraphics
import Foundation

/// Renders the flat-luminous macOS Safari-inspired SafaPi icon at the requested pixel resolution.
func renderSafariMatchedIcon(pixels: Int) -> NSBitmapImageRep {
    let s = CGFloat(pixels)
    let bitmap = NSBitmapImageRep(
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
    )!

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high

    // 1. White macOS HIG squircle tile (matches Apple's latest Safari tile proportions).
    let tileInset = s * 0.097
    let tileSize = s - tileInset * 2.0
    let tileRect = CGRect(x: tileInset, y: tileInset, width: tileSize, height: tileSize)
    let tileRadius = tileSize * 0.225
    let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: tileRadius, yRadius: tileRadius)

    NSGraphicsContext.saveGraphicsState()
    let tileShadow = NSShadow()
    tileShadow.shadowColor = NSColor(white: 0.0, alpha: 0.14)
    tileShadow.shadowOffset = NSSize(width: 0, height: -s * 0.010)
    tileShadow.shadowBlurRadius = s * 0.022
    tileShadow.set()
    NSColor.white.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    let tileGrad = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 1.000, green: 1.000, blue: 1.000, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 0.980, green: 0.985, blue: 0.992, alpha: 1.0), 0.65),
        (NSColor(srgbRed: 0.945, green: 0.953, blue: 0.968, alpha: 1.0), 1.0)
    )!
    tileGrad.draw(in: tilePath, angle: -90)

    NSColor(white: 0.0, alpha: 0.06).setStroke()
    tilePath.lineWidth = max(1.0, s * 0.002)
    tilePath.stroke()

    // 2. Flat-luminous Apple Safari Azure disc with soft ambient edge shadow (no 3D metallic bezel).
    let discDiameter = s * 0.646
    let discRadius = discDiameter * 0.5
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let discRect = CGRect(
        x: center.x - discRadius,
        y: center.y - discRadius,
        width: discDiameter,
        height: discDiameter
    )
    let discPath = NSBezierPath(ovalIn: discRect)

    NSGraphicsContext.saveGraphicsState()
    let discGlow = NSShadow()
    discGlow.shadowColor = NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 0.22)
    discGlow.shadowOffset = NSSize(width: 0, height: -s * 0.004)
    discGlow.shadowBlurRadius = s * 0.014
    discGlow.set()
    NSColor(srgbRed: 0.00, green: 0.50, blue: 1.00, alpha: 1.0).setFill()
    discPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    let discGrad = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 0.020, green: 0.768, blue: 1.000, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 0.000, green: 0.515, blue: 1.000, alpha: 1.0), 0.55),
        (NSColor(srgbRed: 0.000, green: 0.365, blue: 0.980, alpha: 1.0), 1.0)
    )!
    discGrad.draw(in: discPath, angle: -90)

    // Subtle luminous azure rim inside the disc edge.
    let rimInset = s * 0.003
    let rimPath = NSBezierPath(ovalIn: discRect.insetBy(dx: rimInset, dy: rimInset))
    NSColor(srgbRed: 0.42, green: 0.90, blue: 1.00, alpha: 0.45).setStroke()
    rimPath.lineWidth = max(1.0, s * 0.004)
    rimPath.stroke()

    // 3. 32 crisp rounded cyan dial ticks matching Safari's dial cadence.
    let tickCount = 32
    let outerR = discRadius - s * 0.028
    let majorLen = s * 0.052
    let minorLen = s * 0.028
    for idx in 0..<tickCount {
        let angle = CGFloat.pi / 2.0 - CGFloat(idx) * (2.0 * .pi / CGFloat(tickCount))
        let isMajor = idx % 2 == 0
        let innerR = outerR - (isMajor ? majorLen : minorLen)
        let tick = NSBezierPath()
        tick.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
        tick.line(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
        tick.lineCapStyle = .round
        tick.lineWidth = max(1.0, s * (isMajor ? 0.0115 : 0.0105))
        NSColor(srgbRed: 0.45, green: 0.91, blue: 1.00, alpha: isMajor ? 0.92 : 0.80).setStroke()
        tick.stroke()
    }

    // Helper for SVG-style top-left (512x512 viewBox) -> AppKit bottom-left coordinates.
    let u = s / 512.0
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x * u, y: (512.0 - y) * u)
    }

    // 4. Flat-layered geometric two-tone π glyph (pure white legs + Safari needle red top bar).
    // Soft ambient shadow cast onto the blue dial (no heavy bevel or metallic gradient).
    let leftLeg = NSBezierPath()
    leftLeg.move(to: pt(208, 200))
    leftLeg.line(to: pt(238, 200))
    leftLeg.curve(to: pt(202, 348), controlPoint1: pt(233, 272), controlPoint2: pt(221, 326))
    leftLeg.curve(to: pt(178, 344), controlPoint1: pt(194, 357), controlPoint2: pt(183, 355))
    leftLeg.curve(to: pt(177, 326), controlPoint1: pt(173, 338), controlPoint2: pt(173, 331))
    leftLeg.curve(to: pt(208, 200), controlPoint1: pt(196, 304), controlPoint2: pt(205, 258))
    leftLeg.close()

    let rightLeg = NSBezierPath()
    rightLeg.move(to: pt(279, 200))
    rightLeg.line(to: pt(309, 200))
    rightLeg.line(to: pt(306, 304))
    rightLeg.curve(to: pt(322, 324), controlPoint1: pt(305, 318), controlPoint2: pt(312, 324))
    rightLeg.curve(to: pt(338, 321), controlPoint1: pt(329, 324), controlPoint2: pt(334, 322))
    rightLeg.curve(to: pt(342, 337), controlPoint1: pt(342, 320), controlPoint2: pt(345, 330))
    rightLeg.curve(to: pt(308, 352), controlPoint1: pt(335, 348), controlPoint2: pt(322, 353))
    rightLeg.curve(to: pt(274, 310), controlPoint1: pt(286, 351), controlPoint2: pt(273, 335))
    rightLeg.line(to: pt(279, 200))
    rightLeg.close()

    NSGraphicsContext.saveGraphicsState()
    let legShadow = NSShadow()
    legShadow.shadowColor = NSColor(srgbRed: 0.00, green: 0.14, blue: 0.45, alpha: 0.24)
    legShadow.shadowOffset = NSSize(width: 0, height: -s * 0.006)
    legShadow.shadowBlurRadius = s * 0.014
    legShadow.set()
    NSColor.white.setFill()
    leftLeg.fill()
    rightLeg.fill()
    NSGraphicsContext.restoreGraphicsState()

    let legGrad = NSGradient(
        starting: NSColor.white,
        ending: NSColor(srgbRed: 0.94, green: 0.96, blue: 0.99, alpha: 1.0)
    )!
    legGrad.draw(in: leftLeg, angle: -90)
    legGrad.draw(in: rightLeg, angle: -90)

    // Safari needle red top bar (#FF291B -> #FF3B30).
    let topBar = NSBezierPath()
    topBar.move(to: pt(218, 174))
    topBar.line(to: pt(341, 174))
    topBar.curve(to: pt(354, 187), controlPoint1: pt(349, 174), controlPoint2: pt(354, 179))
    topBar.curve(to: pt(341, 201), controlPoint1: pt(354, 195), controlPoint2: pt(349, 201))
    topBar.line(to: pt(219, 201))
    topBar.curve(to: pt(183, 224), controlPoint1: pt(201, 201), controlPoint2: pt(190, 210))
    topBar.curve(to: pt(165, 227), controlPoint1: pt(178, 232), controlPoint2: pt(170, 232))
    topBar.curve(to: pt(163, 210), controlPoint1: pt(160, 222), controlPoint2: pt(160, 215))
    topBar.curve(to: pt(218, 174), controlPoint1: pt(175, 186), controlPoint2: pt(194, 174))
    topBar.close()

    NSGraphicsContext.saveGraphicsState()
    let barShadow = NSShadow()
    barShadow.shadowColor = NSColor(srgbRed: 0.00, green: 0.12, blue: 0.42, alpha: 0.22)
    barShadow.shadowOffset = NSSize(width: 0, height: -s * 0.004)
    barShadow.shadowBlurRadius = s * 0.009
    barShadow.set()
    NSColor(srgbRed: 1.000, green: 0.165, blue: 0.105, alpha: 1.0).setFill()
    topBar.fill()
    NSGraphicsContext.restoreGraphicsState()

    let barGrad = NSGradient(
        starting: NSColor(srgbRed: 1.000, green: 0.165, blue: 0.105, alpha: 1.0),
        ending: NSColor(srgbRed: 1.000, green: 0.240, blue: 0.195, alpha: 1.0)
    )!
    barGrad.draw(in: topBar, angle: -20)

    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

let args = CommandLine.arguments
if args.count >= 4 && args[1] == "--export-png" {
    let dest = URL(fileURLWithPath: args[2])
    let size = max(16, Int(args[3]) ?? 512)
    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = renderSafariMatchedIcon(pixels: size)
    try rep.representation(using: .png, properties: [:])!.write(to: dest)
} else if args.count >= 2 {
    let output = URL(fileURLWithPath: args[1], isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = base * scale
            let bitmap = renderSafariMatchedIcon(pixels: pixels)
            let suffix = scale == 2 ? "@2x" : ""
            try bitmap.representation(using: .png, properties: [:])!
                .write(to: output.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
        }
    }
} else {
    fputs("Usage: make-icon.swift <iconset_dir> | --export-png <path> <size>\n", stderr)
    exit(2)
}

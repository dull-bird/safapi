import AppKit
import CoreGraphics
import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let scriptURL = URL(fileURLWithPath: #filePath)
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let masterIconURL = repoRoot.appendingPathComponent("Resources/AppIcon-1024.png")

let masterCGImage: CGImage? = {
    guard FileManager.default.fileExists(atPath: masterIconURL.path),
          let nsImage = NSImage(contentsOf: masterIconURL),
          let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return nil
    }
    return cgImage
}()

func renderProceduralIcon(pixels: Int) -> NSBitmapImageRep {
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
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let tile = NSBezierPath(roundedRect: NSRect(x: s * 0.045, y: s * 0.045, width: s * 0.91, height: s * 0.91), xRadius: s * 0.20, yRadius: s * 0.20)
    NSGradient(starting: NSColor(white: 1, alpha: 1), ending: NSColor(red: 0.83, green: 0.88, blue: 0.95, alpha: 1))!.draw(in: tile, angle: -90)
    let face = NSBezierPath(ovalIn: NSRect(x: s * 0.115, y: s * 0.115, width: s * 0.77, height: s * 0.77))
    NSGradient(starting: NSColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 1), ending: NSColor(red: 0.02, green: 0.28, blue: 0.84, alpha: 1))!.draw(in: face, angle: -90)
    NSColor.white.withAlphaComponent(0.9).setStroke()
    face.lineWidth = s * 0.014
    face.stroke()
    for tick in 0..<60 {
        let angle = CGFloat(tick) * .pi / 30, major = tick % 5 == 0
        let outer = s * 0.347, inner = s * (major ? 0.300 : 0.323)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: s * 0.5 + cos(angle) * inner, y: s * 0.5 + sin(angle) * inner))
        path.line(to: NSPoint(x: s * 0.5 + cos(angle) * outer, y: s * 0.5 + sin(angle) * outer))
        path.lineWidth = s * (major ? 0.009 : 0.005)
        NSColor.white.withAlphaComponent(major ? 0.9 : 0.55).setStroke()
        path.stroke()
    }
    let legs = NSBezierPath()
    legs.lineWidth = s * 0.058
    legs.lineCapStyle = .round
    legs.lineJoinStyle = .round
    legs.move(to: NSPoint(x: s * 0.425, y: s * 0.61))
    legs.curve(to: NSPoint(x: s * 0.365, y: s * 0.335), controlPoint1: NSPoint(x: s * 0.42, y: s * 0.49), controlPoint2: NSPoint(x: s * 0.405, y: s * 0.38))
    legs.move(to: NSPoint(x: s * 0.585, y: s * 0.61))
    legs.line(to: NSPoint(x: s * 0.585, y: s * 0.38))
    legs.curve(to: NSPoint(x: s * 0.665, y: s * 0.365), controlPoint1: NSPoint(x: s * 0.585, y: s * 0.325), controlPoint2: NSPoint(x: s * 0.625, y: s * 0.325))
    NSColor.white.setStroke()
    legs.stroke()
    let bar = NSBezierPath()
    bar.lineWidth = s * 0.065
    bar.lineCapStyle = .round
    bar.move(to: NSPoint(x: s * 0.315, y: s * 0.625))
    bar.line(to: NSPoint(x: s * 0.695, y: s * 0.625))
    NSColor(red: 0.98, green: 0.22, blue: 0.29, alpha: 1).setStroke()
    bar.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap
}

func renderMasterResampled(cgImage: CGImage, pixels: Int) -> NSBitmapImageRep {
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: pixels * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.interpolationQuality = .high
    ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return NSBitmapImageRep(cgImage: ctx.makeImage()!)
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = base * scale
        let bitmap = masterCGImage.map { renderMasterResampled(cgImage: $0, pixels: pixels) }
            ?? renderProceduralIcon(pixels: pixels)
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: output.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
    }
}

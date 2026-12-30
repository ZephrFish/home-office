// Draws AppIcon.icns. Run after changing the design: swift make-icon.swift
import AppKit

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// A monitor with three sliders, on a 1024-point canvas with the origin at the bottom left.
func draw(in context: CGContext) {
    // Apple's icon grid: an 824-point tile centered on the canvas.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.saveGState()
    context.addPath(rounded(tile, 185))
    context.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0x4F8DFF), color(0x3A2FC4)] as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])
    context.restoreGState()

    let white = color(0xFFFFFF)
    context.setFillColor(white)
    context.fill(CGRect(x: 462, y: 262, width: 100, height: 90))
    context.addPath(rounded(CGRect(x: 372, y: 232, width: 280, height: 52), 26))
    context.fillPath()
    context.addPath(rounded(CGRect(x: 212, y: 336, width: 600, height: 440), 64))
    context.fillPath()
    context.setFillColor(color(0x1B1A4B))
    context.addPath(rounded(CGRect(x: 252, y: 376, width: 520, height: 360), 32))
    context.fillPath()

    let track = (start: CGFloat(316), end: CGFloat(708))
    context.setLineCap(.round)
    context.setLineWidth(28)
    for (y, level, tint) in [(656, 0.72, 0xFFC94D), (556, 0.34, 0x5CE1B9), (456, 0.58, 0x6FB1FF)] as [(CGFloat, CGFloat, Int)] {
        let knob = track.start + (track.end - track.start) * level
        for (from, to, stroke) in [(track.start, track.end, color(0x45448A)), (track.start, knob, color(tint))] {
            context.setStrokeColor(stroke)
            context.move(to: CGPoint(x: from, y: y))
            context.addLine(to: CGPoint(x: to, y: y))
            context.strokePath()
        }
        context.setFillColor(white)
        context.fillEllipse(in: CGRect(x: knob - 36, y: y - 36, width: 72, height: 72))
    }
}

let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw(in: context)
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}

let iconutil = try Process.run(
    URL(filePath: "/usr/bin/iconutil"), arguments: ["--convert", "icns", "--output", "AppIcon.icns", iconset.path])
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote AppIcon.icns" : "iconutil failed")

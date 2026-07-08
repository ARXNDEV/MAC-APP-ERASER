// Renders AppEraser's icon as an .iconset directory.
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset>\n".utf8))
    exit(1)
}
let iconsetPath = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

func render(_ pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    defer { NSGraphicsContext.restoreGraphicsState() }

    let s = CGFloat(pixels)

    // macOS-style rounded square with margin
    let margin = s * 0.09
    let rect = NSRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let squircle = NSBezierPath(roundedRect: rect, xRadius: s * 0.185, yRadius: s * 0.185)
    NSGradient(
        starting: NSColor(calibratedRed: 0.98, green: 0.36, blue: 0.28, alpha: 1),
        ending: NSColor(calibratedRed: 0.72, green: 0.09, blue: 0.16, alpha: 1)
    )!.draw(in: squircle, angle: -90)

    // Subtle top highlight
    let highlight = NSBezierPath(roundedRect: rect.insetBy(dx: s * 0.01, dy: s * 0.01), xRadius: s * 0.18, yRadius: s * 0.18)
    NSColor.white.withAlphaComponent(0.12).setStroke()
    highlight.lineWidth = max(1, s * 0.008)
    highlight.stroke()

    // White trash glyph
    if let symbol = NSImage(systemSymbolName: "trash.fill", accessibilityDescription: nil),
       let configured = symbol.withSymbolConfiguration(.init(pointSize: s * 0.45, weight: .medium)) {
        let tinted = NSImage(size: configured.size, flipped: false) { drawRect in
            configured.draw(in: drawRect)
            NSColor.white.set()
            drawRect.fill(using: .sourceAtop)
            return true
        }
        let glyphSize = tinted.size
        let scale = (s * 0.52) / max(glyphSize.width, glyphSize.height)
        let w = glyphSize.width * scale
        let h = glyphSize.height * scale
        tinted.draw(
            in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h),
            from: .zero, operation: .sourceOver, fraction: 1
        )
    }

    return rep
}

let variants: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, pixels) in variants {
    let rep = render(pixels)
    let png = rep.representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: "\(iconsetPath)/\(name).png"))
}
print("Wrote \(variants.count) images to \(iconsetPath)")

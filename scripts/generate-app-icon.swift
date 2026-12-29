import AppKit
import Foundation

let canvasSize: CGFloat = 1024
let outputPath = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"

func roundedRect(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func drawBackground() {
    // A transparent margin keeps the icon aligned with the Dock and Finder grid.
    let bounds = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tile = roundedRect(bounds, radius: 192)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
    shadow.shadowOffset = NSSize(width: 0, height: -15)
    shadow.shadowBlurRadius = 30
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.orange.setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0.82, green: 0.23, blue: 0.01, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.41, blue: 0.04, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.69, blue: 0.14, alpha: 1)
    ])
    gradient?.draw(in: tile, angle: 70)
}

func drawGlassTile() {
    let rect = NSRect(x: 110, y: 110, width: 804, height: 804)
    let panel = roundedRect(rect, radius: 184)

    NSGradient(colors: [
        NSColor.white.withAlphaComponent(0.02),
        NSColor.white.withAlphaComponent(0.16)
    ])?.draw(in: panel, angle: 90)

    NSGraphicsContext.saveGraphicsState()
    panel.addClip()

    NSColor.white.withAlphaComponent(0.105).setFill()
    NSBezierPath(ovalIn: NSRect(x: -170, y: 550, width: 1260, height: 710)).fill()

    NSGraphicsContext.restoreGraphicsState()

    NSColor.white.withAlphaComponent(0.64).setStroke()
    panel.lineWidth = 3
    panel.stroke()

    let innerRim = roundedRect(rect.insetBy(dx: 12, dy: 12), radius: 172)
    NSColor.white.withAlphaComponent(0.18).setStroke()
    innerRim.lineWidth = 1
    innerRim.stroke()
}

func drawWordmark() {
    let font = NSFont(name: "AvenirNext-HeavyItalic", size: 324)
        ?? NSFontManager.shared.convert(
            NSFont.systemFont(ofSize: 286, weight: .heavy),
            toHaveTrait: .italicFontMask
        )

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedRed: 0.48, green: 0.12, blue: 0.01, alpha: 0.36)
    shadow.shadowBlurRadius = 12
    shadow.shadowOffset = NSSize(width: 0, height: -4)

    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white,
        .kern: -14,
        .shadow: shadow
    ]
    let wordmark = NSAttributedString(string: "iApi", attributes: attributes)
    let size = wordmark.size()
    wordmark.draw(
        at: NSPoint(
            x: (canvasSize - size.width) / 2,
            y: (canvasSize - size.height) / 2 - 8
        )
    )
}

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(canvasSize),
    pixelsHigh: Int(canvasSize),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let graphicsContext = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fatalError("Unable to create the application icon drawing context.")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = graphicsContext
graphicsContext.imageInterpolation = .high
drawBackground()
drawGlassTile()
drawWordmark()
graphicsContext.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Unable to render the application icon.")
}

try pngData.write(to: URL(fileURLWithPath: outputPath), options: .atomic)

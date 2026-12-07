import AppKit
import Foundation

let canvasSize: CGFloat = 1024
let outputPath = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"

func roundedRect(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func drawBackground() {
    let bounds = NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize)
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.10, green: 0.27, blue: 0.60, alpha: 1),
        NSColor(calibratedRed: 0.17, green: 0.43, blue: 0.82, alpha: 1),
        NSColor(calibratedRed: 0.31, green: 0.61, blue: 0.96, alpha: 1)
    ])
    gradient?.draw(in: bounds, angle: 42)
}

func drawGlassTile() {
    let rect = NSRect(x: 82, y: 82, width: 860, height: 860)
    let panel = roundedRect(rect, radius: 230)

    NSGradient(colors: [
        NSColor.white.withAlphaComponent(0.22),
        NSColor.white.withAlphaComponent(0.08)
    ])?.draw(in: panel, angle: 90)

    NSGraphicsContext.saveGraphicsState()
    panel.addClip()

    NSColor.white.withAlphaComponent(0.11).setFill()
    NSBezierPath(ovalIn: NSRect(x: 430, y: 620, width: 700, height: 480)).fill()

    NSGraphicsContext.restoreGraphicsState()

    NSColor.white.withAlphaComponent(0.64).setStroke()
    panel.lineWidth = 3
    panel.stroke()

    let innerRim = roundedRect(rect.insetBy(dx: 12, dy: 12), radius: 220)
    NSColor.white.withAlphaComponent(0.18).setStroke()
    innerRim.lineWidth = 1
    innerRim.stroke()
}

func drawWordmark() {
    let font = NSFont(name: "AvenirNext-HeavyItalic", size: 300)
        ?? NSFontManager.shared.convert(
            NSFont.systemFont(ofSize: 286, weight: .heavy),
            toHaveTrait: .italicFontMask
        )

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedRed: 0.05, green: 0.17, blue: 0.40, alpha: 0.20)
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

// Draws the background of the .dmg window: swift app/dmg/background.swift OUT.tiff
import AppKit

let size = NSSize(width: 640, height: 400)
func draw(_ scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size   // before drawing: this is what makes it a 1x or 2x picture
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [NSColor(white: 0.98, alpha: 1), NSColor(white: 0.90, alpha: 1)])!.draw(in: NSRect(origin: .zero, size: size), angle: -90)
    func text(_ s: String, _ y: CGFloat, _ font: NSFont, _ gray: CGFloat) {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(white: gray, alpha: 1)])
        a.draw(at: NSPoint(x: (size.width - a.size().width) / 2, y: y))
    }
    text("Drag GameBridge to Applications", 334, .systemFont(ofSize: 22, weight: .semibold), 0.13)
    text("Arrastra GameBridge a Aplicaciones", 308, .systemFont(ofSize: 14), 0.40)
    // Between the two icons, which sit 190 points from the top.
    let arrow = NSBezierPath(); arrow.lineWidth = 7; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: 282, y: 210)); arrow.line(to: NSPoint(x: 356, y: 210))
    arrow.move(to: NSPoint(x: 334, y: 232)); arrow.line(to: NSPoint(x: 356, y: 210)); arrow.line(to: NSPoint(x: 334, y: 188))
    NSColor(srgbRed: 0.27, green: 0.45, blue: 0.95, alpha: 1).setStroke(); arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
try NSBitmapImageRep.representationOfImageReps(in: [draw(1), draw(2)], using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

// Draws the icon the mounted disk has in Finder and on the desktop: the app's icon on a drive.
// swift app/dmg/disk-icon.swift app/assets/AppIcon.icns OUT.iconset
import AppKit

let logo = NSImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))!
let out = URL(fileURLWithPath: CommandLine.arguments[2])
let blue = NSColor(srgbRed: 0.16, green: 0.62, blue: 1.00, alpha: 1), violet = NSColor(srgbRed: 0.52, green: 0.36, blue: 1.00, alpha: 1)

func round(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}
func shadow(_ color: NSColor, _ blur: Double, _ down: Double, _ scale: Double, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = color; s.shadowBlurRadius = blur * scale; s.shadowOffset = NSSize(width: 0, height: -down * scale); s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}
/// On a 1024-point square, whatever the size in pixels.
func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let k = Double(pixels) / 1024
    NSGraphicsContext.saveGraphicsState()
    let c = NSGraphicsContext(bitmapImageRep: rep)!; NSGraphicsContext.current = c
    c.imageInterpolation = .high; c.cgContext.scaleBy(x: k, y: k)

    // The drive: its front edge below, with a light, and its top.
    let body = round(112, 70, 800, 884, 130)
    shadow(NSColor(white: 0, alpha: 0.45), 34, 16, k) { NSColor(white: 0.55, alpha: 1).setFill(); body.fill() }
    NSGradient(starting: NSColor(white: 0.74, alpha: 1), ending: NSColor(white: 0.50, alpha: 1))!.draw(in: body, angle: -90)
    let top = round(112, 206, 800, 748, 130)
    NSGradient(starting: NSColor(white: 0.97, alpha: 1), ending: NSColor(white: 0.80, alpha: 1))!.draw(in: top, angle: -90)
    NSColor(white: 1, alpha: 0.8).setStroke(); let edge = round(116, 210, 792, 740, 126); edge.lineWidth = 6; edge.stroke()
    let bar = round(400, 122, 224, 26, 13)
    shadow(blue, 24, 0, k) { blue.setFill(); bar.fill() }
    NSGradient(starting: blue, ending: violet)!.draw(in: bar, angle: 0)

    // The logo fills only the middle of its picture (160 to 860 of 1024), with a faint edge
    // around it that is cut off here.
    let frame = round(237, 305, 550, 550, 122)
    shadow(NSColor(white: 0, alpha: 0.45), 26, 10, k) { NSColor.black.setFill(); frame.fill() }
    NSGraphicsContext.saveGraphicsState()
    frame.addClip()
    logo.draw(in: NSRect(x: 232, y: 300, width: 560, height: 560), from: NSRect(x: 156 * logo.size.width / 1024, y: 164 * logo.size.height / 1024, width: 706 * logo.size.width / 1024, height: 706 * logo.size.height / 1024), operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try draw(points).write(to: out.appendingPathComponent("icon_\(points)x\(points).png"))
    if points < 512 { try draw(points * 2).write(to: out.appendingPathComponent("icon_\(points)x\(points)@2x.png")) }
}

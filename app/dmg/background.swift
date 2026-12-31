// Draws the background of the .dmg window: swift app/dmg/background.swift OUT.tiff
// A neon bridge at night, like the app's icon, going from GameBridge to Applications.
// Finder shows a still picture only (it does not even play a GIF), so the light trails and
// the chevrons that brighten to the right are what suggests movement.
import AppKit

let size = NSSize(width: 640, height: 400)
// Where layout.py puts the icons, and the names Finder writes under them.
let left = 170.0, right = 470.0, iconY = 190.0, nameY = 264.0

let blue = NSColor(srgbRed: 0.16, green: 0.62, blue: 1.00, alpha: 1)
let violet = NSColor(srgbRed: 0.52, green: 0.36, blue: 1.00, alpha: 1)
func mix(_ t: Double, _ alpha: Double = 1) -> NSColor { blue.blended(withFraction: min(max(t, 0), 1), of: violet)!.withAlphaComponent(alpha) }

func glow(_ color: NSColor, _ radius: Double, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow(); s.shadowColor = color; s.shadowBlurRadius = radius; s.shadowOffset = .zero; s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}
/// A soft light, brightest in the middle.
func light(_ x: Double, _ y: Double, _ radius: Double, _ color: NSColor) {
    NSGradient(starting: color, ending: color.withAlphaComponent(0))!
        .draw(fromCenter: NSPoint(x: x, y: y), radius: 0, toCenter: NSPoint(x: x, y: y), radius: radius, options: [])
}
/// Always the same "random" numbers, so the picture does not change between builds.
struct Dice { var n: UInt64 = 7; mutating func roll() -> Double { n = n &* 6364136223846793005 &+ 1442695040888963407; return Double(n >> 33) / Double(1 << 31) } }

/// The bridge: height of its road and of its arch at x, both from the top of the window.
func road(_ x: Double) -> Double { let d = (x - 320) / 320; return 214 + 26 * d * d }
func arch(_ x: Double) -> Double { let d = (x - 320) / 92; return 146 + 70 * d * d }
func curve(_ from: Double, _ to: Double, _ y: (Double) -> Double) -> NSBezierPath {
    let p = NSBezierPath(); p.lineCapStyle = .round; p.lineJoinStyle = .round
    p.move(to: NSPoint(x: from, y: y(from)))
    for x in stride(from: from + 2, through: to, by: 2) { p.line(to: NSPoint(x: x, y: y(x))) }
    return p
}
/// Strokes a curve with a colour that changes along it.
func stroke(_ from: Double, _ to: Double, _ width: Double, _ start: NSColor, _ end: NSColor, _ y: (Double) -> Double) {
    let cg = NSGraphicsContext.current!.cgContext
    cg.saveGState()
    cg.beginTransparencyLayer(auxiliaryInfo: nil)   // so that a glow follows the whole line
    cg.addPath(curve(from, to, y).cgPath); cg.setLineWidth(width); cg.setLineCap(.butt); cg.setLineJoin(.round)
    cg.replacePathWithStrokedPath(); cg.clip()
    NSGradient(starting: start, ending: end)!.draw(from: NSPoint(x: from, y: 0), to: NSPoint(x: to, y: 0), options: [])
    cg.endTransparencyLayer()
    cg.restoreGState()
}

func scene() {
    let all = NSRect(origin: .zero, size: size)
    // The context is flipped: y grows downwards, as in layout.py.
    NSGradient(colorsAndLocations: (NSColor(srgbRed: 0.02, green: 0.03, blue: 0.09, alpha: 1), 0), (NSColor(srgbRed: 0.04, green: 0.08, blue: 0.22, alpha: 1), 0.62),
               (NSColor(srgbRed: 0.02, green: 0.03, blue: 0.10, alpha: 1), 1))!.draw(in: all, angle: 90)
    light(left, iconY, 190, blue.withAlphaComponent(0.34))
    light(right, iconY, 190, violet.withAlphaComponent(0.36))

    var dice = Dice()
    for _ in 0..<90 {
        let x = dice.roll() * 640, y = dice.roll() * 190, r = 0.4 + dice.roll() * 0.9
        NSColor(white: 1, alpha: 0.12 + dice.roll() * 0.45).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }

    // Floor: a grid that runs towards the horizon.
    let horizon = 286.0
    light(320, horizon, 330, blue.withAlphaComponent(0.13))
    for i in -16...16 {
        let p = NSBezierPath(); p.lineWidth = 0.8
        p.move(to: NSPoint(x: 320 + Double(i) * 22, y: horizon)); p.line(to: NSPoint(x: 320 + Double(i) * 92, y: 400))
        mix(0.5 + Double(i) / 20, 0.26).setStroke(); p.stroke()
    }
    for i in 0..<9 {
        let k = Double(i) / 8, p = NSBezierPath(); p.lineWidth = 0.8
        p.move(to: NSPoint(x: 0, y: horizon + 114 * k * k)); p.line(to: NSPoint(x: 640, y: horizon + 114 * k * k))
        mix(0.3, 0.14 + 0.2 * k).setStroke(); p.stroke()
    }

    // Bridge: light under the road, the arch and what it hangs from.
    let under = curve(0, 640, road); under.line(to: NSPoint(x: 640, y: 272)); under.line(to: NSPoint(x: 0, y: 272)); under.close()
    NSGradient(starting: blue.withAlphaComponent(0.20), ending: blue.withAlphaComponent(0))!.draw(in: under, angle: 90)
    glow(blue, 14) { stroke(0, 640, 5, mix(0), mix(1), road) }
    glow(violet, 10) { stroke(228, 412, 4, mix(0.35), mix(0.75), arch) }
    for x in stride(from: 244.0, through: 396, by: 19) {
        let p = NSBezierPath(); p.lineWidth = 1.6
        p.move(to: NSPoint(x: x, y: arch(x))); p.line(to: NSPoint(x: x, y: road(x)))
        mix((x - 120) / 400, 0.55).setStroke(); p.stroke()
    }
    let shine = curve(0, 640, { road($0) - 0.8 }); shine.lineWidth = 1; NSColor(white: 1, alpha: 0.55).setStroke(); shine.stroke()

    // Traffic: trails that end in a bright point, heading right.
    for (x, length, lane) in [(118.0, 90.0, 9.0), (300, 120, 14), (404, 70, 8), (566, 110, 13)] {
        let bright = NSColor(srgbRed: 0.62, green: 0.86, blue: 1, alpha: 0.8)
        stroke(x - length, x, 1.8, bright.withAlphaComponent(0), bright) { road($0) + lane }
        glow(.white, 7) { NSColor.white.setFill(); NSBezierPath(ovalIn: NSRect(x: x - 2, y: road(x) + lane - 2, width: 4, height: 4)).fill() }
    }

    // Chevrons under the arch, brighter as they go.
    for i in 0..<3 {
        let x = 296 + Double(i) * 22, y = 184.0, p = NSBezierPath()
        p.lineWidth = 5; p.lineCapStyle = .round; p.lineJoinStyle = .round
        p.move(to: NSPoint(x: x, y: y - 11)); p.line(to: NSPoint(x: x + 11, y: y)); p.line(to: NSPoint(x: x, y: y + 11))
        glow(blue, 9) { NSColor(white: 1, alpha: [0.35, 0.65, 1][i]).setStroke(); p.stroke() }
    }

    // Finder writes the names in black whatever the background is.
    for (x, width) in [(left, 104.0), (right, 112.0)] {
        let tag = NSBezierPath(roundedRect: NSRect(x: x - width / 2, y: nameY - 11, width: width, height: 22), xRadius: 11, yRadius: 11)
        glow(mix(x == left ? 0 : 1), 9) { NSColor(srgbRed: 0.90, green: 0.94, blue: 1, alpha: 1).setFill(); tag.fill() }
    }

    func text(_ s: String, _ y: Double, _ font: NSFont, _ color: NSColor) {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
        a.draw(at: NSPoint(x: (size.width - a.size().width) / 2, y: y))
    }
    glow(blue.withAlphaComponent(0.9), 16) { text("Drag GameBridge to Applications", 34, .systemFont(ofSize: 24, weight: .bold), .white) }
    text("Arrastra GameBridge a Aplicaciones", 67, .systemFont(ofSize: 14, weight: .medium), NSColor(srgbRed: 0.70, green: 0.80, blue: 0.97, alpha: 1))
}

func picture(_ scale: Double) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size   // before drawing: this is what makes it a 1x or 2x picture
    let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    cg.translateBy(x: 0, y: size.height); cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    scene()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
try NSBitmapImageRep.representationOfImageReps(in: [picture(1), picture(2)], using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

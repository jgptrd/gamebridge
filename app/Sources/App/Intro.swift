// GameBridge — the opening: a neon bridge lights up from both ends, the logo appears and
// the camera crosses into the library. The app loads underneath in the meantime; a click
// or any key skips it, and with Reduce Motion it is a still picture that fades.

import SwiftUI
import AppKit

struct IntroView: View {
    /// The real number of games, shown once the library has been read.
    let games: Int?
    /// The camera starts to cross: what is underneath can get ready to be seen.
    let leaving: () -> Void
    let done: () -> Void

    static let length = 2.7, exit = 0.5
    /// Once each time the app is opened, not each time its window is.
    @MainActor static var pending = true

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start: Date?
    @State private var exitStart: Date?
    @State private var keys: Any?

    var body: some View {
        TimelineView(.animation(paused: still && exitStart == nil)) { timeline in
            let now = timeline.date
            let time = still ? Self.length : start.map { now.timeIntervalSince($0) } ?? 0
            let out = exitStart.map { min(1, now.timeIntervalSince($0) / Self.exit) } ?? 0
            IntroScene(time: time, games: games)
                .scaleEffect(still ? 1 : 1 + 1.1 * out * out, anchor: UnitPoint(x: 0.5, y: 0.56))
                .opacity(1 - out * out)
        }
        .contentShape(Rectangle())
        .ignoresSafeArea()
        .accessibilityElement().accessibilityLabel("GameBridge")
        .onAppear {
            keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
                if event.modifierFlags.contains(.command) { return event }
                // The window's own buttons keep working.
                if event.type == .leftMouseDown, let w = event.window, event.locationInWindow.y > w.frame.height - 40 { return event }
                MainActor.assumeIsolated { leave() }
                return nil
            }
        }
        .onDisappear { stopListening() }
        .task {
            start = Date()
            try? await Task.sleep(for: .seconds(still ? 0.9 : Self.length))
            leave()
        }
    }

    private func leave() {
        guard exitStart == nil else { return }
        exitStart = Date()
        stopListening()
        leaving()
        Task { try? await Task.sleep(for: .seconds(Self.exit)); done() }
    }

    private func stopListening() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }
}

/// One moment of the opening. It depends only on the time, so any frame can be drawn alone.
struct IntroScene: View {
    let time: Double
    let games: Int?

    private static let blue = SIMD3(0.16, 0.62, 1.00), violet = SIMD3(0.58, 0.34, 1.00)
    private static let logo: NSImage = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init) ?? NSApp.applicationIconImage
    private static let stars: [(x: Double, y: Double, size: Double, phase: Double)] = {
        var n: UInt64 = 7
        func roll() -> Double { n = n &* 6364136223846793005 &+ 1442695040888963407; return Double(n >> 33) / Double(1 << 31) }
        return (0..<130).map { _ in (roll(), roll(), 0.5 + roll() * 1.1, roll() * 6.28) }
    }()

    private func mix(_ k: Double, _ alpha: Double = 1) -> Color {
        let c = Self.blue + (Self.violet - Self.blue) * min(max(k, 0), 1)
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z, opacity: alpha)
    }
    /// 0 before `from`, 1 after `to`, easing out in between.
    private func ease(_ from: Double, _ to: Double) -> Double {
        let k = min(max((time - from) / (to - from), 0), 1)
        return 1 - pow(1 - k, 3)
    }

    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height, u = min(w / 880, h / 820), cx = w / 2
            let horizon = h * 0.68
            func road(_ x: Double) -> Double { let d = (x - cx) / cx; return h * 0.60 + h * 0.045 * d * d }
            let half = 200 * u, rise = 108 * u
            func arch(_ x: Double) -> Double { let d = (x - cx) / half; return road(cx) - rise + (rise + road(cx + half) - road(cx)) * d * d }
            func curve(_ from: Double, _ to: Double, _ y: (Double) -> Double) -> Path {
                Path { p in
                    guard to > from else { return }
                    p.move(to: CGPoint(x: from, y: y(from)))
                    for x in stride(from: from + 3, to: to, by: 3) { p.addLine(to: CGPoint(x: x, y: y(x))) }
                    p.addLine(to: CGPoint(x: to, y: y(to)))
                }
            }
            let across = Gradient(colors: [mix(0), mix(1)])
            let shade = GraphicsContext.Shading.linearGradient(across, startPoint: CGPoint(x: w * 0.1, y: 0), endPoint: CGPoint(x: w * 0.9, y: 0))
            func neon(_ p: Path, _ width: Double, _ strength: Double) {
                guard strength > 0 else { return }
                for (blur, alpha, extra) in [(16.0, 0.75, 6.0), (5.0, 0.9, 2.0)] {
                    c.drawLayer { l in
                        l.opacity = alpha * strength; l.blendMode = .plusLighter
                        l.addFilter(.blur(radius: blur * u))
                        l.stroke(p, with: shade, style: StrokeStyle(lineWidth: (width + extra) * u, lineCap: .round))
                    }
                }
                c.drawLayer { l in
                    l.opacity = strength
                    l.stroke(p, with: shade, style: StrokeStyle(lineWidth: width * u, lineCap: .round))
                    l.stroke(p, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: width * 0.3 * u, lineCap: .round))
                }
            }
            /// A soft light that fades to nothing without an edge; `flat` below 1 makes it wide and low.
            func light(_ x: Double, _ y: Double, _ radius: Double, _ color: Color, flat: Double = 1) {
                let stops = (0...10).map { i in let k = Double(i) / 10; return Gradient.Stop(color: color.opacity(pow(1 - k, 2.6)), location: k) }
                c.drawLayer { l in
                    l.blendMode = .plusLighter
                    l.translateBy(x: x, y: y); l.scaleBy(x: 1, y: flat)
                    l.fill(Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius)),
                           with: .radialGradient(Gradient(stops: stops), center: .zero, startRadius: 0, endRadius: radius))
                }
            }

            // Night
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: [.init(color: Color(.sRGB, red: 0.015, green: 0.02, blue: 0.07), location: 0),
                                 .init(color: Color(.sRGB, red: 0.035, green: 0.06, blue: 0.18), location: 0.66),
                                 .init(color: Color(.sRGB, red: 0.015, green: 0.02, blue: 0.08), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            let dawn = ease(0, 0.9)
            light(w * 0.18, road(0), 620 * u, mix(0, 0.42 * dawn)); light(w * 0.82, road(0), 620 * u, mix(1, 0.42 * dawn))
            for s in Self.stars {
                let twinkle = 0.35 + 0.35 * sin(time * 3 + s.phase)
                c.fill(Path(ellipseIn: CGRect(x: s.x * w, y: s.y * horizon * 0.95, width: s.size * 1.5, height: s.size * 1.5)),
                       with: .color(.white.opacity(twinkle * dawn)))
            }

            // Floor: the grid runs towards the camera the whole time.
            c.drawLayer { l in
                l.opacity = 0.55 * ease(0.05, 0.7)
                l.clip(to: Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)))
                for i in -22...22 {
                    var p = Path(); let k = Double(i)
                    p.move(to: CGPoint(x: cx + k * 26 * u, y: horizon)); p.addLine(to: CGPoint(x: cx + k * 150 * u, y: h))
                    l.stroke(p, with: .color(mix(0.5 + k / 26, 0.55)), lineWidth: 1)
                }
                let run = (time * 1.6).truncatingRemainder(dividingBy: 1)
                for i in 0..<12 {
                    let k = (Double(i) + run) / 12, y = horizon + (h - horizon) * k * k * k
                    var p = Path(); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                    l.stroke(p, with: .color(mix(0.35, 0.25 + 0.6 * k)), lineWidth: 1 + k)
                }
            }

            // The road grows from both sides and meets in the middle, with a flash.
            let meet = ease(0.15, 0.95)
            if meet >= 1 { neon(curve(0, w, road), 5, 1) } else if meet > 0 {
                neon(curve(0, cx * meet, road), 5, 1); neon(curve(w - cx * meet, w, road), 5, 1)
                for x in [cx * meet, w - cx * meet] { light(x, road(x), 90 * u, mix(x / w, 0.9)); light(x, road(x), 26 * u, .white) }
            }
            let rising = ease(0.8, 1.35)
            if rising > 0 {
                let from = cx - half, to = cx + half
                for i in 1..<12 {
                    let x = from + (to - from) * Double(i) / 12, reach = min(max(rising * 1.6 - abs(Double(i) - 6) / 10, 0), 1)
                    var p = Path(); p.move(to: CGPoint(x: x, y: road(x))); p.addLine(to: CGPoint(x: x, y: road(x) + (arch(x) - road(x)) * reach))
                    c.stroke(p, with: .color(mix((x / w - 0.1) / 0.8, 0.6 * reach)), lineWidth: 1.8 * u)
                }
                neon(curve(from, from + half * rising, arch), 4, rising); neon(curve(to - half * rising, to, arch), 4, rising)
            }
            let flash = time < 0.78 ? 0 : max(0, 1 - (time - 0.78) / 0.55)
            if flash > 0 {
                light(cx, road(cx), 520 * u * (1.25 - 0.4 * flash), mix(0.5, 0.8 * flash), flat: 0.42)
                light(cx, road(cx), 460 * u, .white.opacity(flash * flash), flat: 0.035)
                light(cx, road(cx), 90 * u, .white.opacity(flash))
            }

            // Traffic
            for (delay, speed, lane, tail) in [(0.95, 0.95, 9.0, 150.0), (1.15, 1.25, 15, 210), (1.4, 1.05, 8, 130), (1.6, 1.45, 14, 240), (1.85, 1.15, 10, 170), (2.1, 1.35, 15, 220)] {
                let x = (time - delay) * speed * w
                guard x > 0, x - tail * u < w else { continue }
                let p = curve(max(0, x - tail * u), min(x, w)) { road($0) + lane * u }
                c.stroke(p, with: .linearGradient(Gradient(colors: [.white.opacity(0), Color(.sRGB, red: 0.7, green: 0.9, blue: 1)]),
                                                  startPoint: CGPoint(x: x - tail * u, y: 0), endPoint: CGPoint(x: x, y: 0)), lineWidth: 2.2 * u)
                light(x, road(x) + lane * u, 20 * u, .white)
            }

            // Logo: the glow first, then the icon with a short glitch.
            let shown = ease(0.95, 1.45)
            if shown > 0 {
                let side = 150 * u * (1.25 - 0.25 * shown), y = h * 0.27
                let box = CGRect(x: cx - side / 2, y: y - side / 2, width: side, height: side)
                let pulse = 0.5 + 0.12 * sin(time * 5)
                light(cx - side * 0.25, y, side * 2, mix(0, pulse * shown)); light(cx + side * 0.25, y, side * 2, mix(1, pulse * shown))
                let glitch = max(0, 1 - (time - 0.95) / 0.45)
                // The picture has empty margins: its icon is from 160 to 860 of 1024.
                let full = side * 1024 / 700, picture = c.resolve(Image(nsImage: Self.logo))
                func icon(_ dx: Double, _ alpha: Double, _ clip: CGRect) {
                    c.drawLayer { l in
                        l.opacity = alpha
                        l.clip(to: Path(clip))
                        l.clip(to: Path(roundedRect: box.offsetBy(dx: dx, dy: 0).insetBy(dx: side * 0.008, dy: side * 0.008), cornerRadius: side * 0.22, style: .continuous))
                        l.draw(picture, in: CGRect(x: box.minX - full * 160 / 1024 + dx, y: box.minY - full * 164 / 1024, width: full, height: full))
                    }
                }
                if glitch > 0 {
                    for i in 0..<7 {   // slices pushed sideways, a new set twelve times a second
                        let n = sin(Double(i) * 12.9 + (time * 12).rounded(.down) * 78.2) * 43758.5
                        let push = ((n - n.rounded(.down)) - 0.5) * 70 * u * glitch
                        icon(push, shown, CGRect(x: 0, y: box.minY + side * Double(i) / 7, width: w, height: side / 7 + 0.5))
                    }
                } else { icon(0, 1, CGRect(origin: .zero, size: size)) }
            }

            // Name, letter by letter, with the colours apart until each one settles.
            let letters = Array("GAMEBRIDGE").map { String($0) }
            let font = Font.system(size: 46 * u, weight: .black).width(.expanded), space = 5 * u
            let widths = letters.map { c.resolve(Text($0).font(font)).measure(in: size).width }
            var x = cx - (widths.reduce(0, +) + space * Double(letters.count - 1)) / 2
            for (i, letter) in letters.enumerated() {
                let k = ease(1.2 + Double(i) * 0.045, 1.6 + Double(i) * 0.045), at = CGPoint(x: x + widths[i] / 2, y: h * 0.415 + 16 * u * (1 - k))
                x += widths[i] + space
                guard k > 0 else { continue }
                let apart = 14 * u * (1 - k) + 1.4 * u
                c.drawLayer { l in
                    l.blendMode = .plusLighter; l.opacity = k * 0.9
                    l.draw(Text(letter).font(font).foregroundStyle(mix(0)), at: CGPoint(x: at.x - apart, y: at.y))
                    l.draw(Text(letter).font(font).foregroundStyle(mix(1)), at: CGPoint(x: at.x + apart, y: at.y))
                }
                c.drawLayer { l in
                    l.opacity = k
                    l.addFilter(.shadow(color: mix(Double(i) / 9, 0.9), radius: 10 * u))
                    l.draw(Text(letter).font(font).foregroundStyle(.white), at: at)
                }
            }

            // Loading bar
            let bar = ease(0.1, 0.5), full = 300 * u, y = h * 0.865
            let progress = min(1, max(0, time / (IntroView.length - 0.25)))
            let slots = 30, gap = 3 * u, slot = (full - gap * Double(slots - 1)) / Double(slots)
            for i in 0..<slots {
                let on = Double(i) < progress * Double(slots)
                let r = CGRect(x: cx - full / 2 + Double(i) * (slot + gap), y: y, width: slot, height: 7 * u)
                let p = Path { p in   // slanted
                    p.move(to: CGPoint(x: r.minX + 3 * u, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX + 3 * u, y: r.minY))
                    p.addLine(to: CGPoint(x: r.maxX - 1 * u, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX - 1 * u, y: r.maxY)); p.closeSubpath()
                }
                c.drawLayer { l in
                    l.opacity = bar
                    if on { l.addFilter(.shadow(color: mix(Double(i) / Double(slots)), radius: 6 * u)) }
                    l.fill(p, with: .color(on ? mix(Double(i) / Double(slots)) : .white.opacity(0.13)))
                }
            }
            let ready = progress >= 1 || time > IntroView.length * 0.72
            let words = !ready || games == nil ? t("CARGANDO BIBLIOTECA", "LOADING LIBRARY")
                : games == 0 ? t("LISTO PARA TU PRIMER JUEGO", "READY FOR YOUR FIRST GAME")
                : games == 1 ? t("1 JUEGO LISTO", "1 GAME READY") : t("\(games!) JUEGOS LISTOS", "\(games!) GAMES READY")
            c.draw(Text(words).font(.system(size: max(9, 11.5 * u), weight: .semibold, design: .monospaced)).kerning(3 * u)
                .foregroundStyle(Color(.sRGB, red: 0.72, green: 0.84, blue: 1, opacity: 0.9 * bar)), at: CGPoint(x: cx, y: y + 27 * u))

            // Screen: thin lines, darker corners.
            var lines = Path(); for y in stride(from: 0, to: h, by: 3) { lines.addRect(CGRect(x: 0, y: y, width: w, height: 1)) }
            c.fill(lines, with: .color(.black.opacity(0.10)))
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [.clear, .black.opacity(0.45)]), center: CGPoint(x: cx, y: h / 2), startRadius: min(w, h) * 0.45, endRadius: max(w, h) * 0.78))
        }
    }
}

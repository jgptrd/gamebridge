// GameBridge — on-screen counter: FPS, load, temperatures and fan over the game.
// macOS's own counter (the Metal HUD) cannot be moved freely, cannot choose what it
// shows and has no sensors. When a game is opened from GameBridge this panel takes
// its place and that one stays off.
// Nothing here needs administrator rights or changes any setting of the Mac.

import SwiftUI
import AppKit
import IOKit

// MARK: - What can be shown

enum Metric: String, CaseIterable, Identifiable {
    case fps, frameTime, cpuUse, gpuUse, memory, cpuTemp, gpuTemp, fan, power
    var id: String { rawValue }

    static let performance: [Metric] = [.fps, .frameTime]
    static let standard: Set<Metric> = [.fps, .cpuTemp, .gpuTemp, .fan]

    var name: String {
        switch self {
        case .fps: return "FPS"
        case .frameTime: return t("Tiempo por fotograma", "Frame time")
        case .cpuUse: return t("Uso de CPU", "CPU usage")
        case .gpuUse: return t("Uso de GPU", "GPU usage")
        case .memory: return t("Memoria del juego", "Game memory")
        case .cpuTemp: return t("Temperatura de CPU", "CPU temperature")
        case .gpuTemp: return t("Temperatura de GPU", "GPU temperature")
        case .fan: return t("Ventilador", "Fan")
        case .power: return t("Consumo del Mac", "Mac power draw")
        }
    }

    /// Short label for the panel.
    var tag: String {
        switch self {
        case .fps: return "FPS"
        case .frameTime: return t("Fotograma", "Frame")
        case .cpuUse, .cpuTemp: return "CPU"
        case .gpuUse, .gpuTemp: return "GPU"
        case .memory: return "RAM"
        case .fan: return t("Ventilador", "Fan")
        case .power: return t("Consumo", "Power")
        }
    }

    func text(_ v: Double?) -> String {
        guard let v else { return "—" }
        switch self {
        case .fps: return String(format: "%.0f", v)
        case .frameTime: return String(format: "%.1f ms", v)
        case .cpuUse, .gpuUse: return String(format: "%.0f %%", v)
        case .memory: return String(format: "%.1f GB", v)
        case .cpuTemp, .gpuTemp: return String(format: "%.0f °C", v)
        case .fan: return String(format: "%.0f RPM", v)
        case .power: return String(format: "%.0f W", v)
        }
    }
}

enum Spot: String, CaseIterable, Identifiable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
    var id: String { rawValue }
    var name: String {
        switch self {
        case .topLeft: return t("Arriba a la izquierda", "Top left")
        case .top: return t("Arriba al centro", "Top center")
        case .topRight: return t("Arriba a la derecha", "Top right")
        case .left: return t("Centro izquierda", "Middle left")
        case .right: return t("Centro derecha", "Middle right")
        case .bottomLeft: return t("Abajo a la izquierda", "Bottom left")
        case .bottom: return t("Abajo al centro", "Bottom center")
        case .bottomRight: return t("Abajo a la derecha", "Bottom right")
        }
    }

    /// Where a panel of this size goes inside the game's area.
    func origin(_ size: NSSize, in area: NSRect) -> NSPoint {
        let x: Double
        switch self {
        case .topLeft, .left, .bottomLeft: x = area.minX
        case .top, .bottom: x = area.midX - size.width / 2
        case .topRight, .right, .bottomRight: x = area.maxX - size.width
        }
        let y: Double
        switch self {
        case .topLeft, .top, .topRight: y = area.maxY - size.height
        case .left, .right: y = area.midY - size.height / 2
        case .bottomLeft, .bottom, .bottomRight: y = area.minY
        }
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}

// MARK: - Sensors

/// Read-only access to the Mac's own sensors (temperatures, fan, power).
final class SMC {
    private struct Version { var a: UInt8 = 0, b: UInt8 = 0, c: UInt8 = 0, d: UInt8 = 0; var e: UInt16 = 0 }
    private struct Limits { var a: UInt16 = 0, b: UInt16 = 0; var c: UInt32 = 0, d: UInt32 = 0, e: UInt32 = 0 }
    private struct KeyInfo { var size: UInt32 = 0, type: UInt32 = 0; var attributes: UInt8 = 0, p0: UInt8 = 0, p1: UInt8 = 0, p2: UInt8 = 0 }
    private struct Param {
        var key: UInt32 = 0
        var version = Version()
        var limits = Limits()
        var info = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private var connection: io_connect_t = 0
    private var cpuKeys: [UInt32] = []
    private var gpuKeys: [UInt32] = []
    private var fanKeys: [UInt32] = []

    init() {
        guard MemoryLayout<Param>.stride == 80 else { return }   // the layout the driver expects
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { connection = 0; return }
        // Sensor names change with every chip: Tp/Te are CPU cores and Tg is the GPU.
        for i in 0..<keyCount {
            var p = Param(); p.command = 8; p.index = UInt32(i)
            guard let key = call(p)?.key else { continue }
            switch Self.name(key).prefix(2) {
            case "Tp", "Te": cpuKeys.append(key)
            case "Tg": gpuKeys.append(key)
            default: break
            }
        }
        for n in 0..<9 {
            let key = Self.code("F\(n)Ac")
            if number(key) != nil { fanKeys.append(key) }
        }
    }

    deinit { if connection != 0 { IOServiceClose(connection) } }

    var hasFan: Bool { !fanKeys.isEmpty }
    var cpuTemp: Double? { average(cpuKeys) }
    var gpuTemp: Double? { average(gpuKeys) }
    /// With two fans, the fastest one.
    var fan: Double? { fanKeys.compactMap(number).max() }
    var power: Double? { number(Self.code("PSTR")) }
    /// Slowest and fastest speed the hardware allows.
    var fanRange: ClosedRange<Double>? {
        guard hasFan, let low = number(Self.code("F0Mn")), let high = number(Self.code("F0Mx")), high > low else { return nil }
        return low...high
    }

    /// Cores that are switched off report nonsense, so only plausible values count.
    private func average(_ keys: [UInt32]) -> Double? {
        let v = keys.compactMap(number).filter { $0 > 10 && $0 < 125 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    private var keyCount: Int {
        guard let b = read(Self.code("#KEY"))?.bytes else { return 0 }
        return b.reduce(0) { $0 << 8 | Int($1) }
    }

    private func number(_ key: UInt32) -> Double? {
        guard let v = read(key), v.type == Self.code("flt "), v.bytes.count == 4 else { return nil }
        let f = v.bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
        return f.isFinite ? Double(f) : nil
    }

    private func read(_ key: UInt32) -> (type: UInt32, bytes: [UInt8])? {
        var p = Param(); p.key = key; p.command = 9
        guard let info = call(p)?.info else { return nil }
        p.info.size = info.size; p.command = 5
        guard let out = call(p) else { return nil }
        return (info.type, withUnsafeBytes(of: out.bytes) { Array($0.prefix(Int(min(32, info.size)))) })
    }

    private func call(_ input: Param) -> Param? {
        guard connection != 0 else { return nil }
        var i = input, o = Param(), size = MemoryLayout<Param>.stride
        let r = IOConnectCallStructMethod(connection, 2, &i, size, &o, &size)
        return r == KERN_SUCCESS && o.result == 0 ? o : nil
    }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func name(_ v: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) }, as: UTF8.self)
    }
}

/// Everything the panel can show. Used from one queue only.
final class SystemSampler: @unchecked Sendable {
    let smc = SMC()
    let screen = ScreenFrames()
    private var lastTicks: (busy: Double, total: Double)?

    func sample(pid: pid_t?) -> [Metric: Double] {
        var r: [Metric: Double] = [:]
        if pid == nil { screen.reset() } else if let fps = screen.rate() {
            r[.fps] = fps; r[.frameTime] = 1000 / fps
        }
        r[.cpuUse] = cpuUse()
        r[.gpuUse] = gpuUse()
        r[.memory] = pid.flatMap(memory)
        r[.cpuTemp] = smc.cpuTemp
        r[.gpuTemp] = smc.gpuTemp
        r[.fan] = smc.fan
        r[.power] = smc.power
        return r
    }

    /// GB in use by apps and the system, as Activity Monitor counts them.
    func memoryUsed() -> Double? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let pages = Double(info.internal_page_count) - Double(info.purgeable_count)
            + Double(info.wire_count) + Double(info.compressor_page_count)
        return pages * Double(getpagesize()) / 1_073_741_824
    }

    private func cpuUse() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let k = info.cpu_ticks
        let busy = Double(k.0) + Double(k.1) + Double(k.3)   // user + system + nice
        let total = busy + Double(k.2)
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total, busy >= last.busy else { return nil }
        return (busy - last.busy) / (total - last.total) * 100
    }

    private func gpuUse() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, nil, 0)?
            .takeRetainedValue() as? [String: Any]
        return (stats?["Device Utilization %"] as? NSNumber)?.doubleValue
    }

    private func memory(_ pid: pid_t) -> Double? {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? Double(info.ri_phys_footprint) / 1_073_741_824 : nil
    }
}

// MARK: - Frames

/// Frames that reach the screen, counted by macOS's window server. With a game in
/// front that is the game's frame rate, up to the screen's refresh rate; it needs
/// nothing from the game. The functions are not public, so they are looked up when
/// the app runs, and FPS are not offered if a macOS version lacks them.
final class ScreenFrames {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Count = @convention(c) (Int32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<Double>) -> Int32
    private let connection: Connection?
    private let count: Count?
    private var last: (frames: UInt64, time: Double)?

    init() {
        let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        let find = { (name: String) in lib.flatMap { dlsym($0, name) } }
        connection = find("SLSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
        count = find("SLSGetPerformanceTotalUpdateCount").map { unsafeBitCast($0, to: Count.self) }
        works = read() != nil
    }

    private(set) var works = false

    private func read() -> (frames: UInt64, time: Double)? {
        guard let connection, let count else { return nil }
        var frames: UInt64 = 0, time = 0.0
        return count(connection(), &frames, &time) == 0 && time > 0 ? (frames, time) : nil
    }

    /// Average since the previous call.
    func rate() -> Double? {
        let now = read()
        defer { last = now }
        guard let now, let last, now.time - last.time > 0.3, now.frames > last.frames else { return nil }
        return Double(now.frames - last.frames) / (now.time - last.time)
    }

    func reset() { last = nil }
}

// MARK: - Monitor

struct HeatPoint: Identifiable {
    let at: Date
    let cpu, gpu: Double
    /// Changes after a pause, so the chart does not join both sides of it.
    let run: Int
    var id: Date { at }
}

@MainActor final class Monitor: ObservableObject {
    static let shared = Monitor()

    @Published var shown: Set<Metric> { didSet { save() } }
    @Published var spot: Spot { didSet { save() } }
    @Published var scale: Double { didSet { save() } }
    @Published private(set) var values: [Metric: Double] = [:]
    @Published private(set) var memoryUsed: Double?
    /// The last hour, one point every five seconds.
    private(set) var history: [HeatPoint] = []
    /// Game opened from here with the counter on, until it closes.
    @Published private(set) var game: String?

    let hasFan: Bool
    let hasFrames: Bool
    let fanRange: ClosedRange<Double>?

    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "gamebridge.sensors", qos: .utility)
    private var timer: Timer?
    private var viewers = 0
    /// Any game of the library, opened from here or not.
    var gameRunning = false
    private var sampling = false
    private var ticks = 0
    private var started = Date.distantPast
    private var seenRunning = false
    private var activity: NSObjectProtocol?
    private var panel: NSPanel?

    private init() {
        let d = UserDefaults.standard
        shown = d.stringArray(forKey: "panelMetrics").map { Set($0.compactMap(Metric.init)) } ?? Metric.standard
        spot = d.string(forKey: "panelSpot").flatMap(Spot.init) ?? .topRight
        scale = d.object(forKey: "panelScale") as? Double ?? 1
        hasFan = sampler.smc.hasFan
        fanRange = sampler.smc.fanRange
        hasFrames = sampler.screen.works
        // A game that was left open with its counter keeps it.
        if let g = d.string(forKey: "panelGame") { begin(g) }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(shown.map(\.rawValue).sorted(), forKey: "panelMetrics")
        d.set(spot.rawValue, forKey: "panelSpot")
        d.set(scale, forKey: "panelScale")
        refreshPanel()
    }

    func available(_ m: Metric) -> Bool {
        if m == .fan { return hasFan }
        return hasFrames || !Metric.performance.contains(m)
    }
    var visible: [Metric] { Metric.allCases.filter { shown.contains($0) && available($0) } }

    /// For the game's process; the hook tools/hud.sh adds turns macOS's own counter off.
    var environment: [String: String] { visible.isEmpty ? [:] : ["GB_HUD": "0"] }

    // MARK: Session

    func begin(_ id: String) {
        end()
        game = id
        started = Date()
        UserDefaults.standard.set(id, forKey: "panelGame")
        // Without this macOS slows the app down while the game is in front.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "On-screen counter")
        updateTimer()
    }

    func end() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil; seenRunning = false; game = nil
        UserDefaults.standard.removeObject(forKey: "panelGame")
        panel?.orderOut(nil)
        updateTimer()
    }

    /// The app's window shows live values too.
    func watch(_ on: Bool) { viewers += on ? 1 : -1; updateTimer() }

    private func updateTimer() {
        let needed = game != nil || viewers > 0
        if needed, timer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { _ in Task { @MainActor in Monitor.shared.tick() } }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            tick()
        } else if !needed { timer?.invalidate(); timer = nil }
    }

    private func tick() {
        ticks += 1
        if game != nil, ticks % 3 == 0 { Task { await checkRunning() } }
        // Behind a game without the counter, only the temperature history is needed.
        let quiet = game == nil && !NSApp.occlusionState.contains(.visible)
        guard !sampling, !quiet || (gameRunning && ticks % 5 == 0) else { return }
        sampling = true
        let pid = Self.gameInFront()
        queue.async { [sampler] in
            let system = sampler.sample(pid: pid), memory = sampler.memoryUsed()
            DispatchQueue.main.async { MainActor.assumeIsolated { Monitor.shared.update(system, memory) } }
        }
    }

    private func update(_ system: [Metric: Double], _ memory: Double?) {
        sampling = false
        remember(system)
        memoryUsed = memory
        values = system
        refreshPanel()
    }

    private func remember(_ v: [Metric: Double]) {
        guard let cpu = v[.cpuTemp], let gpu = v[.gpuTemp] else { return }
        let now = Date(), last = history.last
        let pause = last.map { now.timeIntervalSince($0.at) } ?? .infinity
        guard pause > 4.5 else { return }
        history.append(HeatPoint(at: now, cpu: cpu, gpu: gpu, run: (last?.run ?? 0) + (pause > 15 ? 1 : 0)))
        history.removeAll { now.timeIntervalSince($0.at) > 3600 }
    }

    private func checkRunning() async {
        guard let id = game else { return }
        let path = Paths.appsDir.appendingPathComponent(id + ".app/Contents/SharedSupport/wine/").path
        let out = await capture(command("/bin/ps", ["-axo", "command="])).output
        guard game == id else { return }
        if out.contains(path) { seenRunning = true; return }
        // Before it is first seen, allow for a slow start or the password dialog.
        guard seenRunning || Date().timeIntervalSince(started) > 120 else { return }
        end()
        if !NSApp.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) { NSApp.terminate(nil) }
    }

    // MARK: Panel

    /// Wine shows every Windows program to macOS as "Something.exe".
    private static func gameInFront() -> pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.localizedName?.lowercased().hasSuffix(".exe") == true else { return nil }
        return app.processIdentifier
    }

    /// The game's biggest window, in AppKit coordinates.
    private static func windowFrame(of pid: pid_t) -> NSRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let frames = list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        guard let r = frames.max(by: { $0.width * $0.height < $1.width * $1.height }), r.width > 200,
              let main = NSScreen.screens.first else { return nil }
        return NSRect(x: r.minX, y: main.frame.height - r.maxY, width: r.width, height: r.height)
    }

    private func refreshPanel() {
        guard game != nil, !visible.isEmpty, let pid = Self.gameInFront(), let area = Self.windowFrame(of: pid) else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let size = panel.contentView?.fittingSize else { return }
        // A windowed game has a title bar; stay below it.
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: area.midX, y: area.midY)) }
        var inner = area.insetBy(dx: 12, dy: 8)
        if let screen, area.height < screen.frame.height { inner.size.height -= 28 }
        panel.setFrame(NSRect(origin: spot.origin(size, in: inner), size: size), display: true)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver   // full-screen Wine games sit above normal floating windows
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.contentView = NSHostingView(rootView: LivePanel(monitor: self))
        return p
    }
}

// MARK: - Views

struct LivePanel: View {
    @ObservedObject var monitor: Monitor
    var body: some View { CounterPanel(metrics: monitor.visible, values: monitor.values, scale: monitor.scale) }
}

/// The counter itself: the same view goes over the game and in the preview.
struct CounterPanel: View {
    let metrics: [Metric]
    let values: [Metric: Double]
    let scale: Double

    var body: some View {
        let s = scale
        Grid(alignment: .leading, horizontalSpacing: 14 * s, verticalSpacing: 3 * s) {
            ForEach(metrics) { m in
                GridRow {
                    Text(m.tag).foregroundStyle(.white.opacity(0.65))
                    Text(m.text(values[m])).monospacedDigit().foregroundStyle(color(m))
                        .fontWeight(.semibold)
                        .frame(minWidth: 66 * s, alignment: .trailing)
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.system(size: 13 * s, weight: .medium))
        .padding(.horizontal, 12 * s).padding(.vertical, 9 * s)
        .background(Color(white: 0.05).opacity(0.72), in: RoundedRectangle(cornerRadius: 10 * s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10 * s, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    private func color(_ m: Metric) -> Color {
        guard m == .cpuTemp || m == .gpuTemp else { return .white }
        let level = Level.temperature(values[m])
        return level == .good ? .white : level.color
    }
}

/// A stand-in for the game's screen with the real counter on it. Clicking a corner or
/// an edge moves the counter there.
struct CounterPreview: View {
    @ObservedObject var monitor: Monitor
    /// The game's icon out of focus, so the backdrop has the game's own colors.
    let art: CGImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func blurred(_ icon: NSImage?) -> CGImage? {
        var box = CGRect(x: 0, y: 0, width: 256, height: 256)
        guard let icon = icon?.cgImage(forProposedRect: &box, context: nil, hints: nil) else { return nil }
        let image = CIImage(cgImage: icon)
        let blur = image.clampedToExtent().applyingGaussianBlur(sigma: image.extent.width / 9)
        return CIContext().createCGImage(blur, from: image.extent)
    }

    /// What only exists while a game is running gets an example value.
    static let examples: [Metric: Double] = [.fps: 90, .frameTime: 11.1, .memory: 3.2]

    var body: some View {
        GeometryReader { g in
            let values = monitor.values.merging(Self.examples) { live, _ in live }
            ZStack {
                backdrop(g.size)
                ForEach(Spot.allCases) { spot in
                    Button { monitor.spot = spot } label: {
                        Circle().fill(.white.opacity(0.55)).frame(width: 7, height: 7)
                            .frame(width: 44, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(spot.name).accessibilityHidden(true)
                    .opacity(spot == monitor.spot ? 0 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: spot.alignment)
                }
                if monitor.visible.isEmpty {
                    Text(t("Elige al menos un dato para ver el contador", "Choose at least one item to see the counter"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                } else {
                    CounterPanel(metrics: monitor.visible, values: values, scale: monitor.scale * 0.8)
                        .allowsHitTesting(false)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: monitor.spot.alignment)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 1), value: monitor.spot)
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 1), value: monitor.scale)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("Vista previa del contador: ", "Counter preview: ") + monitor.spot.name)
    }

    private func backdrop(_ size: CGSize) -> some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.36), Color(red: 0.26, green: 0.16, blue: 0.33)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let art {
                Image(decorative: art, scale: 1).resizable().interpolation(.high)
                    .frame(width: size.width, height: size.height)
            }
            Color.black.opacity(0.32)
        }
        .frame(width: size.width, height: size.height).clipped()
    }
}

extension Spot {
    var alignment: Alignment {
        switch self {
        case .topLeft: return .topLeading
        case .top: return .top
        case .topRight: return .topTrailing
        case .left: return .leading
        case .right: return .trailing
        case .bottomLeft: return .bottomLeading
        case .bottom: return .bottom
        case .bottomRight: return .bottomTrailing
        }
    }
}

/// One item that can be shown, with its value right now.
struct MetricTileStyle: ToggleStyle {
    let value: String
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn, shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    configuration.label.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(on ? .primary : .secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14)).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(on ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(Theme.card), in: shape)
            .overlay(shape.strokeBorder(on ? AnyShapeStyle(.tint.opacity(0.55)) : AnyShapeStyle(Theme.border), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

/// Chooses what the counter shows, where and how big, with a live preview.
struct CounterSheet: View {
    @ObservedObject var monitor: Monitor
    let close: () -> Void
    @State private var art: CGImage?

    init(monitor: Monitor, icon: NSImage?, close: @escaping () -> Void) {
        self.monitor = monitor
        self.close = close
        _art = State(initialValue: CounterPreview.blurred(icon))
    }

    private var screenShape: Double {
        let s = NSScreen.main?.frame.size ?? CGSize(width: 16, height: 10)
        return min(2.4, max(1.9, s.width / s.height))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(t("Contador sobre el juego", "On-screen counter")).font(.system(size: 17, weight: .semibold))
            VStack(alignment: .leading, spacing: 7) {
                CounterPreview(monitor: monitor, art: art).aspectRatio(screenShape, contentMode: .fit)
                Text(t("Haz clic en un punto para moverlo. Está ampliado: en la pantalla completa ocupa menos.",
                       "Click a dot to move it. Enlarged: on the full screen it takes up less space."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(t("Datos", "Data"))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Metric.allCases.filter(monitor.available)) { m in
                        Toggle(m.name, isOn: Binding(get: { monitor.shown.contains(m) },
                                                     set: { if $0 { monitor.shown.insert(m) } else { monitor.shown.remove(m) } }))
                            .toggleStyle(MetricTileStyle(value: monitor.values[m].map(m.text)
                                ?? (CounterPreview.examples[m] == nil ? "—" : t("En juego", "In game"))))
                    }
                }
            }
            Card {
                Row(title: t("Posición", "Position")) {
                    Picker(t("Posición", "Position"), selection: $monitor.spot) {
                        ForEach(Spot.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                RowDivider()
                Row(title: t("Tamaño", "Size")) {
                    Segmented(title: t("Tamaño", "Size"),
                              choices: [Choice(value: 0.85, label: t("Pequeño", "Small")), Choice(value: 1.0, label: "Normal"),
                                        Choice(value: 1.4, label: t("Grande", "Large"))],
                              selection: $monitor.scale)
                }
            }
            HStack {
                Text(t("Se aplica a todos los juegos, también al que esté abierto.", "Applies to all games, including one that is open."))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button(t("Listo", "Done"), action: close).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
        .background(Theme.background)
        .onAppear { monitor.watch(true) }
        .onDisappear { monitor.watch(false) }
    }
}

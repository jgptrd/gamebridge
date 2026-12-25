// GameBridge — on-screen counter: FPS, load, temperatures and fan over the game.
// macOS 15's own counter (the Metal HUD) cannot choose what it shows and has no
// sensors, but it is the only source of FPS: it logs every frame while it is on.
// It cannot be hidden, moved or resized either: at the top right this panel covers
// it, and anywhere else both are visible. Without FPS the HUD stays off.
// Nothing here needs administrator rights or changes any setting of the Mac.

import SwiftUI
import AppKit
import IOKit

// MARK: - What can be shown

enum Metric: String, CaseIterable, Identifiable {
    case fps, frameTime, gpuTime, cpuUse, gpuUse, memory, cpuTemp, gpuTemp, fan, power
    var id: String { rawValue }

    static let performance: [Metric] = [.fps, .frameTime, .gpuTime]
    static let load: [Metric] = [.cpuUse, .gpuUse, .memory]
    static let sensors: [Metric] = [.cpuTemp, .gpuTemp, .fan, .power]
    static let standard: Set<Metric> = [.fps, .cpuTemp, .gpuTemp, .fan]

    var name: String {
        switch self {
        case .fps: return "FPS"
        case .frameTime: return t("Tiempo por fotograma", "Frame time")
        case .gpuTime: return t("Tiempo de GPU por fotograma", "GPU time per frame")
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
        case .gpuTime: return t("GPU/fotog.", "GPU/frame")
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
        case .frameTime, .gpuTime: return String(format: "%.1f ms", v)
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

/// Everything that does not come from the game's frames. Used from one queue only.
final class SystemSampler: @unchecked Sendable {
    let smc = SMC()
    private var lastTicks: (busy: Double, total: Double)?

    func sample(pid: pid_t?) -> [Metric: Double] {
        var r: [Metric: Double] = [:]
        r[.cpuUse] = cpuUse()
        r[.gpuUse] = gpuUse()
        r[.memory] = pid.flatMap(memory)
        r[.cpuTemp] = smc.cpuTemp
        r[.gpuTemp] = smc.gpuTemp
        r[.fan] = smc.fan
        r[.power] = smc.power
        return r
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

struct FrameSample: Equatable { let pid: pid_t; let fps, frameTime, gpuTime: Double }

/// One line per second: "Game.exe[PID:TID] … metal-HUD: first frame, …, …, interval, GPU, interval, GPU…"
/// Long lines are cut by the system log, so the last pair is never trusted.
func parseFrames(_ line: Substring) -> FrameSample? {
    guard let mark = line.range(of: "metal-HUD: "),
          let m = line[..<mark.lowerBound].firstMatch(of: #/\[(\d+):[0-9a-f]+\]/#), let pid = pid_t(m.1) else { return nil }
    let values = line[mark.upperBound...].split(separator: ",").dropFirst(3).dropLast(2).map { Double($0) ?? 0 }
    var interval = 0.0, gpu = 0.0, n = 0.0
    for i in stride(from: 0, to: values.count - 1, by: 2) where values[i] > 0 {
        interval += values[i]; gpu += values[i + 1]; n += 1
    }
    guard n > 0 else { return nil }
    return FrameSample(pid: pid, fps: 1000 * n / interval, frameTime: interval / n, gpuTime: gpu / n)
}

// MARK: - Monitor

@MainActor final class Monitor: ObservableObject {
    static let shared = Monitor()

    @Published var shown: Set<Metric> { didSet { save() } }
    @Published var spot: Spot { didSet { save() } }
    @Published var scale: Double { didSet { save() } }
    @Published private(set) var values: [Metric: Double] = [:]
    /// Game opened from here with the counter on, until it closes.
    @Published private(set) var game: String?

    let hasFan: Bool
    /// macOS only lets administrators read the system log, where the frames are.
    let canReadFrames: Bool

    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "gamebridge.sensors", qos: .utility)
    private var timer: Timer?
    private var viewers = 0
    private var sampling = false
    private var ticks = 0
    private var started = Date.distantPast
    private var seenRunning = false
    private var logProcess: Process?
    private var logPending = Data()
    private var frames: (sample: FrameSample, at: Date)?
    private var activity: NSObjectProtocol?
    private var panel: NSPanel?

    private init() {
        let d = UserDefaults.standard
        shown = d.stringArray(forKey: "panelMetrics").map { Set($0.compactMap(Metric.init)) } ?? Metric.standard
        spot = d.string(forKey: "panelSpot").flatMap(Spot.init) ?? .topRight
        scale = d.object(forKey: "panelScale") as? Double ?? 1
        hasFan = sampler.smc.hasFan
        var groups = [gid_t](repeating: 0, count: 256)
        let n = getgroups(256, &groups)
        canReadFrames = n > 0 && groups.prefix(Int(n)).contains(80)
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
        return canReadFrames || !Metric.performance.contains(m)
    }
    var visible: [Metric] { Metric.allCases.filter { shown.contains($0) && available($0) } }

    var wantsFrames: Bool { visible.contains { Metric.performance.contains($0) } }
    /// macOS's counter must be on to read frames, or when this panel cannot show FPS.
    var needsHUD: Bool { wantsFrames || visible.isEmpty || !canReadFrames }
    var coversHUD: Bool { wantsFrames && spot == .topRight }
    /// macOS 15 draws it 240 x 160 points, 16 from the right edge and 10 from the top.
    static let coverSize = NSSize(width: 246, height: 164)
    static let maxScale = 1.6

    /// Big enough to fill the covered area when only a few items are chosen.
    var effectiveScale: Double {
        guard coversHUD else { return scale }
        return max(scale, min(Self.maxScale, Self.coverSize.height / (18.7 * Double(visible.count) + 16)))
    }

    /// Settings for the game's process.
    var environment: [String: String] { wantsFrames ? ["MTL_HUD_LOG_ENABLED": "1"] : [:] }

    // MARK: Session

    func begin(_ id: String) {
        end()
        game = id
        started = Date()
        UserDefaults.standard.set(id, forKey: "panelGame")
        // Without this macOS slows the app down while the game is in front.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "On-screen counter")
        if canReadFrames { startLog() }
        updateTimer()
    }

    func end() {
        logProcess?.terminate(); logProcess = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil; frames = nil; seenRunning = false; game = nil
        UserDefaults.standard.removeObject(forKey: "panelGame")
        panel?.orderOut(nil)
        updateTimer()
    }

    /// The app is quitting: stop reading, but remember the game if it is still open.
    func shutdown() { logProcess?.terminate(); logProcess = nil }

    /// The settings sheet shows live values too.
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

    private func startLog() {
        let p = command("/usr/bin/log", ["stream", "--style", "compact",
                                         "--predicate", "composedMessage BEGINSWITH \"metal-HUD: \""])
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        logPending = Data()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { Monitor.shared.receive(data) } }
        }
        do { try p.run(); logProcess = p } catch { logProcess = nil }
    }

    private func receive(_ data: Data) {
        logPending.append(data)
        guard let end = logPending.lastIndex(of: 0x0A) else { return }
        let text = String(decoding: logPending[logPending.startIndex...end], as: UTF8.self)
        logPending = Data(logPending[logPending.index(after: end)...])
        for line in text.split(separator: "\n") {
            if let s = parseFrames(line) { frames = (s, Date()) }
        }
    }

    private func tick() {
        ticks += 1
        if game != nil, ticks % 3 == 0 { Task { await checkRunning() } }
        guard !sampling else { return }
        sampling = true
        let pid = Self.gameInFront()
        queue.async { [sampler] in
            let system = sampler.sample(pid: pid)
            DispatchQueue.main.async { MainActor.assumeIsolated { Monitor.shared.update(system) } }
        }
    }

    private func update(_ system: [Metric: Double]) {
        sampling = false
        var v = system
        if let f = frames, Date().timeIntervalSince(f.at) < 3 {
            v[.fps] = f.sample.fps; v[.frameTime] = f.sample.frameTime; v[.gpuTime] = f.sample.gpuTime
        }
        values = v
        refreshPanel()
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
        p.contentView = NSHostingView(rootView: PanelView(monitor: self))
        return p
    }
}

// MARK: - Views

struct PanelView: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let s = monitor.effectiveScale
        let covers = monitor.coversHUD
        Grid(alignment: .leading, horizontalSpacing: 14 * s, verticalSpacing: 3 * s) {
            ForEach(monitor.visible) { m in
                GridRow {
                    Text(m.tag).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: covers ? .infinity : nil, alignment: .leading)
                    Text(m.text(monitor.values[m])).monospacedDigit().foregroundStyle(.white)
                        .fontWeight(.semibold)
                        .frame(minWidth: 66 * s, alignment: .trailing)
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.system(size: 13 * s, weight: .medium))
        .padding(.horizontal, 12 * s).padding(.vertical, 8 * s)
        .frame(minWidth: covers ? Monitor.coverSize.width : nil, minHeight: covers ? Monitor.coverSize.height : nil)
        .background(.black.opacity(covers ? 1 : 0.62), in: RoundedRectangle(cornerRadius: 8))
        .fixedSize()
    }
}

/// Chooses what the counter shows, with each item's current value beside it.
struct CounterSheet: View {
    @ObservedObject var monitor: Monitor
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Form {
                section(t("Rendimiento", "Performance"), Metric.performance)
                section(t("Carga", "Load"), Metric.load)
                section(t("Sensores del Mac", "Mac sensors"), Metric.sensors)
                Section {
                    Picker(selection: $monitor.spot) {
                        ForEach(Spot.allCases) { Text($0.name).tag($0) }
                    } label: {
                        Text(t("Posición", "Position"))
                        if monitor.wantsFrames && !monitor.coversHUD {
                            Text(t("Con datos de rendimiento también verás el contador de macOS, arriba a la derecha. Solo en esa esquina queda tapado.",
                                   "With performance data you will also see macOS's counter at the top right. Only that corner covers it."))
                        }
                    }
                    Picker(t("Tamaño", "Size"), selection: $monitor.scale) {
                        Text(t("Pequeño", "Small")).tag(0.85)
                        Text(t("Normal", "Normal")).tag(1.0)
                        Text(t("Grande", "Large")).tag(1.4)
                    }
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            HStack {
                Text(t("Se aplica a todos los juegos.", "Applies to all games."))
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button(t("Listo", "Done"), action: close).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 440, height: 710)
        .onAppear { monitor.watch(true) }
        .onDisappear { monitor.watch(false) }
    }

    @ViewBuilder func section(_ title: String, _ metrics: [Metric]) -> some View {
        let items = metrics.filter(monitor.available)
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { m in
                    Toggle(isOn: Binding(get: { monitor.shown.contains(m) },
                                         set: { if $0 { monitor.shown.insert(m) } else { monitor.shown.remove(m) } })) {
                        HStack {
                            Text(m.name)
                            Spacer()
                            if let v = monitor.values[m] {
                                Text(m.text(v)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

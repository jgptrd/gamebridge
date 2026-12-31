// GameBridge — the fan controls in "Your Mac now" and the link with the fan helper.

import SwiftUI

enum FanMode: String, CaseIterable { case auto, performance, extreme, manual }
enum ManualKind: String { case speed, temperature }

@MainActor final class FanController: ObservableObject {
    static let shared = FanController()
    static let performanceTemperature = 80.0

    /// Always starts in auto: asking for the password is the user's decision each time.
    @Published private(set) var mode = FanMode.auto
    @Published var kind: ManualKind { didSet { save() } }
    @Published var speed: Double { didSet { save() } }
    @Published var temperature: Double { didSet { save() } }
    /// What the helper reports; nil until it runs.
    @Published private(set) var status: FanStatus?
    @Published private(set) var starting = false
    /// Why the last attempt ended, until something else is chosen.
    @Published private(set) var problem: String?

    /// The app must stay open for the fan to keep this speed.
    var active: Bool { mode != .auto }

    private var process: Process?
    private var timer: Timer?
    private let request = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/GameBridge/fan")

    private init() {
        let d = UserDefaults.standard
        kind = d.string(forKey: "fanKind").flatMap(ManualKind.init) ?? .temperature
        let range = Monitor.shared.fanRange ?? 1000...5000
        let v = d.object(forKey: "fanSpeed") as? Double ?? (range.lowerBound + range.upperBound) / 2
        speed = (min(max(v, range.lowerBound), range.upperBound) / 100).rounded() * 100
        let t = d.object(forKey: "fanTemperature") as? Double ?? 75
        temperature = min(max(t, FanRequest.temperatures.lowerBound), FanRequest.temperatures.upperBound)
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(kind.rawValue, forKey: "fanKind")
        d.set(speed, forKey: "fanSpeed")
        d.set(temperature, forKey: "fanTemperature")
        if process != nil { send() }
    }

    var wanted: FanRequest {
        switch mode {
        case .auto: return .auto
        case .performance: return .temperature(Self.performanceTemperature)
        case .extreme: return .full
        case .manual: return kind == .speed ? .speed(speed) : .temperature(temperature)
        }
    }

    func choose(_ new: FanMode) {
        guard new != mode else { return }
        problem = nil
        mode = new
        guard send() else {
            mode = .auto
            problem = t("No se pudo guardar el ajuste.", "The setting could not be saved.")
            return
        }
        if new != .auto, process == nil { start() }
    }

    @discardableResult private func send() -> Bool {
        try? FileManager.default.createDirectory(at: request.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? wanted.text.write(to: request, atomically: true, encoding: .utf8)) != nil
    }

    // MARK: Helper

    private func start() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/gamebridge-fan").path
        // "restore" does nothing after a normal end; if the helper died, it frees the fan.
        let script = """
        on run argv
          set h to quoted form of item 1 of argv
          set c to h & " run " & (quoted form of item 2 of argv) & " " & (item 3 of argv) & "; s=$?; " & h & " restore; exit $s"
          do shell script c with prompt (item 4 of argv) with administrator privileges
        end run
        """
        let p = command("/usr/bin/osascript", ["-e", script, helper, request.path, "\(ProcessInfo.processInfo.processIdentifier)",
                                               t("GameBridge quiere controlar el ventilador hasta que lo cierres.",
                                                 "GameBridge wants to control the fan until you quit it.")])
        let errors = Pipe()
        p.standardError = errors
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(text) } }
        }
        do { try p.run() } catch { ended(error.localizedDescription); return }
        process = p
        starting = true
        let timer = Timer(timeInterval: 1, repeats: true) { _ in Task { @MainActor in FanController.shared.refresh() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refresh() {
        let text = try? String(contentsOfFile: "/var/run/gamebridge-fan", encoding: .utf8)
        let new = process == nil ? nil : text.flatMap(FanStatus.init)
        if new != nil { starting = false }
        if new != status { status = new }
    }

    private func ended(_ error: String) {
        let asked = mode != .auto
        timer?.invalidate(); timer = nil
        process = nil; starting = false; status = nil; mode = .auto
        send()
        guard asked else { return }
        // -128 is Cancel in the password dialog.
        problem = error.contains("-128") ? t("Cancelado: macOS sigue controlando el ventilador.", "Cancelled: macOS still controls the fan.")
            : error.contains("another GameBridge") ? t("Otro GameBridge abierto controla el ventilador.", "Another open GameBridge controls the fan.")
            : t("El control se detuvo y macOS volvió a llevar el ventilador.", "Control stopped and macOS has the fan again.")
    }
}

// MARK: - View

struct FanSection: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var fan: FanController

    private var range: ClosedRange<Double> { monitor.fanRange ?? 1000...5000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(t("Control del ventilador", "Fan control")).font(.system(size: 13, weight: .semibold))
                    badge
                }
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Segmented(title: t("Control del ventilador", "Fan control"),
                      choices: [Choice(value: .auto, label: "Auto", symbol: "leaf"),
                                Choice(value: .performance, label: t("Rendimiento", "Performance"), symbol: "gauge.with.needle"),
                                Choice(value: .extreme, label: t("Extremo", "Extreme"), symbol: "wind"),
                                Choice(value: FanMode.manual, label: "Manual", symbol: "slider.horizontal.3")],
                      wide: true, selection: Binding(get: { fan.mode }, set: fan.choose))
            if fan.mode == .manual { manual }
        }
        .padding(14)
    }

    private var manual: some View {
        HStack(spacing: 14) {
            Segmented(title: t("Qué fijar", "What to set"),
                      choices: [Choice(value: ManualKind.temperature, label: t("Temperatura", "Temperature")),
                                Choice(value: .speed, label: t("Velocidad", "Speed"))],
                      selection: $fan.kind)
            if fan.kind == .temperature {
                Slider(value: rounded($fan.temperature, 1), in: FanRequest.temperatures) { Text(t("Temperatura", "Temperature")) }
                    .labelsHidden()
                value(String(format: "%.0f °C", fan.temperature))
            } else {
                Slider(value: rounded($fan.speed, 100), in: range) { Text(t("Velocidad", "Speed")) }
                    .labelsHidden()
                value(String(format: "%.0f RPM", fan.speed))
            }
        }
        .controlSize(.small)
    }

    /// Round values without the tick marks a stepped slider draws.
    private func rounded(_ value: Binding<Double>, _ step: Double) -> Binding<Double> {
        Binding(get: { value.wrappedValue }, set: { new in
            let v = (new / step).rounded() * step
            if v != value.wrappedValue { value.wrappedValue = v }
        })
    }

    private func value(_ s: String) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 74, alignment: .trailing)
    }

    /// At full speed and still above the temperature asked for.
    private var short: Bool {
        guard case .temperature(let wanted) = fan.wanted, fan.status?.state == .holding, let s = fan.status, s.level > 0.985,
              let hot = hottest else { return false }
        return hot > wanted + 2
    }
    private var hottest: Double? { [monitor.values[.cpuTemp], monitor.values[.gpuTemp]].compactMap { $0 }.max() }
    private var someoneElse: Bool { fan.mode == .auto && fan.status == nil && monitor.fanIsManual }

    private var badge: Badge? {
        if fan.starting { return Badge(text: t("Esperando contraseña", "Waiting for password"), symbol: "key.fill", color: .secondary) }
        if someoneElse { return Badge(text: t("Lo lleva otra app", "Used by another app"), symbol: "exclamationmark", color: Theme.high) }
        switch fan.status?.state {
        case .protecting: return Badge(text: t("Protegiendo del calor", "Protecting from heat"), symbol: "flame.fill", color: Theme.high)
        case .conflict: return Badge(text: t("Otra app lo cambia", "Another app changes it"), symbol: "exclamationmark", color: Theme.high)
        case .failed: return Badge(text: t("No responde", "Not responding"), symbol: "xmark", color: Theme.critical)
        case .holding where fan.active: return Badge(text: t("Activo", "Active"), symbol: "checkmark", color: Theme.good)
        default: return nil
        }
    }

    private var detail: String {
        if let p = fan.problem { return p }
        if someoneElse {
            return t("Ciérrala, o ponla en automático, antes de usar estos modos.",
                     "Quit it, or set it to automatic, before using these modes.")
        }
        switch fan.status?.state {
        case .conflict: return t("Cierra la otra app de ventiladores y elige el modo otra vez.",
                                 "Quit the other fan app and choose the mode again.")
        case .failed: return t("macOS lleva el ventilador. Elige Auto y prueba otra vez.",
                               "macOS has the fan. Choose Auto and try again.")
        case .protecting: return t("Más rápido de lo elegido: el Mac ronda los 95 °C.",
                                   "Faster than chosen: the Mac is around 95 °C.")
        default: break
        }
        if short { return t("Ya va al máximo: con esta carga no baja más.", "Already at full speed: it can't get cooler under this load.") }
        switch fan.wanted {
        case .auto: return t("macOS decide la velocidad.", "macOS decides the speed.")
        case .full: return t("Siempre al máximo. Hace más ruido.", "Always at full speed. It is louder.")
        case .speed: return t("Velocidad fija; sube sola si el Mac llega a 95 °C.", "Fixed speed; it rises by itself if the Mac reaches 95 °C.")
        case .temperature(let v):
            return t("Ajusta la velocidad para no pasar de unos \(Int(v)) °C.", "Adjusts the speed to stay around \(Int(v)) °C or below.")
        }
    }
}

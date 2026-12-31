// GameBridge — the fan controls in "Your Mac now", their one-time permission and the
// connection with the fan service.

import SwiftUI

enum FanMode: String, CaseIterable { case auto, performance, extreme, manual }
enum ManualKind: String { case speed, temperature }

@MainActor final class FanController: ObservableObject {
    static let shared = FanController()
    static let performanceTemperature = 80.0

    enum Permission { case missing, old, granted }

    /// Always starts in auto; the other modes last while the app is open.
    @Published private(set) var mode = FanMode.auto
    @Published var kind: ManualKind { didSet { save() } }
    @Published var speed: Double { didSet { save() } }
    @Published var temperature: Double { didSet { save() } }
    /// What the service reports; nil while there is no connection.
    @Published private(set) var status: FanStatus?
    /// Given once: it installs the fan service.
    @Published private(set) var permission = Permission.missing
    @Published private(set) var asking = false
    /// Why the last attempt ended, until something else is chosen.
    @Published private(set) var problem: String?

    /// The app must stay open for the fan to keep this speed.
    var active: Bool { mode != .auto }

    private var link: Int32 = -1
    private var source: DispatchSourceRead?
    private var received = ""

    private init() {
        let d = UserDefaults.standard
        kind = d.string(forKey: "fanKind").flatMap(ManualKind.init) ?? .temperature
        let range = Monitor.shared.fanRange ?? 1000...5000
        let v = d.object(forKey: "fanSpeed") as? Double ?? (range.lowerBound + range.upperBound) / 2
        speed = (min(max(v, range.lowerBound), range.upperBound) / 100).rounded() * 100
        let t = d.object(forKey: "fanTemperature") as? Double ?? 75
        temperature = min(max(t, FanRequest.temperatures.lowerBound), FanRequest.temperatures.upperBound)
        permission = Self.installed()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(kind.rawValue, forKey: "fanKind")
        d.set(speed, forKey: "fanSpeed")
        d.set(temperature, forKey: "fanTemperature")
        send()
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
        guard new != mode, !asking else { return }
        problem = nil
        mode = new
        if new == .auto { disconnect(); return }
        if link >= 0 { send(); return }
        permission = Self.installed()
        if permission == .granted { connect() } else { Task { await grant() } }
    }

    // MARK: Permission

    private static func installed() -> Permission {
        guard FileManager.default.isExecutableFile(atPath: fanServicePath) else { return .missing }
        let p = command(fanServicePath, ["version"]), out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return .missing }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) == fanServiceVersion ? .granted : .old
    }

    /// Asks for the password, once; then goes on with the mode that was chosen, if any.
    func grant() async {
        guard !asking else { return }
        asking = true; problem = nil
        let r = await capture(scriptProcess("tools/fan.sh", ["allow"]))
        asking = false
        permission = Self.installed()
        if r.code == 0, permission == .granted {
            if mode != .auto { connect() }
        } else {
            mode = .auto
            problem = t("Sin permiso: macOS sigue controlando el ventilador.", "No permission: macOS still controls the fan.")
        }
    }

    func revoke() async {
        guard !asking else { return }
        mode = .auto; disconnect()
        asking = true
        _ = await capture(scriptProcess("tools/fan.sh", ["remove"]))
        asking = false
        permission = Self.installed()
    }

    // MARK: Connection

    private func connect() {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: fanSocketPath.utf8) }
        let ok = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard fd >= 0, ok == 0 else {
            if fd >= 0 { close(fd) }
            mode = .auto
            problem = t("macOS no deja usar el servicio del ventilador. Actívalo en Ajustes del Sistema > General > Ítems de inicio.",
                        "macOS is not letting the fan service run. Turn it on in System Settings > General > Login Items.")
            return
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)   // a game opened from here must not keep it open
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        link = fd; received = ""
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { MainActor.assumeIsolated { FanController.shared.receive() } }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
        send()
    }

    private func disconnect() {
        source?.cancel(); source = nil
        link = -1; status = nil
    }

    private func send() {
        guard link >= 0 else { return }
        let text = Array((wanted.text + "\n").utf8)
        _ = write(link, text, text.count)
    }

    private func receive() {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let n = read(link, &bytes, bytes.count)
        if n < 0, errno == EAGAIN || errno == EINTR { return }
        guard n > 0 else {
            let busy = status?.state == .busy
            disconnect(); mode = .auto
            problem = busy ? t("Otro GameBridge abierto controla el ventilador.", "Another open GameBridge controls the fan.")
                : t("El control se detuvo y macOS volvió a llevar el ventilador.", "Control stopped and macOS has the fan again.")
            return
        }
        received += String(decoding: bytes.prefix(n), as: UTF8.self)
        var lines = received.components(separatedBy: "\n")
        received = String(lines.removeLast().suffix(100))
        if let new = lines.last.flatMap(FanStatus.init), new != status { status = new }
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
        if fan.asking { return Badge(text: t("Esperando contraseña", "Waiting for password"), symbol: "key.fill", color: .secondary) }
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
        case .auto:
            return fan.permission == .granted ? t("macOS decide la velocidad.", "macOS decides the speed.")
                : t("macOS decide la velocidad. Para cambiarla, el permiso se pide una sola vez.",
                    "macOS decides the speed. To change it, permission is asked for only once.")
        case .full: return t("Siempre al máximo. Hace más ruido.", "Always at full speed. It is louder.")
        case .speed: return t("Velocidad fija; sube sola si el Mac llega a 95 °C.", "Fixed speed; it rises by itself if the Mac reaches 95 °C.")
        case .temperature(let v):
            return t("Ajusta la velocidad para no pasar de unos \(Int(v)) °C.", "Adjusts the speed to stay around \(Int(v)) °C or below.")
        }
    }
}

/// Shown the first time the app opens on a Mac with a fan.
struct FanPermissionSheet: View {
    @ObservedObject var fan: FanController
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "fan.fill").font(.system(size: 28)).foregroundStyle(Theme.good).accessibilityHidden(true)
                Text(fan.permission == .old ? t("Actualiza el permiso del ventilador", "Update the fan permission")
                                            : t("Controla el ventilador al jugar", "Control the fan while you play"))
                    .font(.system(size: 18, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 10) {
                point("key.fill", t("Tu contraseña se pide una sola vez, ahora.", "Your password is asked for only once, now."))
                point("thermometer.medium", t("GameBridge podrá enfriar el Mac: tú eliges la temperatura o la velocidad.",
                                              "GameBridge can keep the Mac cool: you choose the temperature or the speed."))
                point("arrow.uturn.backward", t("Al cerrar la app, macOS vuelve a llevar el ventilador.",
                                                "When you quit the app, macOS has the fan again."))
                point("trash", t("Puedes quitar el permiso cuando quieras desde el menú GameBridge.",
                                 "You can remove the permission at any time from the GameBridge menu."))
            }
            if let p = fan.problem { Text(p).font(.system(size: 12)).foregroundStyle(Theme.high) }
            HStack {
                Spacer()
                Button(t("Ahora no", "Not now"), role: .cancel) { done() }.keyboardShortcut(.cancelAction)
                Button(fan.asking ? t("Esperando…", "Waiting…") : t("Permitir…", "Allow…")) {
                    Task { await fan.grant(); if fan.permission == .granted { done() } }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .disabled(fan.asking)
        }
        .padding(22).frame(width: 440)
        .background(Theme.background)
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(width: 18)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

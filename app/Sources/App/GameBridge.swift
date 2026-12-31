// GameBridge — mini UI for the GameBridge scripts.
// Library on the left, the selected game's page on the right, and a sheet to
// add games, without ever opening a terminal. Spanish/English by locale.
// Built by app/build-app.sh with the scripts bundled under Resources/scripts.

import SwiftUI
import AppKit

// MARK: - Localization

let isSpanish = Locale.preferredLanguages.first?.hasPrefix("es") ?? false
func t(_ es: String, _ en: String) -> String { isSpanish ? es : en }

// MARK: - Paths

enum Paths {
    static var scripts: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("scripts"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("install.sh").path) {
            return r
        }
        // Dev fallback: a bare binary in the repo's dist/ folder.
        return URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts")
    }
    static var appsDir: URL {
        let env = ProcessInfo.processInfo.environment["GW_APP_DIR"]
        return URL(fileURLWithPath: env ?? NSHomeDirectory() + "/Applications/GameBridge")
    }
}

// MARK: - Scripts

func scriptProcess(_ script: String, _ args: [String]) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [Paths.scripts.appendingPathComponent(script).path] + args
    p.currentDirectoryURL = Paths.scripts
    var env = ProcessInfo.processInfo.environment
    env["TERM"] = "dumb"
    p.environment = env
    return p
}

func cleanOutput(_ s: String) -> String {
    s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        .replacingOccurrences(of: "\r", with: "\n")
}

/// Runs a process to the end off the main thread; returns its exit code and output.
func capture(_ p: Process) async -> (code: Int32, output: String) {
    await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async {
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            do { try p.run() } catch {
                done.resume(returning: (-1, error.localizedDescription))
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            done.resume(returning: (p.terminationStatus, cleanOutput(String(decoding: data, as: UTF8.self))))
        }
    }
}

func command(_ path: String, _ args: [String]) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    return p
}

/// A long task with live output: install, uninstall, VC++ runtime, firewall.
@MainActor final class Runner: ObservableObject {
    @Published var log = ""
    @Published var running = false
    @Published var title = ""
    @Published var exitCode: Int32? = nil
    /// Progress read from the scripts' "[2/6] …" step lines.
    @Published var step = 0
    @Published var stepTotal = 0
    private var process: Process?
    private var pending = Data()

    func run(title: String, script: String, args: [String], onDone: ((Bool) -> Void)? = nil) {
        guard !running else { return }
        self.title = title
        log = ""; pending = Data(); exitCode = nil; step = 0; stepTotal = 0; running = true
        let p = scriptProcess(script, args)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let reader = pipe.fileHandleForReading
        reader.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.append(data) }
        }
        p.terminationHandler = { [weak self] proc in
            // Give the reader a moment to deliver the last lines before finishing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                guard let self else { return }
                reader.readabilityHandler = nil
                self.append(Data("\n".utf8))
                self.exitCode = proc.terminationStatus
                self.running = false
                self.process = nil
                onDone?(proc.terminationStatus == 0)
            }
        }
        do { try p.run(); process = p }
        catch {
            log = t("No se pudo ejecutar el script: ", "Could not run the script: ") + error.localizedDescription
            running = false; exitCode = -1
        }
    }

    /// Stops the current command first (a copy, a download), then the script.
    func cancel() {
        guard let p = process else { return }
        try? command("/usr/bin/pkill", ["-TERM", "-P", "\(p.processIdentifier)"]).run()
        p.terminate()
    }

    /// Only whole lines are decoded, so a character split between reads is never lost.
    private func append(_ data: Data) {
        pending.append(data)
        guard let end = pending.lastIndex(where: { $0 == 0x0A || $0 == 0x0D }) else { return }
        let text = cleanOutput(String(decoding: pending[pending.startIndex...end], as: UTF8.self))
        pending = Data(pending[pending.index(after: end)...])
        for line in text.split(separator: "\n") {
            if let m = line.firstMatch(of: #/^\[(\d+)/(\d+)\]/#), let n = Int(m.1), let total = Int(m.2) {
                step = n; stepTotal = total
            }
        }
        log += text
        if log.count > 200_000 { log = String(log.suffix(150_000)) }
    }
}

// MARK: - Library

struct Game: Identifiable, Equatable {
    let id: String   // app name without .app
    let url: URL
    var renderer: String
    var hud: Bool
}

extension NSImage {
    /// Read from the bundle: NSWorkspace keeps showing the old icon after a change.
    static func gameIcon(_ app: URL) -> NSImage {
        let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        if var name = plist?["CFBundleIconFile"] as? String {
            if !name.hasSuffix(".icns") { name += ".icns" }
            if let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Resources/" + name)),
               let image = NSImage(data: data) { return image }
        }
        return NSWorkspace.shared.icon(forFile: app.path)
    }
}

@MainActor final class Library: ObservableObject {
    @Published var games: [Game] = []
    private(set) var loaded = false
    @Published var sizes: [String: String] = [:]
    @Published var running: Set<String> = []
    @Published var icons: [String: NSImage] = [:]
    @Published var offline: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "offlineGames") ?? [])

    func reload() {
        let items = (try? FileManager.default.contentsOfDirectory(at: Paths.appsDir, includingPropertiesForKeys: nil)) ?? []
        games = items.filter { $0.pathExtension == "app" }.map { url in
            let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) ?? [:]
            func on(_ key: String) -> Bool { "\(plist[key] ?? "")" == "1" }
            return Game(id: url.deletingPathExtension().lastPathComponent, url: url,
                        renderer: on("D3DMETAL") ? "d3dmetal" : on("DXVK") ? "dxvk" : "dxmt",
                        hud: on("METAL_HUD"))
        }
        .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
        loaded = true
        for g in games { icons[g.id] = .gameIcon(g.url) }
        Task { await refreshSizes() }
        Task { await refreshRunning() }
    }

    private func refreshSizes() async {
        for g in games {
            let out = await capture(command("/usr/bin/du", ["-sk", g.url.path])).output
            guard let kb = Int64(out.prefix(while: \.isNumber)) else { continue }
            sizes[g.id] = ByteCountFormatter.string(fromByteCount: kb * 1024, countStyle: .file)
        }
    }

    func refreshRunning() async {
        let out = await capture(command("/bin/ps", ["-axo", "command="])).output
        let now = Set(games.filter { out.contains($0.url.path + "/Contents/SharedSupport/wine/") }.map(\.id))
        if now != running { running = now }
        Monitor.shared.gameRunning = !now.isEmpty
    }

    func setOffline(_ id: String, _ on: Bool) {
        if on { offline.insert(id) } else { offline.remove(id) }
        UserDefaults.standard.set(offline.sorted(), forKey: "offlineGames")
    }
}

/// What is in place on this Mac for a game's network, from tools/firewall.sh state.
struct NetworkState: Equatable {
    enum Incoming: String { case off, allowed, session, blocked, ask }
    enum Rules: String { case loaded, none, unknown }
    enum Open: String { case no, online, offline }
    var incoming: Incoming
    var rules: Rules
    var open: Open
    /// Some game, maybe another one, is open with its internet blocked.
    var blockedOpen: Bool

    init?(_ output: String) {
        var v: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let p = line.split(separator: "=", maxSplits: 1)
            if p.count == 2 { v[String(p[0])] = String(p[1]) }
        }
        guard let i = v["incoming"].flatMap(Incoming.init), let r = v["rules"].flatMap(Rules.init),
              let o = v["running"].flatMap(Open.init) else { return nil }
        incoming = i; rules = r; open = o; blockedOpen = v["blocked_open"] == "yes"
    }
}

func graphicsHint(_ renderer: String) -> String {
    switch renderer {
    case "d3dmetal": return t("Para DirectX 12 y juegos Unreal.", "For DirectX 12 and Unreal games.")
    case "dxvk": return t("Para juegos viejos (DirectX 8, 9 y 10).", "For older games (DirectX 8, 9 and 10).")
    default: return t("Recomendado para DirectX 11.", "Recommended for DirectX 11.")
    }
}

struct Message: Identifiable { let id = UUID(); let title: String; let text: String }

struct GameIcon: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(.high) }
            else { Color.clear }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Main window

struct ContentView: View {
    @StateObject private var library = Library()
    @StateObject private var runner = Runner()
    @State private var selection: String?
    /// The game the commands are filled in with: the last one selected.
    @State private var commandsGame: String?
    /// "/" cannot be part of a game's name.
    private let commandsPage = "/commands"
    @State private var adding = false
    @State private var showTask = false
    @State private var askingFan = false
    @State private var intro = IntroView.pending
    /// The toolbar comes back when the intro starts to leave, so that it does not show on top.
    @State private var toolbar = !IntroView.pending
    private let tick = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            if selection == commandsPage {
                CommandsPage(library: library, game: $commandsGame)
            } else if let game = library.games.first(where: { $0.id == selection }) {
                GamePage(game: game, library: library, openCommands: { selection = commandsPage }, runTask: runTask).id(game.id)
            } else {
                emptyState
            }
        }
        .navigationTitle("GameBridge")
        .toolbarBackground(Theme.background, for: .windowToolbar)
        .toolbar(toolbar ? .automatic : .hidden, for: .windowToolbar)
        .frame(minWidth: 740, minHeight: 500)
        .overlay {
            if intro {
                IntroView(games: library.loaded ? library.games.count : nil, leaving: { toolbar = true }) { intro = false; askForFan() }
            }
        }
        .onAppear {
            library.reload(); selectFirstIfNeeded()
            IntroView.pending = false
            if !intro { askForFan() }
        }
        .sheet(isPresented: $askingFan) { FanPermissionSheet(fan: .shared) { askingFan = false } }
        .onChange(of: library.games) { selectFirstIfNeeded() }
        .onChange(of: selection) { if selection != commandsPage { commandsGame = selection } }
        .onReceive(tick) { _ in Task { await library.refreshRunning() } }
        .sheet(isPresented: $adding) {
            AddGameSheet(taken: Set(library.games.map { $0.id.lowercased() })) { install in
                adding = false
                guard let install else { return }
                runTask(t("Instalando \(install.name)", "Installing \(install.name)"), "install.sh", install.args) { ok in
                    library.reload()
                    if ok { selection = install.name }
                }
            }
        }
        .sheet(isPresented: $showTask) {
            TaskSheet(runner: runner) { showTask = false; library.reload() }
        }
    }

    var sidebar: some View {
        List(selection: $selection) {
            Section(t("Biblioteca", "Library")) {
                ForEach(library.games) { game in
                    HStack(spacing: 10) {
                        GameIcon(image: library.icons[game.id], size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(game.id).lineLimit(1)
                            HStack(spacing: 5) {
                                if library.running.contains(game.id) {
                                    Circle().fill(Theme.good).frame(width: 6, height: 6)
                                    Text(t("En ejecución", "Running"))
                                } else { Text(library.sizes[game.id] ?? " ") }
                                if library.offline.contains(game.id) {
                                    Image(systemName: "lock.fill").font(.system(size: 9))
                                        .accessibilityLabel(t("Internet bloqueado", "Internet blocked"))
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(game.id)
                }
            }
            Section(t("Avanzado", "Advanced")) {
                Label(t("Comandos", "Commands"), systemImage: "terminal").tag(commandsPage)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) {
            Button { adding = true } label: {
                Label(t("Añadir juego", "Add game"), systemImage: "plus").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .keyboardShortcut("n")
            .padding(12)
        }
    }

    var emptyState: some View {
        ContentUnavailableView {
            Label(t("Todavía no hay juegos", "No games yet"), systemImage: "gamecontroller")
        } description: {
            Text(t("Añade un instalador de Windows o la carpeta de un juego.",
                   "Add a Windows installer or a game's folder."))
        } actions: {
            Button(t("Añadir juego", "Add game")) { adding = true }.buttonStyle(.borderedProminent)
        }
    }

    /// Offers the fan permission once; after that the fan controls ask when they are first used.
    private func askForFan() {
        let fan = FanController.shared, seen = "fanPermissionSeen"
        if Monitor.shared.hasFan, fan.permission == .old || (fan.permission == .missing && !UserDefaults.standard.bool(forKey: seen)) {
            UserDefaults.standard.set(true, forKey: seen)
            askingFan = true
        }
    }

    func selectFirstIfNeeded() {
        func exists(_ id: String?) -> Bool { library.games.contains { $0.id == id } }
        if selection != commandsPage, !exists(selection) { selection = library.games.first?.id }
        if !exists(commandsGame) { commandsGame = library.games.first?.id }
    }

    func runTask(_ title: String, _ script: String, _ args: [String], _ onDone: ((Bool) -> Void)?) {
        showTask = true
        runner.run(title: title, script: script, args: args, onDone: onDone)
    }
}

// MARK: - Game page

struct GamePage: View {
    let game: Game
    @ObservedObject var library: Library
    @ObservedObject private var monitor = Monitor.shared
    @ObservedObject private var overlay = Overlay.shared
    let openCommands: () -> Void
    let runTask: (String, String, [String], ((Bool) -> Void)?) -> Void

    @State private var renderer: String
    @State private var hud: Bool
    @State private var launching = false
    @State private var confirmUninstall = false
    @State private var confirmRules = false
    @State private var network: NetworkState?
    @State private var choosingMetrics = false
    @State private var settingOverlay = false
    @State private var showingNotes = false
    @State private var info: Message?
    @State private var failure: Message?

    init(game: Game, library: Library, openCommands: @escaping () -> Void,
         runTask: @escaping (String, String, [String], ((Bool) -> Void)?) -> Void) {
        self.game = game
        self.library = library
        self.openCommands = openCommands
        self.runTask = runTask
        _renderer = State(initialValue: game.renderer)
        _hud = State(initialValue: game.hud)
    }

    var isRunning: Bool { library.running.contains(game.id) }
    var isOffline: Bool { library.offline.contains(game.id) }

    var rendererHint: String { graphicsHint(renderer) }

    var counterHint: String {
        monitor.visible.isEmpty
            ? t("Sin datos elegidos: se verá el contador de macOS.", "Nothing chosen: macOS's own counter will show.")
            : t("Deja GameBridge abierto mientras juegas.", "Keep GameBridge open while you play.")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                MacStatus(monitor: monitor)
                playSection
                networkSection
                toolsSection
                Card {
                    Row(title: t("Desinstalar", "Uninstall"),
                        detail: t("La app y los datos del juego van a la Papelera.", "The app and the game's data go to the Trash.")) {
                        Button(t("Desinstalar…", "Uninstall…"), role: .destructive) { confirmUninstall = true }
                    }
                }
            }
            .buttonStyle(WellButtonStyle())
            .toggleStyle(.switch)
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .task(id: isRunning) { await refreshNetwork() }
        .onChange(of: game.hud) { _, now in hud = now }   // the overlay changes it too
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshNetwork() }
        }
        .alert(t("¿Quitar las reglas ahora?", "Remove the rules now?"), isPresented: $confirmRules) {
            Button(t("Quitar", "Remove"), role: .destructive) { removeRules() }
            Button(t("Cancelar", "Cancel"), role: .cancel) {}
        } message: {
            Text(t("Hay un juego abierto sin internet. Si quitas las reglas, volverá a tener conexión.",
                   "A game is open with no internet. If you remove the rules, it will be online again."))
        }
        .sheet(item: $info) { InfoSheet(message: $0) { info = nil } }
        .sheet(isPresented: $choosingMetrics) { CounterSheet(monitor: monitor, icon: library.icons[game.id]) { choosingMetrics = false } }
        .sheet(isPresented: $settingOverlay) { OverlaySheet(overlay: overlay, game: game.id, icon: library.icons[game.id],
                                                               counter: Binding(get: { hud }, set: setHud)) { settingOverlay = false } }
        .sheet(isPresented: $showingNotes) { NotesSheet(game: game.id) { showingNotes = false } }
        .alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(failure?.text ?? "") }
        .alert(t("¿Desinstalar \(game.id)?", "Uninstall \(game.id)?"), isPresented: $confirmUninstall) {
            Button(t("Desinstalar", "Uninstall"), role: .destructive) {
                runTask(t("Desinstalando \(game.id)", "Uninstalling \(game.id)"), "uninstall.sh",
                        ["--name", game.id, "--yes"]) { ok in
                    if ok { library.setOffline(game.id, false) }
                    library.reload()
                }
            }
            Button(t("Cancelar", "Cancel"), role: .cancel) {}
        } message: {
            Text(t("La app y los datos del juego van a la Papelera.", "The app and the game's data go to the Trash."))
        }
    }

    var header: some View {
        HStack(spacing: 16) {
            GameIcon(image: library.icons[game.id], size: 72)
            VStack(alignment: .leading, spacing: 5) {
                Text(game.id).font(.system(size: 24, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                HStack(spacing: 6) {
                    Circle().fill(isRunning ? AnyShapeStyle(Theme.good) : AnyShapeStyle(.tertiary)).frame(width: 7, height: 7)
                    Text(([isRunning ? t("En ejecución", "Running") : t("Listo para jugar", "Ready to play"),
                           rendererName, library.sizes[game.id]] as [String?]).compactMap { $0 }.joined(separator: " · "))
                    if noInternet {
                        Badge(text: t("Sin internet", "No internet"), symbol: "lock.fill", color: Theme.high)
                    }
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button { play() } label: {
                Label(isRunning ? t("Mostrar", "Show") : t("Jugar", "Play"),
                      systemImage: isRunning ? "macwindow" : "play.fill")
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .fixedSize()
            .disabled(launching)
        }
    }

    /// The open game's real state; when closed, what it will have on the next launch.
    var noInternet: Bool { isRunning ? network?.open == .offline : isOffline }

    var rendererName: String { ["d3dmetal": "D3DMetal", "dxvk": "DXVK"][renderer] ?? "DXMT" }

    var playSection: some View {
        Card(title: t("Al jugar", "When playing"),
             footer: isRunning ? t("Los cambios se aplican la próxima vez que abras el juego.",
                                   "Changes apply the next time you open the game.") : nil) {
            Row(title: t("Gráficos", "Graphics"), detail: rendererHint) {
                Segmented(title: t("Gráficos", "Graphics"),
                          choices: [Choice(value: "dxmt", label: "DXMT"), Choice(value: "d3dmetal", label: "D3DMetal"),
                                    Choice(value: "dxvk", label: "DXVK")],
                          selection: Binding(get: { renderer }, set: setRenderer))
            }
            RowDivider()
            Row(title: t("Contador de FPS", "FPS counter"),
                detail: hud ? counterHint : t("FPS, temperaturas y ventilador sobre el juego.",
                                              "FPS, temperatures and fan over the game.")) {
                if hud { Button(t("Elegir datos…", "Choose data…")) { choosingMetrics = true } }
                Toggle(t("Contador de FPS", "FPS counter"), isOn: Binding(get: { hud }, set: setHud)).labelsHidden()
            }
            RowDivider()
            Row(title: t("Overlay del juego", "In-game overlay"),
                detail: overlay.enabled ? t("\(overlay.shortcut.label) lo abre mientras juegas.", "\(overlay.shortcut.label) opens it while you play.")
                                        : t("Notas, contador y ventilador sin salir del juego.", "Notes, counter and fan without leaving the game.")) {
                Button(t("Notas", "Notes")) { showingNotes = true }
                if overlay.enabled { Button(t("Configurar…", "Set up…")) { settingOverlay = true } }
                Toggle(t("Overlay del juego", "In-game overlay"), isOn: $overlay.enabled).labelsHidden()
            }
        }
    }

    var toolsSection: some View {
        Card(title: t("Herramientas", "Tools")) {
            Row(title: t("Ícono", "Icon")) {
                Button(t("Usar el del juego", "Use the game's")) { quiet("tools/icon.sh", ["from-exe"]) }
                Button(t("Elegir imagen…", "Choose image…")) { pickIcon() }
            }
            RowDivider()
            Row(title: t("Diagnóstico", "Diagnostics")) {
                Button(t("Registro del juego", "Game log")) {
                    show(t("Registro del juego", "Game log"), "tools/game-log.sh", ["show"])
                }
                Button(t("Detalles técnicos", "Technical details")) {
                    show(t("Detalles técnicos", "Technical details"), "tools/status.sh", [])
                }
            }
            RowDivider()
            Row(title: t("Runtime de Visual C++", "Visual C++ runtime"),
                detail: t("Pruébalo si el juego no abre.", "Try it if the game won't open.")) {
                Button(t("Instalar", "Install")) {
                    runTask(t("Instalando el runtime de Visual C++", "Installing the Visual C++ runtime"),
                            "tools/vcredist.sh", ["--name", game.id], nil)
                }
            }
            RowDivider()
            Row(title: "Terminal", detail: t("Comandos listos para copiar, con este juego ya puesto.",
                                             "Commands ready to copy, already set to this game.")) {
                Button(t("Ver comandos", "See commands")) { openCommands() }
            }
        }
    }

    var networkSection: some View {
        Card(title: t("Red", "Network")) {
            Row(title: "Internet", badge: internetBadge, detail: internetDetail) {
                Segmented(title: "Internet",
                          choices: [Choice(value: false, label: t("Permitido", "Allowed"), symbol: "globe", tint: Theme.good),
                                    Choice(value: true, label: t("Bloqueado", "Blocked"), symbol: "lock.fill", tint: Theme.high)],
                          selection: Binding(get: { isOffline }, set: { library.setOffline(game.id, $0) }))
            }
            RowDivider()
            Row(title: t("Conexiones entrantes", "Incoming connections"), badge: incomingBadge, detail: incomingDetail) {
                switch network?.incoming {
                case .allowed:
                    Button(t("Quitar regla", "Remove rule")) {
                        networkTask(t("Quitando la regla del firewall", "Removing the firewall rule"), ["ask", "--name", game.id])
                    }
                case .ask, .blocked:
                    Button(t("Permitir", "Allow")) {
                        networkTask(t("Permitiendo las conexiones entrantes", "Allowing incoming connections"), ["allow", "--name", game.id])
                    }
                case .session:
                    Button(t("Permitir siempre", "Always allow")) {
                        networkTask(t("Permitiendo las conexiones entrantes", "Allowing incoming connections"), ["allow", "--name", game.id])
                    }
                case .off, nil: EmptyView()
                }
            }
            RowDivider()
            Row(title: t("Reglas de bloqueo", "Block rules"), badge: rulesBadge, detail: rulesDetail) {
                Button(t("Probar", "Test")) {
                    networkTask(t("Probando el bloqueo de internet", "Testing the internet block"), ["test"])
                }
                if let r = network?.rules, r != .none {
                    Button(t("Quitar", "Remove")) {
                        if network?.blockedOpen == true { confirmRules = true } else { removeRules() }
                    }
                }
            }
        }
    }

    /// Only while the game is open: the choice beside it is for the next launch.
    var internetBadge: Badge? {
        guard isRunning else { return nil }
        switch network?.open {
        case .online: return Badge(text: t("Ahora: con internet", "Now: online"), symbol: "globe", color: Theme.good)
        case .offline: return Badge(text: t("Ahora: bloqueado", "Now: blocked"), symbol: "lock.fill", color: Theme.high)
        case .no, nil: return nil
        }
    }

    var internetDetail: String {
        switch (isRunning ? network?.open : nil, isOffline) {
        case (.online, true):
            return t("El juego abierto sigue con internet. Ciérralo y pulsa Jugar para bloquearlo.",
                     "The open game still has internet. Quit it and press Play to block it.")
        case (.offline, false):
            return t("El juego abierto sigue bloqueado. Ciérralo y ábrelo de nuevo para darle internet.",
                     "The open game is still blocked. Quit it and open it again to give it internet.")
        case (.online, false): return t("El juego abierto tiene internet.", "The open game has internet.")
        case (.offline, true): return t("El juego abierto no tiene internet.", "The open game has no internet.")
        case (_, true):
            return t("Al pulsar Jugar se abrirá sin internet. macOS pedirá tu contraseña.",
                     "Play will open it with no internet. macOS will ask for your password.")
        case (_, false): return t("El juego se abrirá con internet.", "The game will open with internet.")
        }
    }

    var incomingBadge: Badge? {
        switch network?.incoming {
        case .allowed: return Badge(text: t("Permitidas", "Allowed"), symbol: "checkmark", color: Theme.good)
        case .session: return Badge(text: t("Permitidas por ahora", "Allowed for now"), symbol: "clock", color: Theme.good)
        case .ask: return Badge(text: t("Sin regla", "No rule"), symbol: "questionmark", color: .secondary)
        case .blocked: return Badge(text: t("Bloqueadas", "Blocked"), symbol: "xmark", color: Theme.high)
        case .off: return Badge(text: t("No hace falta", "Not needed"), symbol: "checkmark", color: .secondary)
        case nil: return nil
        }
    }

    var incomingDetail: String {
        switch network?.incoming {
        case .allowed: return t("Regla instalada en el firewall de macOS: no preguntará.",
                                "Rule installed in the macOS firewall: it won't ask.")
        case .session: return t("Lo aceptaste en el aviso de macOS; volverá a preguntar en otra partida.",
                                "You accepted macOS's prompt; it will ask again another time you play.")
        case .ask: return t("macOS preguntará cuando el juego quiera recibir a otros jugadores.",
                            "macOS will ask when the game wants to accept other players.")
        case .blocked: return t("El firewall de macOS no deja entrar a otros jugadores.",
                                "The macOS firewall keeps other players out.")
        case .off: return t("El firewall de macOS está apagado.", "The macOS firewall is off.")
        case nil: return t("Comprobando…", "Checking…")
        }
    }

    var rulesBadge: Badge? {
        switch network?.rules {
        case .loaded: return Badge(text: t("Activas", "Active"), symbol: "lock.fill", color: Theme.high)
        case Optional.some(.none): return Badge(text: t("Inactivas", "Not active"), symbol: "minus", color: .secondary)
        case .unknown: return Badge(text: t("Sin comprobar", "Not checked"), symbol: "questionmark", color: .secondary)
        case nil: return nil
        }
    }

    var rulesDetail: String {
        switch network?.rules {
        case .loaded: return t("Hasta que reinicies el Mac. Solo afectan a los juegos abiertos como Bloqueado.",
                               "Until you restart the Mac. They only affect games opened as Blocked.")
        case Optional.some(.none): return t("Se activan solas al abrir un juego como Bloqueado.",
                                            "They turn on by themselves when you open a game as Blocked.")
        case .unknown: return t("Se sabrá al probarlas, quitarlas o reiniciar el Mac.",
                                "Test or remove them, or restart the Mac, to know.")
        case nil: return t("Comprobando…", "Checking…")
        }
    }

    // MARK: Actions

    func refreshNetwork() async {
        let r = await capture(scriptProcess("tools/firewall.sh", ["state", "--name", game.id]))
        network = NetworkState(r.output)
    }

    func networkTask(_ title: String, _ args: [String]) {
        runTask(title, "tools/firewall.sh", args) { _ in Task { await refreshNetwork() } }
    }

    func removeRules() {
        networkTask(t("Quitando las reglas de bloqueo", "Removing the block rules"), ["online"])
    }

    func play() {
        guard !isRunning else { NSWorkspace.shared.open(game.url); return }
        // Keeps the app awake, and open without its window, for the shortcut and the pinned notes.
        let stays = overlay.enabled || !NotesStore.of(game.id).onScreen.isEmpty
        guard hud, !monitor.visible.isEmpty else {
            if stays { monitor.begin(game.id, counter: false, native: hud) }
            launch([:])
            return
        }
        launching = true
        Task {
            // If the hook cannot be added, macOS's own counter shows instead of the panel.
            let hook = await capture(scriptProcess("tools/hud.sh", ["hook", "--name", game.id]))
            launching = false
            if hook.code == 0 || stays { monitor.begin(game.id, counter: hook.code == 0, native: hook.code != 0) }
            guard hook.code == 0 else { launch([:]); return }
            launch(monitor.environment)
        }
    }

    func launch(_ environment: [String: String]) {
        guard isOffline else {
            let config = NSWorkspace.OpenConfiguration()
            config.environment = environment
            NSWorkspace.shared.openApplication(at: game.url, configuration: config) { _, error in
                guard let error else { return }
                Task { @MainActor in
                    monitor.end()
                    failure = Message(title: t("El juego no se abrió", "The game was not opened"), text: error.localizedDescription)
                }
            }
            return
        }
        launching = true
        Task {
            let p = scriptProcess("tools/firewall.sh", ["offline", "--name", game.id])
            p.environment?.merge(environment) { $1 }
            let r = await capture(p)
            launching = false
            if r.code != 0 { monitor.end() }
            await library.refreshRunning()
            await refreshNetwork()
            if r.code != 0 {
                failure = Message(title: t("El juego no se abrió", "The game was not opened"), text: lastLine(r.output))
            }
        }
    }

    func setRenderer(_ value: String) {
        renderer = value
        quiet("tools/renderer.sh", [value])
    }

    func setHud(_ on: Bool) {
        hud = on
        monitor.setCounter(on, for: game.id)
        quiet("tools/hud.sh", [on ? "on" : "off"])
    }

    /// Quick settings: no window on success; on failure, explain and show the real state.
    func quiet(_ script: String, _ args: [String]) {
        Task {
            let r = await capture(scriptProcess(script, args + ["--name", game.id]))
            library.reload()
            if r.code != 0 {
                if let real = library.games.first(where: { $0.id == game.id }) { renderer = real.renderer; hud = real.hud }
                failure = Message(title: t("No se pudo aplicar el cambio", "The change could not be applied"),
                                  text: lastLine(r.output))
            }
        }
    }

    func show(_ title: String, _ script: String, _ args: [String]) {
        Task {
            let r = await capture(scriptProcess(script, args + ["--name", game.id]))
            info = Message(title: title, text: r.output.isEmpty ? t("(sin salida)", "(no output)") : r.output)
        }
    }

    func lastLine(_ s: String) -> String {
        s.split(separator: "\n").last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ✗!")) } ?? ""
    }

    func pickIcon() {
        let p = NSOpenPanel()
        p.message = t("Elige una imagen para el ícono", "Choose an image for the icon")
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { quiet("tools/icon.sh", [u.path]) }
    }
}

// MARK: - Add game

struct Install { let name: String; let args: [String] }

/// Safe for file names and for the scripts' quoting ("Baldur's" keeps a typographic ’).
func cleanGameName(_ name: String) -> String {
    name.replacingOccurrences(of: "'", with: "’")
        .components(separatedBy: CharacterSet(charactersIn: "/\\:\"$`")).joined()
        .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
}

func suggestedName(for url: URL) -> String {
    let base = url.hasDirectoryPath ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
    let words = base
        .replacingOccurrences(of: "(?i)setup|installer|offline", with: " ", options: .regularExpression)
        .split { $0 == "_" || $0 == "-" || $0 == " " }
    return words.isEmpty ? base : words.joined(separator: " ")
}

struct AddGameSheet: View {
    let taken: Set<String>
    let done: (Install?) -> Void

    @State private var source: URL?
    @State private var name = ""
    @State private var renderer = "dxmt"
    @State private var hud = false
    @State private var isolate = true
    @State private var problem = ""
    @State private var dropping = false

    var cleanName: String { cleanGameName(name) }
    var rendererHint: String { graphicsHint(renderer) }
    var isFolder: Bool { source?.hasDirectoryPath ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t("Añadir juego", "Add game"))
                .font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            dropArea.padding(.horizontal, 20).padding(.top, 14)
            Card {
                Row(title: t("Nombre", "Name")) {
                    TextField(t("Nombre", "Name"), text: $name, prompt: Text(t("Mi juego", "My game")))
                        .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 240)
                }
                RowDivider()
                Row(title: t("Gráficos", "Graphics"), detail: rendererHint) {
                    Segmented(title: t("Gráficos", "Graphics"),
                              choices: [Choice(value: "dxmt", label: "DXMT"), Choice(value: "d3dmetal", label: "D3DMetal"),
                                        Choice(value: "dxvk", label: "DXVK")],
                              selection: $renderer)
                }
                RowDivider()
                Row(title: t("Contador de FPS", "FPS counter")) {
                    Toggle(t("Contador de FPS", "FPS counter"), isOn: $hud).labelsHidden()
                }
                RowDivider()
                Row(title: t("Aislar de mis archivos", "Isolate from my files"),
                    detail: t("El juego solo verá su propio disco C:.", "The game only sees its own C: drive.")) {
                    Toggle(t("Aislar de mis archivos", "Isolate from my files"), isOn: $isolate).labelsHidden()
                }
            }
            .toggleStyle(.switch).padding(20)
            HStack {
                Text(problem).font(.callout).foregroundStyle(Theme.critical).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(t("Cancelar", "Cancel"), role: .cancel) { done(nil) }.keyboardShortcut(.cancelAction)
                Button(t("Instalar", "Install")) { submit() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 540)
        .background(Theme.background)
        .onChange(of: name) { problem = "" }
    }

    var dropArea: some View {
        VStack(spacing: 8) {
            if let source {
                Image(systemName: isFolder ? "folder.fill" : "shippingbox.fill")
                    .font(.system(size: 28)).foregroundStyle(.tint)
                Text(source.lastPathComponent).lineLimit(1).truncationMode(.middle).padding(.horizontal, 12)
            } else {
                Image(systemName: "square.and.arrow.down").font(.system(size: 28)).foregroundStyle(.tint)
                Text(t("Arrastra aquí el instalador o la carpeta del juego", "Drag the installer or the game's folder here"))
            }
            HStack {
                Button(t("Elegir instalador…", "Choose installer…")) { pick(folder: false) }
                Button(t("Elegir carpeta…", "Choose folder…")) { pick(folder: true) }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
        .background(RoundedRectangle(cornerRadius: 10).fill(dropping ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [6, 4])))
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first else { return false }
            return use(u)
        } isTargeted: { dropping = $0 }
    }

    func pick(folder: Bool) {
        let p = NSOpenPanel()
        p.message = folder ? t("Elige la carpeta del juego", "Choose the game's folder")
                           : t("Elige el instalador (.exe o .msi)", "Choose the installer (.exe or .msi)")
        p.canChooseDirectories = folder
        p.canChooseFiles = !folder
        if p.runModal() == .OK, let u = p.url { _ = use(u) }
    }

    func use(_ u: URL) -> Bool {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
        guard isDir.boolValue || ["exe", "msi"].contains(u.pathExtension.lowercased()) else {
            problem = t("Elige un .exe, un .msi o una carpeta.", "Choose an .exe, an .msi or a folder.")
            return false
        }
        let previous = source.map(suggestedName) ?? ""
        source = URL(fileURLWithPath: u.path, isDirectory: isDir.boolValue)
        if name.isEmpty || name == previous { name = suggestedName(for: source!) }
        problem = ""
        return true
    }

    func submit() {
        guard let source else {
            problem = t("Elige primero el instalador o la carpeta.", "Choose the installer or the folder first."); return
        }
        guard !cleanName.isEmpty else { problem = t("Escribe un nombre.", "Enter a name."); return }
        guard !taken.contains(cleanName.lowercased()) else {
            problem = t("Ya hay un juego con ese nombre.", "There is already a game with that name."); return
        }
        var args = ["--yes", "--name", cleanName, "--renderer", renderer,
                    isFolder ? "--game-dir" : "--installer", source.path]
        if hud { args.append("--hud") }
        if isolate { args.append("--sandbox") }
        done(Install(name: cleanName, args: args))
    }
}

// MARK: - Task and text sheets

struct TaskSheet: View {
    @ObservedObject var runner: Runner
    var onClose: () -> Void
    @State private var details = false

    /// install.sh's steps; without a source step it would have five, but the app always passes one.
    var stepName: String {
        switch runner.step {
        case 1: return t("Comprobando este Mac", "Checking this Mac")
        case 2: return t("Descargando los componentes", "Downloading the components")
        case 3: return t("Creando la app", "Building the app")
        case 4: return t("Preparando el entorno de Windows", "Preparing the Windows environment")
        case 5: return t("Copiando o instalando el juego", "Copying or installing the game")
        case 6: return t("Aplicando los ajustes", "Applying the settings")
        default: return t("Trabajando…", "Working…")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(runner.title).font(.title3.weight(.semibold))
            if let code = runner.exitCode {
                Label(code == 0 ? t("Listo", "Done") : t("No se completó", "It did not finish"),
                      systemImage: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(code == 0 ? Theme.good : Theme.critical)
                if let summary { Text(summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            } else if runner.stepTotal > 0 {
                ProgressView(value: Double(runner.step - 1), total: Double(runner.stepTotal)) {
                    Text(stepName)
                } currentValueLabel: {
                    Text(t("Paso \(runner.step) de \(runner.stepTotal)", "Step \(runner.step) of \(runner.stepTotal)"))
                }
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(t("Trabajando…", "Working…")) }
            }
            DisclosureGroup(t("Ver detalles", "Show details"), isExpanded: $details) {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(runner.log.isEmpty ? "…" : runner.log)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled).padding(8).id("end")
                    }
                    .onChange(of: runner.log) { proxy.scrollTo("end", anchor: .bottom) }
                }
                .frame(height: 260)
                .background(.quaternary.opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(.top, 6)
            }
            HStack {
                Spacer()
                if runner.running {
                    Button(t("Cancelar", "Cancel"), role: .cancel) { runner.cancel() }
                } else {
                    Button(t("Cerrar", "Close")) { onClose() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(Theme.background)
        .interactiveDismissDisabled(runner.running)
        .onChange(of: runner.exitCode) { if let c = runner.exitCode, c != 0 { details = true } }
    }

    /// The script's own result line: why it failed, or what a task without steps did.
    var summary: String? {
        let lines = runner.log.split(separator: "\n")
        let result = runner.exitCode == 0
            ? (runner.stepTotal == 0 ? lines.last { $0.hasPrefix(" ✓") || $0.hasPrefix(" !") } : nil)
            : lines.last { $0.hasPrefix(" ✗") } ?? lines.last { $0.hasPrefix(" !") }
        return result.map { String($0.dropFirst(3)) }
    }
}

struct InfoSheet: View {
    let message: Message
    var onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message.title).font(.title3.weight(.semibold))
            ScrollView {
                Text(message.text)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).padding(8)
            }
            .background(.quaternary.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack {
                Button(t("Copiar", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.text, forType: .string)
                }
                Spacer()
                Button(t("Cerrar", "Close")) { onClose() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 420)
        .background(Theme.background)
    }
}

// MARK: - App

/// In the GameBridge menu: the fan permission can be given or taken back there.
struct FanMenu: View {
    @ObservedObject var fan: FanController
    var body: some View {
        if fan.permission != .missing {
            Button(t("Quitar el permiso del ventilador…", "Remove Fan Permission…")) { Task { await fan.revoke() } }.disabled(fan.asking)
        } else if Monitor.shared.hasFan {
            Button(t("Permitir controlar el ventilador…", "Allow Fan Control…")) { Task { await fan.grant() } }.disabled(fan.asking)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { MainActor.assumeIsolated { Overlay.shared.start() } }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { Overlay.shared.hide(returning: false); NotesStore.saveAll() } }

    /// The overlay may ask macOS to open the app only to bring it forward: no window then.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainActor.assumeIsolated { Overlay.shared.game == nil }
    }

    /// Closing the window must not take the counter, the overlay or the chosen fan speed away from an open game.
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        MainActor.assumeIsolated { Monitor.shared.game == nil && !FanController.shared.active }
    }
}

@main
struct GameBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Window("GameBridge", id: "main") { ContentView() }
            .defaultSize(width: 880, height: 820)
            .commands { SwiftUI.CommandGroup(after: .appInfo) { FanMenu(fan: .shared) } }
    }
}

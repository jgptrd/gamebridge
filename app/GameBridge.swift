// GameBridge — mini UI for the GameBridge scripts.
// One window: install a game (installer or portable folder) and manage the
// installed ones, without ever opening a terminal. Spanish/English by locale.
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
        // Dev fallback: binary run from the repo (app/../)
        return URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent().deletingLastPathComponent()
    }
    static var appsDir: URL {
        let env = ProcessInfo.processInfo.environment["GW_APP_DIR"]
        return URL(fileURLWithPath: env ?? NSHomeDirectory() + "/Applications/GameBridge")
    }
}

// MARK: - Installed games

struct Game: Identifiable {
    let id: String   // app name without .app
    let url: URL
}

func installedGames() -> [Game] {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(at: Paths.appsDir, includingPropertiesForKeys: nil) else { return [] }
    return items.filter { $0.pathExtension == "app" }
        .map { Game(id: $0.deletingPathExtension().lastPathComponent, url: $0) }
        .sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
}

// MARK: - Script runner

final class Runner: ObservableObject {
    @Published var log = ""
    @Published var running = false
    @Published var title = ""
    @Published var exitCode: Int32? = nil
    private var process: Process?

    func run(title: String, script: String, args: [String], onDone: (() -> Void)? = nil) {
        guard !running else { return }
        self.title = title
        log = ""; exitCode = nil; running = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Paths.scripts.appendingPathComponent(script).path] + args
        p.currentDirectoryURL = Paths.scripts
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty, let s = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.append(s) }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            if let rest = try? pipe.fileHandleForReading.readToEnd(),
               let s = String(data: rest, encoding: .utf8), !s.isEmpty {
                DispatchQueue.main.async { self?.append(s) }
            }
            DispatchQueue.main.async {
                self?.exitCode = proc.terminationStatus
                self?.running = false
                onDone?()
            }
        }
        do { try p.run(); process = p }
        catch {
            append(t("No se pudo ejecutar el script: ", "Could not run the script: ") + error.localizedDescription)
            running = false; exitCode = -1
        }
    }

    func cancel() {
        process?.terminate()
    }

    private func append(_ s: String) {
        // Strip ANSI colors and spinner carriage returns
        var clean = s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        clean = clean.replacingOccurrences(of: "\r", with: "\n")
        log += clean
        if log.count > 200_000 { log = String(log.suffix(150_000)) }
    }
}

// MARK: - Main view

struct ContentView: View {
    // Install form
    @State private var sourcePath = ""
    @State private var sourceIsInstaller = true
    @State private var name = ""
    @State private var renderer = "dxmt"
    @State private var hud = false
    @State private var sandbox = false
    // State
    @State private var games: [Game] = []
    @StateObject private var runner = Runner()
    @State private var showTask = false
    @State private var confirmUninstall: Game? = nil
    @State private var infoText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            installSection
            Divider()
            gamesSection
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 480)
        .onAppear { games = installedGames() }
        .sheet(isPresented: $showTask) {
            TaskSheet(runner: runner) { showTask = false; games = installedGames() }
        }
        .sheet(item: Binding(get: { infoText.map { Info(text: $0) } }, set: { infoText = $0?.text })) { info in
            InfoSheet(text: info.text) { infoText = nil }
        }
        .alert(item: Binding(get: { confirmUninstall }, set: { confirmUninstall = $0 })) { game in
            Alert(
                title: Text(t("¿Desinstalar \(game.id)?", "Uninstall \(game.id)?")),
                message: Text(t("La app y los datos del juego van a la Papelera.",
                                "The app and the game's data go to the Trash.")),
                primaryButton: .destructive(Text(t("Desinstalar", "Uninstall"))) { uninstall(game) },
                secondaryButton: .cancel(Text(t("Cancelar", "Cancel")))
            )
        }
    }

    struct Info: Identifiable { let text: String; var id: String { text } }

    // MARK: Install section

    var installSection: some View {
        GroupBox(label: Label(t("Instalar un juego", "Install a game"), systemImage: "plus.circle")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button(t("Instalador (.exe / .msi)…", "Installer (.exe / .msi)…")) { pickInstaller() }
                    Button(t("Carpeta de juego…", "Game folder…")) { pickFolder() }
                    if !sourcePath.isEmpty {
                        Text(URL(fileURLWithPath: sourcePath).lastPathComponent)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text(t("Nombre:", "Name:"))
                    TextField(t("Mi Juego", "My Game"), text: $name).frame(maxWidth: 220)
                    Picker(t("Gráficos:", "Graphics:"), selection: $renderer) {
                        Text(t("DXMT (recomendado)", "DXMT (recommended)")).tag("dxmt")
                        Text("D3DMetal").tag("d3dmetal")
                        Text(t("DXVK (juegos viejos, DX 8/9/10)", "DXVK (older games, DX 8/9/10)")).tag("dxvk")
                    }.frame(maxWidth: 280)
                }
                HStack(spacing: 16) {
                    Toggle(t("Contador de FPS", "FPS counter"), isOn: $hud)
                    Toggle(t("Aislar del Mac (sin unidad Z:)", "Isolate from the Mac (no Z: drive)"), isOn: $sandbox)
                }
                HStack {
                    Button {
                        install()
                    } label: {
                        Label(t("Instalar", "Install"), systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sourcePath.isEmpty || name.trimmingCharacters(in: .whitespaces).isEmpty || runner.running)
                    Text(t("El juego queda como una app en ~/Applications/GameBridge.",
                           "The game ends up as an app in ~/Applications/GameBridge."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(6)
        }
    }

    // MARK: Games section

    var gamesSection: some View {
        GroupBox(label: Label(t("Juegos instalados", "Installed games"), systemImage: "gamecontroller")) {
            if games.isEmpty {
                Text(t("Todavía no hay juegos. Instala el primero arriba.",
                       "No games yet. Install the first one above."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                List(games) { game in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: game.url.path))
                            .resizable().frame(width: 28, height: 28)
                        Text(game.id).font(.headline)
                        Spacer()
                        Button {
                            NSWorkspace.shared.open(game.url)
                        } label: { Label(t("Jugar", "Play"), systemImage: "play.fill") }
                        Menu {
                            Button(t("Estado", "Status")) { tool(game, "tools/status.sh", [], info: true) }
                            Menu(t("Gráficos", "Graphics")) {
                                Button("DXMT") { tool(game, "tools/renderer.sh", ["dxmt"]) }
                                Button("D3DMetal") { tool(game, "tools/renderer.sh", ["d3dmetal"]) }
                                Button(t("DXVK (juegos viejos)", "DXVK (older games)")) { tool(game, "tools/renderer.sh", ["dxvk"]) }
                            }
                            Menu(t("Contador de FPS", "FPS counter")) {
                                Button(t("Encender", "On")) { tool(game, "tools/hud.sh", ["on"]) }
                                Button(t("Apagar", "Off")) { tool(game, "tools/hud.sh", ["off"]) }
                            }
                            Menu(t("Ícono", "Icon")) {
                                Button(t("Usar el del juego (.exe)", "Use the game's (.exe)")) {
                                    tool(game, "tools/icon.sh", ["from-exe"]) { games = installedGames() }
                                }
                                Button(t("Elegir imagen…", "Choose image…")) { pickIcon(game) }
                            }
                            Menu(t("Internet", "Internet")) {
                                Button(t("Jugar sin internet", "Play with no internet")) {
                                    tool(game, "tools/firewall.sh", ["offline"])
                                }
                                Button(t("Permitir multijugador (firewall)", "Allow multiplayer (firewall)")) {
                                    tool(game, "tools/firewall.sh", ["allow"])
                                }
                            }
                            Button(t("Ver log del juego", "View game log")) { tool(game, "tools/game-log.sh", ["show"], info: true) }
                            Button(t("Instalar runtime VC++ (si el juego no abre)",
                                     "Install VC++ runtime (if the game won't open)")) { tool(game, "tools/vcredist.sh", []) }
                            Divider()
                            Button(t("Desinstalar…", "Uninstall…"), role: .destructive) { confirmUninstall = game }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton)
                        .frame(width: 40)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
                .frame(minHeight: 140)
            }
            HStack(spacing: 10) {
                Image(systemName: "network.slash").foregroundStyle(.secondary)
                Text(t("Bloqueo de internet:", "Internet block:"))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(t("Probar", "Test")) { firewallGlobal("test", t("Probando el bloqueo…", "Testing the block…")) }
                Button(t("Quitar reglas", "Remove rules")) { firewallGlobal("online", t("Quitando las reglas…", "Removing the rules…")) }
                Text(t("Las reglas se cargan con «Jugar sin internet» y se quitan aquí o al reiniciar.",
                       "Rules load with “Play with no internet” and go away here or on reboot."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(.top, 4)
        }
    }

    // MARK: Actions

    func pickInstaller() {
        let p = NSOpenPanel()
        p.title = t("Elige el instalador del juego", "Choose the game installer")
        p.allowedContentTypes = []
        p.allowsOtherFileTypes = true
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url {
            let ext = u.pathExtension.lowercased()
            guard ext == "exe" || ext == "msi" else { return }
            sourcePath = u.path; sourceIsInstaller = true
            if name.isEmpty { name = suggestName(from: u) }
        }
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.title = t("Elige la carpeta del juego", "Choose the game folder")
        p.canChooseDirectories = true
        p.canChooseFiles = false
        if p.runModal() == .OK, let u = p.url {
            sourcePath = u.path; sourceIsInstaller = false
            if name.isEmpty { name = suggestName(from: u) }
        }
    }

    func suggestName(from url: URL) -> String {
        var n = url.deletingPathExtension().lastPathComponent
        for junk in ["setup_", "Setup", "setup", "_offline", "installer", "-"] {
            n = n.replacingOccurrences(of: junk, with: " ")
        }
        n = n.replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? url.deletingPathExtension().lastPathComponent : n
    }

    func install() {
        var args = ["--yes", "--name", name.trimmingCharacters(in: .whitespaces), "--renderer", renderer]
        args += [sourceIsInstaller ? "--installer" : "--game-dir", sourcePath]
        if hud { args.append("--hud") }
        if sandbox { args.append("--sandbox") }
        showTask = true
        runner.run(title: t("Instalando \(name)…", "Installing \(name)…"),
                   script: "install.sh", args: args)
    }

    func pickIcon(_ game: Game) {
        let p = NSOpenPanel()
        p.title = t("Elige una imagen para el ícono", "Choose an image for the icon")
        p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url {
            tool(game, "tools/icon.sh", [u.path]) { games = installedGames() }
        }
    }

    func tool(_ game: Game, _ script: String, _ extra: [String], info: Bool = false,
              onDone: (() -> Void)? = nil) {
        let args = ["--name", game.id] + extra
        if info {
            // Short read-only tools: capture quietly and show as text
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [Paths.scripts.appendingPathComponent(script).path] + args
            var env = ProcessInfo.processInfo.environment
            env["TERM"] = "dumb"
            p.environment = env
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
            try? p.run(); p.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            var out = String(data: data, encoding: .utf8) ?? ""
            out = out.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            infoText = out.isEmpty ? t("(sin salida)", "(no output)") : out
        } else {
            showTask = true
            runner.run(title: game.id + " — " + script, script: script, args: args, onDone: onDone)
        }
    }

    func firewallGlobal(_ cmd: String, _ title: String) {
        showTask = true
        runner.run(title: title, script: "tools/firewall.sh", args: [cmd])
    }

    func uninstall(_ game: Game) {
        showTask = true
        runner.run(title: t("Desinstalando \(game.id)…", "Uninstalling \(game.id)…"),
                   script: "uninstall.sh", args: ["--name", game.id, "--yes"]) {
            games = installedGames()
        }
    }
}

// MARK: - Sheets

struct TaskSheet: View {
    @ObservedObject var runner: Runner
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if runner.running { ProgressView().controlSize(.small) }
                Text(runner.title).font(.headline)
                Spacer()
                if let code = runner.exitCode {
                    Label(code == 0 ? t("Listo", "Done") : t("Falló (código \(code))", "Failed (code \(code))"),
                          systemImage: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(code == 0 ? .green : .red)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    Text(runner.log.isEmpty ? "…" : runner.log)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .id("end")
                }
                .onChange(of: runner.log) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .frame(minWidth: 620, minHeight: 320)
            .background(.quaternary.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            HStack {
                if runner.running {
                    Button(t("Cancelar", "Cancel"), role: .destructive) { runner.cancel() }
                    Text(t("La instalación puede tardar varios minutos.",
                           "The install can take several minutes."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("Cerrar", "Close")) { onClose() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(runner.running)
            }
        }
        .padding(14)
        .interactiveDismissDisabled(runner.running)
    }
}

struct InfoSheet: View {
    let text: String
    var onClose: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(minWidth: 560, minHeight: 300)
            HStack { Spacer(); Button(t("Cerrar", "Close")) { onClose() }.keyboardShortcut(.defaultAction) }
        }
        .padding(14)
    }
}

// MARK: - App

@main
struct GameBridgeApp: App {
    var body: some Scene {
        WindowGroup("GameBridge") {
            ContentView()
        }
    }
}

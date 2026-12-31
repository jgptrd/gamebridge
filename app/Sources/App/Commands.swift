// GameBridge — the Commands page: every script the app uses, grouped by the problem it
// solves, already filled in for the chosen game and ready to paste in Terminal.

import SwiftUI
import AppKit

// MARK: - Building a command

/// One piece of a command: what goes to the clipboard and how it looks on the page.
struct Piece {
    enum Kind { case plain, script, filled, missing }
    let text: String
    let shown: String
    let kind: Kind

    /// Shown with invisible joiners, so an option like --name is never split between lines.
    static func word(_ s: String) -> Piece {
        Piece(text: s, shown: s.replacingOccurrences(of: "-", with: "-\u{2060}"), kind: .plain)
    }
    /// A value taken from this Mac (the game, a file), quoted for the shell.
    static func value(_ s: String) -> Piece { Piece(text: shellQuoted(s), shown: shellQuoted(s), kind: .filled) }
    /// An example the user has to replace.
    static func missing(_ s: String) -> Piece { Piece(text: shellQuoted(s), shown: shellQuoted(s), kind: .missing) }
    /// Started through bash with its whole path: it works from any folder, and also when
    /// macOS marks the downloaded files and refuses to run them directly.
    static func script(_ name: String) -> Piece {
        Piece(text: "bash " + shellQuoted(Paths.scripts.appendingPathComponent(name).path), shown: "bash …/\(name)", kind: .script)
    }
}

func shellQuoted(_ s: String) -> String {
    let safe = !s.isEmpty && s.unicodeScalars.allSatisfy {
        $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "/._-+:@%,".unicodeScalars.contains($0))
    }
    return safe ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

enum FileKind { case installer, folder, image }

/// One form of a command: what it does, what it needs and its pieces.
struct Variant {
    var label = ""
    let detail: String
    var password = false
    /// It refuses to run, or can fail, while the game is open.
    var closed = false
    var danger = false
    let pieces: [Piece]

    var text: String { pieces.map(\.text).joined(separator: " ") }
    var missing: Bool { pieces.contains { $0.kind == .missing } }
}

struct TerminalCommand: Identifiable {
    let id: String
    let title: String
    var file: FileKind?
    /// Chosen from a menu instead of a segmented control.
    var menu = false
    let variants: [Variant]
}

struct CommandGroup: Identifiable {
    let title: String
    let commands: [TerminalCommand]
    var id: String { title }
}

// MARK: - The commands

/// What the commands are filled in with.
struct CommandContext {
    var game: String?
    var renderer: String?
    /// Programs found inside the game, as C:\ paths, and the one it opens now.
    var programs: [String] = []
    var currentProgram: String?
    var files: [String: URL] = [:]

    private var name: Piece { game.map(Piece.value) ?? .missing(t("Mi juego", "My game")) }

    /// Only when the games are not in the scripts' default folder.
    private var folder: [Piece] {
        Paths.appsDir.path == NSHomeDirectory() + "/Applications/GameBridge" ? [] : [.word("--dir"), .value(Paths.appsDir.path)]
    }

    private func script(_ file: String, _ args: [Piece] = []) -> [Piece] {
        [.script(file)] + args + [.word("--name"), name] + folder
    }

    private func words(_ file: String, _ args: String...) -> [Piece] { script(file, args.map(Piece.word)) }

    private func install(_ id: String, _ option: String, _ example: String) -> [Piece] {
        let file = files[id]
        let title = file.map { cleanGameName(suggestedName(for: $0)) } ?? ""
        return [.script("install.sh"), .word("--name"), title.isEmpty ? .missing(t("Mi juego", "My game")) : .value(title),
                .word(option), file.map { .value($0.path) } ?? .missing(example)] + folder
    }

    var groups: [CommandGroup] {
        [
            CommandGroup(title: t("El juego no abre o se cierra", "The game won't open or closes"), commands: [
                TerminalCommand(id: "status", title: t("Ver cómo está configurado", "See how it is set up"), variants: [
                    Variant(detail: t("Motor, gráficos, programa que abre, tamaño y registros.",
                                      "Engine, graphics, the program it opens, size and logs."),
                            pieces: script("tools/status.sh")),
                ]),
                TerminalCommand(id: "log", title: t("Registro del juego", "Game log"), variants: [
                    Variant(label: t("Ver", "Show"), detail: t("Las últimas 100 líneas: ahí suele salir el error.",
                                                               "The last 100 lines: the error is usually there."),
                            pieces: words("tools/game-log.sh", "show", "--lines", "100")),
                    Variant(label: t("Seguir", "Follow"), detail: t("En vivo mientras juegas. Control+C para salir.",
                                                                    "Live while you play. Control+C to stop."),
                            pieces: words("tools/game-log.sh", "follow")),
                    Variant(label: t("Listar", "List"), detail: t("Todos los registros, del más nuevo al más viejo.",
                                                                  "Every log file, newest first."),
                            pieces: words("tools/game-log.sh", "list")),
                ]),
                TerminalCommand(id: "vcredist", title: t("Instalar el runtime de Visual C++", "Install the Visual C++ runtime"), variants: [
                    Variant(detail: t("Descarga el oficial de Microsoft. Su falta es la causa más común.",
                                      "Downloads Microsoft's own. Missing it is the most common cause."),
                            closed: true, pieces: script("tools/vcredist.sh")),
                ]),
                TerminalCommand(id: "exe", title: t("Cambiar el programa que abre", "Change the program it opens"), menu: true,
                                variants: programVariants),
            ]),
            CommandGroup(title: t("Va lento o se ve mal", "It runs slowly or looks wrong"), commands: [
                TerminalCommand(id: "renderer", title: t("Cambiar los gráficos", "Change the graphics"),
                                variants: [("dxmt", "DXMT"), ("d3dmetal", "D3DMetal"), ("dxvk", "DXVK")].map { value, label in
                    Variant(label: label, detail: graphicsHint(value) + (value == renderer ? t(" Es el que usa ahora.", " In use now.") : ""),
                            pieces: words("tools/renderer.sh", value))
                }),
                TerminalCommand(id: "perf", title: t("Medir CPU y memoria", "Measure CPU and memory"), variants: [
                    Variant(label: t("En vivo", "Live"), detail: t("Una línea cada 2 segundos. Control+C para salir.",
                                                                   "One line every 2 seconds. Control+C to stop."),
                            pieces: script("tools/perf.sh")),
                    Variant(label: t("Una vez", "Once"), detail: t("Una sola medida, con cada proceso del juego.",
                                                                   "A single reading, with each of the game's processes."),
                            pieces: words("tools/perf.sh", "--once")),
                    Variant(label: t("Guardar", "Save"), detail: t("En vivo, y además lo guarda en el Escritorio.",
                                                                   "Live, and also saved to the Desktop."),
                            pieces: script("tools/perf.sh", [.word("--log"), logFile])),
                ]),
                TerminalCommand(id: "hud", title: t("Contador de FPS", "FPS counter"), variants: [
                    Variant(label: t("Encender", "On"), detail: t("Se verá la próxima vez que abras el juego.",
                                                                  "It shows the next time you open the game."),
                            pieces: words("tools/hud.sh", "on")),
                    Variant(label: t("Apagar", "Off"), detail: t("Desaparece la próxima vez que abras el juego.",
                                                                 "It goes away the next time you open the game."),
                            pieces: words("tools/hud.sh", "off")),
                ]),
            ]),
            CommandGroup(title: t("El Mac se calienta", "The Mac gets hot"), commands: [
                TerminalCommand(id: "fan", title: t("Permiso para controlar el ventilador", "Permission to control the fan"), variants: [
                    Variant(label: t("Ver", "Show"), detail: t("Dice si GameBridge puede controlarlo.", "Tells whether GameBridge can control it."),
                            pieces: [.script("tools/fan.sh"), .word("status")]),
                    Variant(label: t("Dar", "Allow"), detail: t("Se da una sola vez. Luego se controla desde la app.",
                                                                "Given only once. Then it is controlled from the app."),
                            password: true, pieces: [.script("tools/fan.sh"), .word("allow")]),
                    Variant(label: t("Quitar", "Remove"), detail: t("macOS vuelve a llevar el ventilador.", "macOS controls the fan again."),
                            password: true, pieces: [.script("tools/fan.sh"), .word("remove")]),
                ]),
            ]),
            CommandGroup(title: t("Internet y conexiones", "Internet and connections"), commands: [
                TerminalCommand(id: "net", title: t("Ver qué reglas hay puestas", "See which rules are in place"), variants: [
                    Variant(detail: t("Firewall de macOS y bloqueo de internet.", "macOS firewall and internet block."),
                            pieces: words("tools/firewall.sh", "status")),
                ]),
                TerminalCommand(id: "incoming", title: t("Conexiones entrantes", "Incoming connections"), variants: [
                    Variant(label: t("Permitir", "Allow"), detail: t("macOS deja de preguntar por este juego.",
                                                                     "macOS stops asking about this game."),
                            password: true, pieces: words("tools/firewall.sh", "allow")),
                    Variant(label: t("Quitar regla", "Remove rule"), detail: t("macOS volverá a preguntar.", "macOS will ask again."),
                            password: true, pieces: words("tools/firewall.sh", "ask")),
                ]),
                TerminalCommand(id: "offline", title: t("Abrir el juego sin internet", "Open the game with no internet"), variants: [
                    Variant(detail: t("Solo para esta partida.", "Only for this session."),
                            password: true, closed: true, pieces: words("tools/firewall.sh", "offline")),
                ]),
                TerminalCommand(id: "rules", title: t("Reglas de bloqueo", "Block rules"), variants: [
                    Variant(label: t("Probar", "Test"), detail: t("Comprueba que el bloqueo funciona, sin abrir ningún juego.",
                                                                  "Checks that the block works, without opening any game."),
                            password: true, pieces: [.script("tools/firewall.sh"), .word("test")]),
                    Variant(label: t("Quitar", "Remove"), detail: t("Vale para todos los juegos. Los bloqueados que estén abiertos recuperan internet.",
                                                                    "For every game. Blocked ones that are open get their internet back."),
                            password: true, pieces: [.script("tools/firewall.sh"), .word("online")]),
                ]),
            ]),
            CommandGroup(title: t("Ajustes de Windows e ícono", "Windows settings and icon"), commands: [
                TerminalCommand(id: "wine", title: t("Abrir una herramienta de Windows", "Open a Windows tool"), variants: [
                    Variant(label: "winecfg", detail: t("Versión de Windows, pantalla, audio y unidades.",
                                                        "Windows version, display, audio and drives."),
                            closed: true, pieces: script("tools/wine-cmd.sh") + [.word("winecfg")]),
                    Variant(label: "regedit", detail: t("Editor del registro de Windows.", "Windows registry editor."),
                            closed: true, pieces: script("tools/wine-cmd.sh") + [.word("regedit")]),
                ]),
                TerminalCommand(id: "icon", title: t("Usar el ícono del juego", "Use the game's icon"), variants: [
                    Variant(detail: t("Lo saca del .exe.", "Taken from the .exe."), pieces: words("tools/icon.sh", "from-exe")),
                ]),
                TerminalCommand(id: "image", title: t("Usar una imagen como ícono", "Use an image as the icon"), file: .image, variants: [
                    Variant(detail: t("PNG, JPG, ICO, ICNS o WebP.", "PNG, JPG, ICO, ICNS or WebP."),
                            pieces: script("tools/icon.sh", [files["image"].map { .value($0.path) } ?? .missing(t("/ruta/imagen.png", "/path/image.png"))])),
                ]),
            ]),
            CommandGroup(title: t("Instalar y desinstalar", "Install and uninstall"), commands: [
                TerminalCommand(id: "installer", title: t("Instalar con un instalador", "Install with an installer"), file: .installer, variants: [
                    Variant(detail: t("Un .exe o .msi, por ejemplo de GOG o Steam.", "An .exe or .msi, for example from GOG or Steam."),
                            pieces: install("installer", "--installer", t("/ruta/setup.exe", "/path/setup.exe"))),
                ]),
                TerminalCommand(id: "folder", title: t("Instalar desde una carpeta", "Install from a folder"), file: .folder, variants: [
                    Variant(detail: t("Un juego ya instalado, copiado de un PC.", "A game already installed, copied from a PC."),
                            pieces: install("folder", "--game-dir", t("/ruta/del/juego", "/path/to/game"))),
                ]),
                TerminalCommand(id: "uninstall", title: t("Desinstalar", "Uninstall"), variants: [
                    Variant(label: t("A la Papelera", "To the Trash"), detail: t("La app y los datos del juego. Pregunta antes.",
                                                                                 "The app and the game's data. It asks first."),
                            danger: true, pieces: script("uninstall.sh")),
                    Variant(label: t("Borrar", "Delete"), detail: t("La app y los datos del juego, para siempre. Pregunta antes.",
                                                                    "The app and the game's data, forever. It asks first."),
                            danger: true, pieces: words("uninstall.sh", "--delete")),
                ]),
            ]),
            CommandGroup(title: t("Más opciones", "More options"), commands: [
                TerminalCommand(id: "help", title: t("Ver todas las opciones de un comando", "See every option of a command"), menu: true,
                                variants: Self.scripts.map { file in
                    Variant(label: (file as NSString).lastPathComponent, detail: t("Solo muestra la ayuda, no cambia nada.", "Only shows the help, changes nothing."),
                            pieces: [.script(file), .word("--help")])
                }),
            ]),
        ]
    }

    static let scripts = ["install.sh", "uninstall.sh"] + ["status", "game-log", "set-exe", "vcredist", "renderer", "perf",
                                                           "hud", "fan", "firewall", "wine-cmd", "icon"].map { "tools/\($0).sh" }

    private var logFile: Piece {
        let file = (game ?? "GameBridge") + t(" rendimiento.txt", " performance.txt")
        return .value(NSHomeDirectory() + "/Desktop/" + file)
    }

    private var programVariants: [Variant] {
        guard !programs.isEmpty else {
            return [Variant(detail: t("El .exe que abre la app.", "The .exe the app opens."),
                            pieces: script("tools/set-exe.sh", [.missing(#"C:\Games\Game\Game.exe"#)]))]
        }
        return programs.map { path in
            Variant(label: path, detail: path == currentProgram ? (programs.count > 1 ? t("Es el que abre ahora.", "It is the one it opens now.")
                                                                              : t("Es el que abre ahora; no se encontró otro.",
                                                                                  "It is the one it opens now; no other was found."))
                                                                : t("Pasará a abrir este .exe.", "It will open this .exe instead."),
                    pieces: script("tools/set-exe.sh", [.value(path)]))
        }
    }

    /// Reads tools/set-exe.sh's listing: "Current: C:\…" and one candidate per line.
    mutating func readPrograms(_ output: String) {
        let lines = output.split(separator: "\n").map(String.init)
        currentProgram = lines.first { $0.hasPrefix("Current: C:\\") }.map { String($0.dropFirst("Current: ".count)) }
        let found = lines.filter { $0.hasPrefix("  C:\\") }.map { String($0.dropFirst(2)) }
        programs = (currentProgram.map { [$0] } ?? []) + found.filter { $0.lowercased() != currentProgram?.lowercased() }
    }
}

// MARK: - Page

struct CommandsPage: View {
    @ObservedObject var library: Library
    @Binding var game: String?

    @State private var context = CommandContext()
    @State private var chosen: [String: Int] = [:]
    @State private var copied: String?

    init(library: Library, game: Binding<String?>) {
        self.library = library
        _game = game
        _context = State(initialValue: CommandContext(game: game.wrappedValue))
    }

    /// macOS opens a freshly downloaded app from a temporary folder that goes away on quit.
    private var temporary: Bool { Paths.scripts.path.contains("/AppTranslocation/") }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 14).frame(maxWidth: 760)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if temporary {
                        Label(t("Mueve GameBridge a la carpeta Aplicaciones y ábrelo de nuevo: desde aquí, los comandos dejan de servir al cerrarlo.",
                                "Move GameBridge to the Applications folder and open it again: from here, the commands stop working when you quit it."),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12)).foregroundStyle(Theme.high).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(context.groups) { group in
                        Card(title: group.title) {
                            ForEach(group.commands) { c in
                                if c.id != group.commands.first?.id { RowDivider() }
                                row(c)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 18)
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(WellButtonStyle())
        .frame(maxWidth: .infinity)
        .background(Theme.background)
        .task(id: game) { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(t("Comandos", "Commands")).font(.system(size: 24, weight: .semibold)).fixedSize()
                Spacer(minLength: 12)
                if !library.games.isEmpty {
                    WellMenu(title: t("Juego", "Game"), label: game ?? "—", options: library.games.map(\.id),
                             selected: library.games.firstIndex { $0.id == game }, width: 190) { game = library.games[$0].id }
                }
                Button(t("Abrir Terminal", "Open Terminal")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
                }
                .fixedSize()
            }
            Text(t("Elige el juego, haz clic en un comando para copiarlo y pégalo en Terminal.",
                   "Choose the game, click a command to copy it and paste it in Terminal."))
                // Not fixedSize: outside a scroll view it would make the window's minimum height huge.
                .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 14) {
                legend(Theme.cpuLine, t("Ya rellenado", "Already filled in"))
                legend(Theme.high, t("Ejemplo: cámbialo por lo tuyo", "Example: replace it with yours"))
                Text(t("Se copia con la ruta completa.", "It is copied with its full path.")).foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func row(_ c: TerminalCommand) -> some View {
        let start = c.id == "renderer" ? ["dxmt", "d3dmetal", "dxvk"].firstIndex(of: context.renderer ?? "") ?? 0 : 0
        let index = min(chosen[c.id] ?? start, c.variants.count - 1), v = c.variants[index]
        let open = v.closed && game.map(library.running.contains) == true
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(c.title).font(.system(size: 13, weight: .medium))
                        if open { Badge(text: t("Cierra antes el juego", "Quit the game first"), symbol: "exclamationmark", color: Theme.high) }
                        else if v.password { Badge(text: t("Pide contraseña", "Asks for password"), symbol: "key.fill", color: .secondary) }
                    }
                    Text(v.detail).font(.system(size: 11)).foregroundStyle(v.danger ? Theme.critical : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if let kind = c.file {
                    Button(kind == .folder ? t("Elegir carpeta…", "Choose folder…") : t("Elegir archivo…", "Choose file…")) { pick(c.id, kind) }
                } else if c.menu, c.variants.count > 1 {
                    WellMenu(title: c.title, label: v.label.components(separatedBy: "\\").last ?? v.label,
                             options: c.variants.map(\.label), selected: index, width: 170) { chosen[c.id] = $0 }
                } else if c.variants.count > 1 {
                    Segmented(title: c.title, choices: c.variants.indices.map { Choice(value: $0, label: c.variants[$0].label) },
                              selection: Binding(get: { index }, set: { chosen[c.id] = $0 }))
                }
            }
            CommandLineButton(title: c.title, variant: v, copied: copied == v.text) { copy(v.text) }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    // MARK: Actions

    private func load() async {
        context.game = game
        context.programs = []; context.currentProgram = nil
        chosen["exe"] = nil; chosen["renderer"] = nil
        context.renderer = library.games.first { $0.id == game }?.renderer
        guard let game else { return }
        let out = await capture(scriptProcess("tools/set-exe.sh", ["--name", game])).output
        guard !Task.isCancelled, context.game == game else { return }
        context.readPrograms(out)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = text
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copied == text { copied = nil }
        }
    }

    private func pick(_ id: String, _ kind: FileKind) {
        let p = NSOpenPanel()
        p.canChooseDirectories = kind == .folder
        p.canChooseFiles = kind != .folder
        switch kind {
        case .installer: p.message = t("Elige el instalador (.exe o .msi)", "Choose the installer (.exe or .msi)")
        case .folder: p.message = t("Elige la carpeta del juego", "Choose the game's folder")
        case .image: p.message = t("Elige una imagen para el ícono", "Choose an image for the icon")
        }
        if p.runModal() == .OK, let u = p.url { context.files[id] = u }
    }
}

/// The command itself: the whole line is the copy button.
struct CommandLineButton: View {
    let title: String
    let variant: Variant
    let copied: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Text(styled).font(.system(size: 11.5, design: .monospaced))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    Text(copied ? t("Copiado", "Copied") : t("Copiar", "Copy"))
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(copied ? Theme.good : .secondary).fixedSize()
            }
        }
        .buttonStyle(LineStyle())
        .help(variant.text)
        .accessibilityLabel(t("Copiar: ", "Copy: ") + title)
        .accessibilityValue(variant.text)
    }

    private var styled: AttributedString {
        var out = AttributedString()
        for p in variant.pieces {
            if !out.characters.isEmpty { out += AttributedString(" ") }
            var s = AttributedString(p.shown)
            switch p.kind {
            case .plain, .script: break
            case .filled: s.foregroundColor = Theme.cpuLine
            case .missing: s.foregroundColor = Theme.high
            }
            out += s
        }
        return out
    }

    private struct LineStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Line(configuration: configuration) }
        private struct Line: View {
            let configuration: Configuration
            @State private var hovering = false
            var body: some View {
                configuration.label
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Color.primary.opacity(configuration.isPressed ? 0.15 : hovering ? 0.1 : 0.055),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                    .onHover { hovering = $0 }
            }
        }
    }
}

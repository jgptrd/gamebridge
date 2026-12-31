// GameBridge — the in-game overlay: a shortcut opens notes, temperatures and the fan over
// the game, and the same shortcut goes back to it.
// The shortcut exists only while a game of the library is in front, so other apps keep it.
// It is a normal macOS hot key: it needs no permission and reads no other keys.

import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Shortcut

struct Shortcut: Codable, Equatable {
    var key: UInt32
    /// Carbon's masks: cmdKey, optionKey, controlKey, shiftKey.
    var modifiers: UInt32
    /// What the key has written on it.
    var name: String

    static let standard = Shortcut(key: UInt32(kVK_Tab), modifiers: UInt32(shiftKey), name: "Tab")

    var label: String {
        ([(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + " " + name).trimmingCharacters(in: .whitespaces)
    }

    private static let named: [Int: String] = [
        kVK_Tab: "Tab", kVK_Space: t("Espacio", "Space"), kVK_Return: "↩", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19"]
    private static let taken = [kVK_Tab, kVK_ANSI_Q, kVK_ANSI_W, kVK_ANSI_H, kVK_ANSI_M, kVK_Space]

    enum Refusal: Error { case modifier, reserved }

    /// A key that games and typing also use needs ⌃, ⌥ or ⌘ with it.
    static func from(_ e: NSEvent) -> Result<Shortcut, Refusal> {
        let f = e.modifierFlags, code = Int(e.keyCode)
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        let special = named[code], isF = special?.hasPrefix("F") == true && (special?.count ?? 0) > 1
        let strong = m & (controlKey | optionKey | cmdKey) != 0
        guard strong || isF || (m == shiftKey && code == kVK_Tab) else { return .failure(.modifier) }
        if m & cmdKey != 0, m & (controlKey | optionKey) == 0, taken.contains(code) { return .failure(.reserved) }
        let plain = e.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        return .success(Shortcut(key: UInt32(code), modifiers: UInt32(m), name: special ?? (plain.isEmpty ? "#\(code)" : plain)))
    }
}

/// One system-wide key combination.
@MainActor final class HotKey {
    private var ref: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    static var pressed: () -> Void = {}

    /// False if macOS or another app keeps that combination.
    func register(_ s: Shortcut) -> Bool {
        unregister()
        if Self.handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.pressed() }
                return noErr
            }, 1, &kind, nil, &Self.handler)
        }
        let id = EventHotKeyID(signature: 0x47424F56, id: 1)   // "GBOV"
        return RegisterEventHotKey(s.key, s.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr && ref != nil
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

// MARK: - Controller

/// Borderless windows do not take the keyboard unless they say so.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// Otherwise activating the app would also bring its normal window in front of the game.
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { Overlay.shared.hide() }
}

@MainActor final class Overlay: ObservableObject {
    static let shared = Overlay()

    @Published var enabled: Bool { didSet { save() } }
    @Published var shortcut: Shortcut { didSet { save() } }
    @Published var showsNotes: Bool { didSet { save() } }
    @Published var showsMac: Bool { didSet { save() } }
    @Published var dim: Double { didSet { save() } }
    /// The game it is open over.
    @Published private(set) var game: String?
    @Published private(set) var since: Date?
    @Published private(set) var icon: NSImage?
    /// The combination could not be taken the last time a game was in front.
    @Published private(set) var refused = false
    /// The game came with macOS's own counter.
    private(set) var nativeCounter = false

    private let hotKey = HotKey()
    private var registered: Shortcut?
    private var panel: OverlayPanel?
    private var back: NSRunningApplication?

    private init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "overlay") as? Bool ?? true
        shortcut = d.data(forKey: "overlayShortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard
        showsNotes = d.object(forKey: "overlayNotes") as? Bool ?? true
        showsMac = d.object(forKey: "overlayMac") as? Bool ?? true
        dim = d.object(forKey: "overlayDim") as? Double ?? 0.6
    }

    /// Called once, when the app has started.
    func start() {
        HotKey.pressed = { Overlay.shared.toggle() }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Overlay.shared.refreshShortcut(); PinnedNotes.shared.refresh() }
        }
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { n in
            let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                let o = Overlay.shared
                if o.game != nil, pid == o.back?.processIdentifier { o.hide(returning: false) }
                o.refreshShortcut()
                PinnedNotes.shared.refresh()
            }
        }
        // Changing to another app closes it; the game is not brought back over that app.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Overlay.shared.hide(returning: false) }
        }
        refreshShortcut()
        PinnedNotes.shared.refresh()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(enabled, forKey: "overlay")
        d.set(try? JSONEncoder().encode(shortcut), forKey: "overlayShortcut")
        d.set(showsNotes, forKey: "overlayNotes")
        d.set(showsMac, forKey: "overlayMac")
        d.set(dim, forKey: "overlayDim")
        refreshShortcut()
    }

    private func refreshShortcut() {
        let wanted = game != nil || (enabled && Self.gameInFront() != nil) ? shortcut : nil
        guard wanted != registered else { return }
        hotKey.unregister()
        registered = nil
        guard let wanted else { return }
        let ok = hotKey.register(wanted)
        if ok { registered = wanted }
        if refused == ok { refused = !ok }
    }

    /// Whether macOS lets the app have it; tried for an instant.
    func canUse(_ s: Shortcut) -> Bool {
        guard registered != s else { return true }
        let ok = hotKey.register(s)
        hotKey.unregister(); registered = nil
        refreshShortcut()
        return ok
    }

    /// The library's game in front. Wine runs its programs from a temporary folder, so the
    /// game is known by the Windows folder it was started with, which is inside its app.
    static func gameInFront() -> (id: String, app: NSRunningApplication)? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.localizedName?.lowercased().hasSuffix(".exe") == true,
              let prefix = winePrefix(of: app.processIdentifier) else { return nil }
        let path = URL(fileURLWithPath: prefix).resolvingSymlinksInPath().path
        let root = Paths.appsDir.resolvingSymlinksInPath().path + "/"
        guard path.hasPrefix(root), let end = path.range(of: ".app/Contents/SharedSupport/") else { return nil }
        return (String(path[path.index(path.startIndex, offsetBy: root.count)..<end.lowerBound]), app)
    }

    /// Only this one value is taken from what the process was started with.
    private static func winePrefix(of pid: pid_t) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        let name = Array("WINEPREFIX=".utf8)
        return bytes.prefix(size).split(separator: 0).first { $0.starts(with: name) }
            .map { String(decoding: $0.dropFirst(name.count), as: UTF8.self) }
    }

    /// The game to show things over: the one in front or, with the overlay open, the one behind it.
    var target: (id: String, pid: pid_t)? {
        if let game { return back.map { (game, $0.processIdentifier) } }
        return Self.gameInFront().map { ($0.id, $0.app.processIdentifier) }
    }

    /// Full-screen Wine games sit above normal floating windows. The panels stay below the
    /// overlay, so changes to them are seen while it is open.
    var levelForPanels: NSWindow.Level {
        game == nil ? .screenSaver : NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 2)
    }

    private func refreshPanels() { Monitor.shared.refreshPanel(); PinnedNotes.shared.refresh() }

    // MARK: Open and close

    func toggle() {
        if game != nil { hide() } else if enabled, let g = Self.gameInFront() { show(g.id, over: g.app) }
    }

    /// From the settings, to see it without a game.
    func preview(_ id: String) { show(id, over: nil) }

    private func show(_ id: String, over app: NSRunningApplication?) {
        let area = app.flatMap { Monitor.windowFrame(of: $0.processIdentifier) }
        let screen = area.flatMap { a in NSScreen.screens.first { $0.frame.contains(NSPoint(x: a.midX, y: a.midY)) } }
            ?? NSApp.keyWindow?.screen ?? NSScreen.main
        guard let screen else { return }
        back = app
        since = app.flatMap { Self.started($0.processIdentifier) }
        icon = NSImage.gameIcon(Paths.appsDir.appendingPathComponent(id + ".app"))
        nativeCounter = app != nil && (Monitor.shared.game == id ? Monitor.shared.native : Self.savedCounter(id))
        game = id
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = NSHostingView(rootView: OverlayView(overlay: self, monitor: .shared, fan: .shared, game: id))
        panel.setFrame(screen.frame, display: true)
        panel.alphaValue = 0
        // The game lets go of the mouse and the keyboard only when it is not the active app.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        fade(panel, to: 1)
        refreshShortcut()
        refreshPanels()
        Task {
            // macOS may ignore an app that asks from behind; asking to be opened is not ignored.
            try? await Task.sleep(for: .milliseconds(120))
            guard game == id, !NSApp.isActive else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
                Task { @MainActor in if Overlay.shared.game == id { Overlay.shared.panel?.makeKeyAndOrderFront(nil) } }
            }
        }
    }

    private static func started(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec))
    }

    func hide(returning: Bool = true) {
        guard game != nil, let panel else { return }
        if let game { NotesStore.of(game).save() }
        game = nil
        let app = back
        back = nil
        panel.orderOut(nil)
        panel.contentView = nil   // nothing keeps running behind the game
        if returning, let app, !app.isTerminated {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        refreshShortcut()
        refreshPanels()
    }

    // MARK: Counter

    /// The game's setting, as Wine's launcher reads it.
    private static func savedCounter(_ id: String) -> Bool {
        let info = NSDictionary(contentsOf: Paths.appsDir.appendingPathComponent(id + ".app/Contents/Info.plist"))
        return info?["METAL_HUD"].map { "\($0)" == "1" } ?? false
    }

    var counter: Bool { back == nil ? game.map(Self.savedCounter) ?? false : Monitor.shared.game == game && Monitor.shared.counter }

    /// Now, and the next times the game is opened too.
    func setCounter(_ on: Bool) {
        guard let game else { return }
        if back != nil {
            // Opened from the Dock: the counter starts here.
            if Monitor.shared.game != game { Monitor.shared.begin(game, counter: on) } else { Monitor.shared.setCounter(on, for: game) }
        }
        Task {
            _ = await capture(scriptProcess("tools/hud.sh", [on ? "on" : "off", "--name", game]))
            objectWillChange.send()
        }
    }

    private func fade(_ panel: NSPanel, to alpha: Double) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { panel.alphaValue = alpha; return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = alpha }
    }

    private func makePanel() -> OverlayPanel {
        let p = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the game, the menu bar and the Dock, but below menus and macOS's own dialogs.
        p.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.title = "GameBridge Overlay"
        return p
    }
}

// MARK: - Over the game

struct OverlayView: View {
    @ObservedObject var overlay: Overlay
    @ObservedObject var monitor: Monitor
    @ObservedObject var fan: FanController
    let game: String

    var body: some View {
        ZStack {
            Color.black.opacity(overlay.dim).contentShape(Rectangle())
                .onTapGesture { overlay.hide() }
                .accessibilityHidden(true)
            VStack(spacing: 16) {
                bar
                HStack(alignment: .top, spacing: 16) {
                    if overlay.showsNotes {
                        Card { NotesView(store: .of(game)) }.frame(maxWidth: 640, maxHeight: 520)
                    }
                    ViewThatFits(in: .vertical) {
                        side
                        ScrollView { side }.scrollIndicators(.never)
                    }
                    .frame(width: 490)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: overlay.showsNotes ? 1146 : 490)
            .padding(28)
        }
        .foregroundStyle(.primary)
        .environment(\.colorScheme, .dark)
    }

    private var side: some View {
        VStack(spacing: 16) {
            if overlay.showsMac {
                // Asking for the password here would leave its dialog behind the game.
                MacStatus(monitor: monitor, title: nil, controlsFan: fan.permission == .granted)
            }
            OnScreenControls(monitor: monitor, look: .shared, store: .of(game),
                             counter: Binding(get: { overlay.counter }, set: overlay.setCounter), native: overlay.nativeCounter)
        }
        .buttonStyle(WellButtonStyle()).toggleStyle(.switch)
    }

    private var bar: some View {
        HStack(spacing: 12) {
            GameIcon(image: overlay.icon, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(game).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                TimelineView(.everyMinute) { now in
                    Text(([playing(now.date), now.date.formatted(date: .omitted, time: .shortened)] as [String?])
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Button { overlay.hide() } label: {
                HStack(spacing: 8) {
                    Text(t("Volver al juego", "Back to the game"))
                    Text(overlay.shortcut.label).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(WellButtonStyle())
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5))
    }

    private func playing(_ now: Date) -> String? {
        guard let since = overlay.since else { return nil }
        let m = max(0, Int(now.timeIntervalSince(since) / 60))
        return t("Jugando ", "Playing for ") + (m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min")
    }
}

// MARK: - Settings

/// Press it, then the new combination.
struct ShortcutRecorder: View {
    @ObservedObject var overlay: Overlay
    @Binding var message: String?
    @State private var keys: Any?

    var body: some View {
        HStack(spacing: 8) {
            if overlay.shortcut != .standard, keys == nil {
                Button(t("Usar ⇧ Tab", "Use ⇧ Tab")) { overlay.shortcut = .standard; message = nil }
            }
            Button { keys == nil ? listen() : stop() } label: {
                Text(keys == nil ? overlay.shortcut.label : t("Pulsa las teclas…", "Press the keys…"))
                    .font(.system(size: 13, weight: .semibold)).frame(minWidth: 96)
            }
            .accessibilityLabel(t("Atajo: ", "Shortcut: ") + overlay.shortcut.label)
        }
        .onDisappear(perform: stop)
    }

    private func listen() {
        message = nil
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            MainActor.assumeIsolated {
                if e.type == .leftMouseDown { stop(); return }
                if e.keyCode == UInt16(kVK_Escape) { stop(); return }
                switch Shortcut.from(e) {
                case .success(let s) where overlay.canUse(s): overlay.shortcut = s; stop()
                case .success(let s): message = t("\(s.label) ya lo usa macOS u otra app.", "\(s.label) is already used by macOS or another app.")
                case .failure(.modifier): message = t("Añade ⌃, ⌥ o ⌘, o usa una tecla F.", "Add ⌃, ⌥ or ⌘, or use an F key.")
                case .failure(.reserved): message = t("macOS necesita esa combinación. Prueba otra.", "macOS needs that combination. Try another.")
                }
            }
            return e.type == .leftMouseDown ? e : nil
        }
    }

    private func stop() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }
}

struct OverlaySheet: View {
    @ObservedObject var overlay: Overlay
    let game: String
    @Binding var counter: Bool
    let close: () -> Void
    @State private var message: String?
    @State private var art: CGImage?

    init(overlay: Overlay, game: String, icon: NSImage?, counter: Binding<Bool>, close: @escaping () -> Void) {
        self.overlay = overlay
        self.game = game
        _counter = counter
        self.close = close
        _art = State(initialValue: CounterPreview.blurred(icon))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Overlay del juego", "In-game overlay")).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 20)
            ScrollView { settings.padding(.horizontal, 20) }
                // On a small screen the options scroll and the buttons stay.
                .frame(height: min(760, (NSScreen.main?.visibleFrame.height ?? 900) - 210))
            HStack {
                Button(t("Ver cómo queda", "See how it looks")) { overlay.preview(game) }.buttonStyle(WellButtonStyle())
                Text(t("Se aplica a todos los juegos.", "Applies to all games.")).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button(t("Listo", "Done"), action: close).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
        }
        .padding(.vertical, 20).frame(width: 560)
        .background(Theme.background)
        .onAppear { Monitor.shared.watch(true) }
        .onDisappear { Monitor.shared.watch(false) }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                OnScreenPreview(monitor: .shared, look: .shared, store: .of(game), counter: counter, art: art).frame(height: 220)
                Text(t("Está ampliado: en la pantalla completa ocupa menos.", "Enlarged: on the full screen it takes up less space."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            OnScreenControls(monitor: .shared, look: .shared, store: .of(game), counter: $counter)
            Card(title: t("Al abrirlo", "When it opens"),
                 footer: t("GameBridge debe estar abierto mientras juegas.", "GameBridge must be open while you play.")) {
                Row(title: t("Atajo", "Shortcut"),
                    detail: message ?? (overlay.refused ? t("La última vez no se pudo usar. Elige otro.", "It could not be used last time. Choose another.")
                        : t("Solo funciona con un juego al frente.", "It only works with a game in front."))) {
                    ShortcutRecorder(overlay: overlay, message: $message)
                }
                RowDivider()
                Row(title: t("Notas", "Notes"), detail: t("Cada juego tiene las suyas.", "Each game has its own.")) {
                    Toggle(t("Notas", "Notes"), isOn: $overlay.showsNotes).labelsHidden()
                }
                RowDivider()
                Row(title: t("Tu Mac", "Your Mac"), detail: t("Temperaturas, carga y control del ventilador.", "Temperatures, load and fan control.")) {
                    Toggle(t("Tu Mac", "Your Mac"), isOn: $overlay.showsMac).labelsHidden()
                }
                RowDivider()
                Row(title: t("Fondo", "Background"), detail: t("Cuánto se oscurece el juego detrás.", "How much the game behind is darkened.")) {
                    Segmented(title: t("Fondo", "Background"),
                              choices: [Choice(value: 0.35, label: t("Suave", "Light")), Choice(value: 0.6, label: "Normal"),
                                        Choice(value: 0.85, label: t("Oscuro", "Dark"))], selection: $overlay.dim)
                }
            }
        }
        .buttonStyle(WellButtonStyle()).toggleStyle(.switch)
    }
}

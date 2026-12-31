// GameBridge — what stays over the game while playing: the counter and the pinned notes.
// The notes have their own panel, which never takes the mouse or the keyboard; the
// controls here are the same in the overlay, over the game, and in the app.

import SwiftUI
import AppKit
import Combine

// MARK: - Pinned notes

@MainActor final class PinnedNotes: ObservableObject {
    static let shared = PinnedNotes()

    @Published var spot: Spot { didSet { save() } }
    @Published var scale: Double { didSet { save() } }
    /// How solid the background is.
    @Published var solid: Double { didSet { save() } }

    private var panel: NSPanel?
    private var shown: String?
    private var changes: AnyCancellable?
    private var timer: Timer?

    private init() {
        let d = UserDefaults.standard
        spot = d.string(forKey: "pinSpot").flatMap(Spot.init) ?? .topLeft
        scale = d.object(forKey: "pinScale") as? Double ?? 1
        solid = d.object(forKey: "pinSolid") as? Double ?? 0.72
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(spot.rawValue, forKey: "pinSpot")
        d.set(scale, forKey: "pinScale")
        d.set(solid, forKey: "pinSolid")
        // After the views have the new value, so the panel is measured with it.
        DispatchQueue.main.async { MainActor.assumeIsolated { PinnedNotes.shared.refresh() } }
    }

    var frame: NSRect? { panel.flatMap { $0.isVisible ? $0.frame : nil } }

    /// Called when another app comes to the front, when a note changes and, while there is
    /// something to show, every second: a game's window can appear late, move or resize.
    func refresh() {
        guard let (id, pid) = Overlay.shared.target else { return stop() }
        let store = NotesStore.of(id)
        if shown != id {
            shown = id
            panel?.contentView = NSHostingView(rootView: PinnedPanel(store: store, look: self))
            changes = store.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.refresh() }
        }
        guard !store.onScreen.isEmpty else { panel?.orderOut(nil); setTimer(false); return }
        setTimer(true)
        guard let area = Monitor.windowFrame(of: pid).map(Monitor.usable) else { panel?.orderOut(nil); return }
        let panel = self.panel ?? Monitor.panel(NSHostingView(rootView: PinnedPanel(store: store, look: self)))
        self.panel = panel
        guard var size = panel.contentView?.fittingSize else { return }
        size.height = min(size.height, (area.height * 0.6).rounded())
        var place = NSRect(origin: spot.origin(size, in: area), size: size)
        // Never over the counter: next to it, towards the middle of the screen.
        if let counter = Monitor.shared.counterFrame, counter.insetBy(dx: -8, dy: -8).intersects(place) {
            switch spot {
            case .bottomLeft, .bottom, .bottomRight: place.origin.y = counter.maxY + 8
            default: place.origin.y = counter.minY - 8 - size.height
            }
        }
        panel.level = Overlay.shared.levelForPanels
        if panel.frame != place { panel.setFrame(place, display: true) }
        panel.orderFrontRegardless()
    }

    private func stop() {
        panel?.orderOut(nil)
        setTimer(false)
    }

    private func setTimer(_ on: Bool) {
        if on, timer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { _ in Task { @MainActor in PinnedNotes.shared.refresh() } }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !on { timer?.invalidate(); timer = nil }
    }
}

/// As wide as its text needs, up to a limit.
private struct Hug: Layout {
    let width: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: b.origin, proposal: ProposedViewSize(width: width, height: nil))
    }
}

struct PinnedPanel: View {
    @ObservedObject var store: NotesStore
    @ObservedObject var look: PinnedNotes
    var body: some View { PinnedCards(notes: store.onScreen.map(\.text), scale: look.scale, solid: look.solid) }
}

/// The notes as they are seen over the game and in the preview.
struct PinnedCards: View {
    let notes: [String]
    let scale: Double
    let solid: Double

    var body: some View {
        // A note that is too long fades out instead of ending in the middle of a line.
        ViewThatFits(in: .vertical) {
            cards
            Color.clear.overlay(alignment: .top) { cards }.clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        }
        .environment(\.colorScheme, .dark)
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            ForEach(notes.indices, id: \.self) { i in
                Hug(width: 300 * scale) { NoteLines(text: notes[i], scale: scale) }
                    .padding(.horizontal, 12 * scale).padding(.vertical, 10 * scale)
                    .background(Color(white: 0.05).opacity(solid), in: RoundedRectangle(cornerRadius: 10 * scale, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10 * scale, style: .continuous).strokeBorder(.white.opacity(solid * 0.14), lineWidth: 1))
            }
        }
        .fixedSize()
    }
}

/// A note with its format, to be read only.
struct NoteLines: View {
    let text: String
    let scale: Double

    var body: some View {
        var lines = NoteText.lines(text)
        let blank = { (l: (kind: NoteLine, spans: [NoteSpan])) in !l.kind.isList && l.spans.allSatisfy { $0.text.allSatisfy(\.isWhitespace) } }
        while let last = lines.last, blank(last) { lines.removeLast() }
        while let first = lines.first, blank(first) { lines.removeFirst() }
        return VStack(alignment: .leading, spacing: 4 * scale) {
            ForEach(lines.indices, id: \.self) { i in row(lines[i].kind, lines[i].spans) }
        }
        .font(.system(size: 13 * scale, weight: .medium))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 1.5, y: 0.5)   // readable with no background too
    }

    private func row(_ kind: NoteLine, _ spans: [NoteSpan]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7 * scale) {
            switch kind {
            case .bullet: Text("•").foregroundStyle(.white.opacity(0.6))
            case .todo: Image(systemName: "circle").foregroundStyle(.white.opacity(0.7))
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.white.opacity(0.55))
            case .body, .heading: EmptyView()
            }
            spans.reduce(Text(spans.isEmpty ? " " : "")) { all, s in
                var piece = Text(verbatim: s.text)
                if s.bold { piece = piece.fontWeight(.heavy) }
                if s.italic { piece = piece.italic() }
                if s.strike || kind == .done { piece = piece.strikethrough() }
                return all + piece
            }
            .font(.system(size: (kind == .heading ? 15.5 : 13) * scale, weight: kind == .heading ? .bold : .regular))
            .opacity(kind == .done ? 0.6 : 1)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Controls

/// A small screen: click where it should go.
struct SpotPicker: View {
    let title: String
    @Binding var spot: Spot
    private let rows: [[Spot?]] = [[.topLeft, .top, .topRight], [.left, nil, .right], [.bottomLeft, .bottom, .bottomRight]]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { c in
                        if let s = rows[r][c] {
                            Button { spot = s } label: {
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(s == spot ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.28)))
                                    .frame(width: s == spot ? 18 : 6, height: s == spot ? 9 : 6)
                                    .frame(width: 28, height: 17).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(s.name)
                        } else { Color.clear.frame(width: 28, height: 17) }
                    }
                }
            }
        }
        .padding(3)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .accessibilityRepresentation { Picker(title, selection: $spot) { ForEach(Spot.allCases) { Text($0.name).tag($0) } } }
    }
}

/// A choice that can be on or off among others.
private struct ChipStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn, shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 11))
                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                configuration.label.font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 8).frame(height: 25)
            .background(on ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(Theme.well), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

/// The counter and the pinned notes: on or off, what, where and how big.
struct OnScreenControls: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var look: PinnedNotes
    @ObservedObject var store: NotesStore
    @Binding var counter: Bool
    /// The game was opened with macOS's own counter, which cannot be changed until it closes.
    var native = false

    private var sizes: [Choice<Double>] {
        [Choice(value: 0.85, label: t("Pequeño", "Small")), Choice(value: 1.0, label: "Normal"), Choice(value: 1.4, label: t("Grande", "Large"))]
    }

    var body: some View {
        Card(title: t("Sobre el juego", "Over the game")) {
            Row(title: t("Contador de FPS", "FPS counter"),
                detail: native ? t("Ahora se ve el de macOS. Para cambiarlo, cierra el juego y ábrelo desde GameBridge.",
                                   "macOS's own is showing. To change it, quit the game and open it from GameBridge.")
                    : counter && monitor.visible.isEmpty ? t("Elige al menos un dato.", "Choose at least one item.") : nil) {
                if !native { Toggle(t("Contador de FPS", "FPS counter"), isOn: $counter).labelsHidden() }
            }
            if counter, !native {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Metric.allCases.filter(monitor.available)) { m in
                        Toggle(m.name, isOn: Binding(get: { monitor.shown.contains(m) },
                                                     set: { if $0 { monitor.shown.insert(m) } else { monitor.shown.remove(m) } }))
                            .toggleStyle(ChipStyle())
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 4)
                place(t("Posición del contador", "Counter position"), $monitor.spot, t("Tamaño del contador", "Counter size"), $monitor.scale)
            }
            RowDivider()
            Row(title: t("Notas fijas", "Pinned notes"),
                detail: store.onScreen.isEmpty ? t("Usa la chincheta de una nota para verla siempre.", "Use a note's pin to see it at all times.")
                    : store.onScreen.map(\.title).joined(separator: ", ")) {
                if !store.onScreen.isEmpty { Button(t("Quitar", "Unpin")) { store.unpinAll() } }
            }
            if !store.onScreen.isEmpty {
                place(t("Posición de las notas", "Notes position"), $look.spot, t("Tamaño de las notas", "Notes size"), $look.scale)
                Row(title: t("Fondo", "Background")) {
                    Segmented(title: t("Fondo de las notas", "Notes background"),
                              choices: [Choice(value: 0.0, label: t("Ninguno", "None")), Choice(value: 0.4, label: t("Suave", "Light")),
                                        Choice(value: 0.72, label: "Normal")], selection: $look.solid)
                }
            }
        }
    }

    private func place(_ title: String, _ spot: Binding<Spot>, _ sizeTitle: String, _ scale: Binding<Double>) -> some View {
        Row(title: t("Posición", "Position"), detail: spot.wrappedValue.name) {
            SpotPicker(title: title, spot: spot)
            Segmented(title: sizeTitle, choices: sizes, selection: scale)
        }
    }
}

/// Both of them on a stand-in for the game's screen.
struct OnScreenPreview: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var look: PinnedNotes
    @ObservedObject var store: NotesStore
    let counter: Bool
    let art: CGImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let hasCounter = counter && !monitor.visible.isEmpty, hasNotes = !store.onScreen.isEmpty
            ZStack {
                GameBackdrop(art: art, size: g.size)
                if hasCounter, hasNotes, monitor.spot == look.spot {
                    VStack(alignment: look.spot.alignment.horizontal, spacing: 5) {
                        if look.spot.alignment.vertical == .bottom { notes(g.size); panel } else { panel; notes(g.size) }
                    }
                    .modifier(Placed(spot: look.spot))
                } else {
                    if hasCounter { panel.modifier(Placed(spot: monitor.spot)) }
                    if hasNotes { notes(g.size).modifier(Placed(spot: look.spot)) }
                }
                if !hasCounter, !hasNotes {
                    Text(t("Nada sobre el juego", "Nothing over the game")).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 1), value: [monitor.spot, look.spot])
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private struct Placed: ViewModifier {
        let spot: Spot
        func body(content: Content) -> some View {
            content.padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: spot.alignment)
        }
    }
    private var panel: some View {
        CounterPanel(metrics: monitor.visible, values: monitor.values.merging(CounterPreview.examples) { live, _ in live }, scale: monitor.scale * 0.62)
    }
    private func notes(_ size: CGSize) -> some View {
        PinnedCards(notes: store.onScreen.map(\.text), scale: look.scale * 0.62, solid: look.solid).frame(maxHeight: size.height * 0.6).fixedSize()
    }
}

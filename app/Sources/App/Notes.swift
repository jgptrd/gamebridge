// GameBridge — notes for each game: plain text files that save themselves. The same view
// is used in the app and over the game.
// They are outside the game's app, so uninstalling the game does not take them away.

import SwiftUI
import AppKit

struct Note: Identifiable, Equatable {
    let id: String
    var text: String
    var modified: Date

    /// The first line that says something, as in Apple's Notes.
    var title: String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            ?? t("Nota nueva", "New note")
    }
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
}

@MainActor final class NotesStore: ObservableObject {
    private static var stores: [String: NotesStore] = [:]
    /// One for each game, so the app and the overlay never write over each other.
    static func of(_ game: String) -> NotesStore {
        if let s = stores[game] { return s }
        let s = NotesStore(folder: root.appendingPathComponent(game, isDirectory: true))
        stores[game] = s
        return s
    }
    /// Before the app quits, whatever is still waiting to be written.
    static func saveAll() { stores.values.forEach { $0.save() } }
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GameBridge/notes", isDirectory: true)
    }

    let folder: URL
    /// Most recent first; the order only changes on opening, not while writing.
    @Published private(set) var notes: [Note] = []
    @Published var selection: String?
    @Published private(set) var problem: String?
    private var unsaved: Set<String> = []
    private var saving: Task<Void, Never>?

    init(folder: URL) { self.folder = folder; reload() }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".txt") }

    func reload() {
        save()
        guard unsaved.isEmpty else { return }   // what could not be saved stays on screen
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        notes = files.filter { $0.pathExtension == "txt" }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return Note(id: url.deletingPathExtension().lastPathComponent, text: text, modified: date ?? .distantPast)
        }
        .sorted { $0.modified > $1.modified }
        if !notes.contains(where: { $0.id == selection }) { selection = notes.first?.id }
    }

    /// There is always somewhere to write.
    func open() {
        reload()
        if notes.isEmpty { add() }
    }

    func add() {
        if let blank = notes.first(where: \.isBlank) { selection = blank.id; return }
        let note = Note(id: UUID().uuidString, text: "", modified: Date())
        notes.insert(note, at: 0)
        selection = note.id
    }

    func edit(_ id: String, _ text: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }), notes[i].text != text else { return }
        notes[i].text = text
        notes[i].modified = Date()
        unsaved.insert(id)
        saving?.cancel()
        saving = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { save() } }
    }

    func text(_ id: String) -> String { notes.first { $0.id == id }?.text ?? "" }

    /// Writes what has changed. Called a moment after each change and when a view closes.
    func save() {
        saving?.cancel(); saving = nil
        guard !unsaved.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for note in notes where unsaved.contains(note.id) {
                try Data(note.text.utf8).write(to: file(note.id), options: .atomic)
                unsaved.remove(note.id)
            }
            problem = nil
        } catch {
            problem = t("No se pudo guardar: ", "Could not save: ") + error.localizedDescription
        }
    }

    /// To the Trash, where it can still be recovered.
    func remove(_ id: String) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        save()
        if FileManager.default.fileExists(atPath: file(id).path) {
            do { try FileManager.default.trashItem(at: file(id), resultingItemURL: nil) } catch {
                problem = t("No se pudo borrar: ", "Could not delete: ") + error.localizedDescription
                return
            }
        }
        unsaved.remove(id)
        notes.remove(at: i)
        if selection == id { selection = notes.isEmpty ? nil : notes[min(i, notes.count - 1)].id }
        if notes.isEmpty { add() }
    }
}

struct NotesView: View {
    @ObservedObject var store: NotesStore
    @FocusState private var writing: Bool

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 190)
            Rectangle().fill(Theme.border).frame(width: 1)
            editor
        }
        .onAppear { store.open() }
        .task { try? await Task.sleep(for: .milliseconds(80)); writing = true }   // once the editor is there
        .onDisappear { store.save() }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                SectionTitle(t("Notas", "Notes"))
                Spacer()
                Button { store.add(); writing = true } label: { Image(systemName: "square.and.pencil") }
                    .help(t("Nota nueva", "New note")).accessibilityLabel(t("Nota nueva", "New note"))
            }
            .padding(10)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.notes) { note in
                        let on = note.id == store.selection
                        Button { store.selection = note.id; writing = true } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title).font(.system(size: 12, weight: on ? .semibold : .medium)).lineLimit(1)
                                Text(note.modified, format: .dateTime.day().month().hour().minute())
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(on ? Theme.well : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .buttonStyle(WellButtonStyle())
    }

    @ViewBuilder private var editor: some View {
        if let note = store.notes.first(where: { $0.id == store.selection }) {
            VStack(spacing: 0) {
                // Read from the store each time: a copy taken here would be old for the next key.
                TextEditor(text: Binding(get: { store.text(note.id) }, set: { store.edit(note.id, $0) }))
                    .font(.system(size: 14)).lineSpacing(3)
                    .scrollContentBackground(.hidden).scrollIndicators(.never)
                    .focused($writing)
                    .overlay(alignment: .topLeading) {
                        if note.text.isEmpty {
                            Text(t("Misiones, códigos, builds…", "Quests, codes, builds…"))
                                .font(.system(size: 14)).foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
                        }
                    }
                    .id(note.id)   // each note with its own undo history
                    .padding(12)
                HStack {
                    Text(store.problem ?? t("Se guarda sola", "Saves itself"))
                        .font(.system(size: 11)).foregroundStyle(store.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.critical))
                        .lineLimit(2)
                    Spacer()
                    Button(t("A la Papelera", "Move to Trash"), role: .destructive) { store.remove(note.id); writing = true }
                        .disabled(note.isBlank && store.notes.count == 1)
                }
                .buttonStyle(WellButtonStyle())
                .padding(10)
            }
        } else { Color.clear }
    }
}

/// The notes from the app, without the game.
struct NotesSheet: View {
    let game: String
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Notas de \(game)", "\(game) notes")).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Card { NotesView(store: .of(game)).frame(height: 360) }
            HStack {
                Spacer()
                Button(t("Listo", "Done"), action: close).buttonStyle(.borderedProminent).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 680)
        .background(Theme.background)
    }
}

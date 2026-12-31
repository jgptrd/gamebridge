// GameBridge — formatted notes. On disk they are plain text with Markdown's marks
// (**bold**, *italic*, ~~strike~~, # title, - list, - [ ] to do), so any app can read
// them; the editor shows the format and never the marks.

import SwiftUI
import AppKit

// MARK: - Text on disk

enum NoteLine: Equatable {
    case body, heading, bullet, todo, done

    /// What the line starts with inside the editor.
    var marker: String {
        switch self {
        case .body, .heading: return ""
        case .bullet: return "•\t"
        case .todo: return "○\t"
        case .done: return "✓\t"
        }
    }
    fileprivate var prefix: String {
        switch self {
        case .body: return ""
        case .heading: return "# "
        case .bullet: return "- "
        case .todo: return "- [ ] "
        case .done: return "- [x] "
        }
    }
    var isList: Bool { !marker.isEmpty }
}

struct NoteSpan: Equatable {
    var text: String
    var bold = false, italic = false, strike = false
    func sameStyle(_ o: NoteSpan) -> Bool { bold == o.bold && italic == o.italic && strike == o.strike }
}

enum NoteText {
    private static let special: Set<Character> = ["\\", "*", "~", "#", "-", "["]

    static func parse(_ line: String) -> (kind: NoteLine, spans: [NoteSpan]) {
        for (prefix, kind) in [("- [ ] ", NoteLine.todo), ("- [x] ", .done), ("- [X] ", .done), ("- ", .bullet), ("# ", .heading)] {
            if line.hasPrefix(prefix) { return (kind, spans(line.dropFirst(prefix.count))) }
            // Other apps remove the space at the end of an empty item.
            if kind != .bullet, kind != .heading, line == prefix.dropLast() { return (kind, []) }
        }
        return (.body, spans(line[...]))
    }

    private enum Token: Equatable { case char(Character), bold, italic, strike }

    private static func spans(_ s: Substring) -> [NoteSpan] {
        var tokens: [Token] = [], i = s.startIndex
        func next(_ n: Int) -> Character? { s.index(i, offsetBy: n, limitedBy: s.endIndex).flatMap { $0 < s.endIndex ? s[$0] : nil } }
        while i < s.endIndex {
            let c = s[i]
            if c == "\\", let n = next(1), special.contains(n) { tokens.append(.char(n)); i = s.index(i, offsetBy: 2) }
            else if c == "*", next(1) == "*" { tokens.append(.bold); i = s.index(i, offsetBy: 2) }
            else if c == "*" { tokens.append(.italic); i = s.index(after: i) }
            else if c == "~", next(1) == "~" { tokens.append(.strike); i = s.index(i, offsetBy: 2) }
            else { tokens.append(.char(c)); i = s.index(after: i) }
        }
        // A mark that nothing closes is just text.
        for (mark, text) in [(Token.bold, "**"), (.italic, "*"), (.strike, "~~")] where tokens.filter({ $0 == mark }).count % 2 == 1 {
            let at = tokens.lastIndex(of: mark)!
            tokens.replaceSubrange(at...at, with: text.map(Token.char))
        }
        var out: [NoteSpan] = [], now = NoteSpan(text: "")
        for token in tokens {
            switch token {
            case .bold: now.bold.toggle()
            case .italic: now.italic.toggle()
            case .strike: now.strike.toggle()
            case .char(let c):
                if let last = out.last, last.sameStyle(now) { out[out.count - 1].text.append(c) } else {
                    var span = now; span.text = String(c); out.append(span)
                }
            }
        }
        return out
    }

    static func line(_ kind: NoteLine, _ spans: [NoteSpan]) -> String {
        var out = "", now = NoteSpan(text: "")
        func change(to s: NoteSpan) {
            if s.bold != now.bold { out += "**" }
            if s.italic != now.italic { out += "*" }
            if s.strike != now.strike { out += "~~" }
            now = s
        }
        for span in spans where !span.text.isEmpty {
            change(to: span)
            let letters = Array(span.text)
            for (i, c) in letters.enumerated() {
                // "#" and "-" only mean something at the start of a line, and "[" at the start of a list's.
                let first = out.isEmpty && (kind == .body ? c == "#" || c == "-" : kind == .bullet && c == "[")
                // A backslash is only doubled where it would be read as part of a mark, so paths stay readable.
                let slash = c == "\\" && (i + 1 == letters.count || special.contains(letters[i + 1]))
                if slash || c == "*" || c == "~" || first { out.append("\\") }
                out.append(c)
            }
        }
        change(to: NoteSpan(text: ""))
        return kind.prefix + out
    }

    static func lines(_ text: String) -> [(kind: NoteLine, spans: [NoteSpan])] {
        text.components(separatedBy: "\n").map(parse)
    }
    /// The words alone, for titles and to know if there is anything written.
    static func plain(_ text: String) -> [String] { lines(text).map { $0.spans.map(\.text).joined() } }
}

// MARK: - Text in the editor

extension NSAttributedString.Key {
    static let noteBold = NSAttributedString.Key("gbBold")
    static let noteItalic = NSAttributedString.Key("gbItalic")
    static let noteStrike = NSAttributedString.Key("gbStrike")
    static let noteHeading = NSAttributedString.Key("gbHeading")
}

/// Colors and fonts always come from the marks above, so nothing pasted brings its own.
enum NoteStyle {
    static let indent: CGFloat = 24
    private static let marks: [NSAttributedString.Key] = [.noteBold, .noteItalic, .noteStrike, .noteHeading]

    static func font(heading: Bool, bold: Bool, italic: Bool) -> NSFont {
        let base = NSFont.systemFont(ofSize: heading ? 18 : 14, weight: heading || bold ? .bold : .regular)
        return italic ? NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(.italic)), size: 0) ?? base : base
    }

    static func attributed(_ markdown: String) -> NSMutableAttributedString {
        let out = NSMutableAttributedString(), lines = NoteText.lines(markdown)
        for (i, line) in lines.enumerated() {
            let start = out.length
            out.append(NSAttributedString(string: line.kind.marker))
            for s in line.spans {
                var a: [NSAttributedString.Key: Any] = [:]
                if s.bold { a[.noteBold] = true }
                if s.italic { a[.noteItalic] = true }
                if s.strike { a[.noteStrike] = true }
                out.append(NSAttributedString(string: s.text, attributes: a))
            }
            if i < lines.count - 1 { out.append(NSAttributedString(string: "\n")) }
            if line.kind == .heading { out.addAttribute(.noteHeading, value: true, range: NSRange(location: start, length: out.length - start)) }
        }
        apply(to: out, in: NSRange(location: 0, length: out.length))
        return out
    }

    static func kind(_ s: NSAttributedString, _ paragraph: NSRange) -> NoteLine {
        guard paragraph.length > 0 else { return .body }
        if paragraph.length > 1 {
            let start = (s.string as NSString).substring(with: NSRange(location: paragraph.location, length: 2))
            for k in [NoteLine.bullet, .todo, .done] where start == k.marker { return k }
        }
        return s.attribute(.noteHeading, at: paragraph.location, effectiveRange: nil) == nil ? .body : .heading
    }

    /// The paragraph without what ends it.
    static func content(_ s: NSString, _ paragraph: NSRange) -> NSRange {
        var r = paragraph
        while r.length > 0, let u = UnicodeScalar(s.character(at: r.location + r.length - 1)), CharacterSet.newlines.contains(u) { r.length -= 1 }
        return r
    }

    static func markdown(_ s: NSAttributedString) -> String {
        let text = s.string as NSString
        var out: [String] = [], at = 0
        while true {
            let end = text.range(of: "\n", range: NSRange(location: at, length: text.length - at))
            let stop = end.location == NSNotFound ? text.length : end.location
            let p = NSRange(location: at, length: min(text.length, stop + 1) - at), k = kind(s, p), skip = k.marker.utf16.count
            var spans: [NoteSpan] = []
            s.enumerateAttributes(in: NSRange(location: at + skip, length: stop - at - skip)) { a, r, _ in
                let span = NoteSpan(text: text.substring(with: r), bold: a[.noteBold] != nil, italic: a[.noteItalic] != nil, strike: a[.noteStrike] != nil)
                if let last = spans.last, last.sameStyle(span) { spans[spans.count - 1].text += span.text } else { spans.append(span) }
            }
            out.append(NoteText.line(k, spans))
            if end.location == NSNotFound { return out.joined(separator: "\n") }
            at = stop + 1
        }
    }

    static func apply(to s: NSMutableAttributedString, in range: NSRange) {
        let text = s.string as NSString
        var at = text.paragraphRange(for: range).location
        let stop = min(text.length, NSMaxRange(range))
        s.beginEditing()
        while at < text.length, at <= stop {
            let p = text.paragraphRange(for: NSRange(location: at, length: 0)), k = kind(s, p)
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            if k == .heading { style.paragraphSpacing = 3 }
            if k.isList {
                style.headIndent = indent
                style.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
            }
            s.enumerateAttributes(in: p) { old, r, _ in
                var a = old.filter { marks.contains($0.key) }
                a[.font] = font(heading: k == .heading, bold: old[.noteBold] != nil, italic: old[.noteItalic] != nil)
                a[.foregroundColor] = k == .done ? NSColor.secondaryLabelColor : NSColor.labelColor
                if old[.noteStrike] != nil || k == .done { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                a[.paragraphStyle] = style
                s.setAttributes(a, range: r)
            }
            if k.isList {
                // The circles are drawn by the view; this keeps their place.
                s.setAttributes([.font: font(heading: false, bold: false, italic: false), .paragraphStyle: style,
                                 .foregroundColor: k == .bullet ? NSColor.secondaryLabelColor : NSColor.clear],
                                range: NSRange(location: p.location, length: 2))
            }
            at = NSMaxRange(p)
        }
        s.endEditing()
    }
}

// MARK: - Text view

final class NoteTextView: NSTextView {
    var formatChanged: () -> Void = {}
    private static let ownType = NSPasteboard.PasteboardType("com.jgptrd.gamebridge.note")
    private var text: NSString { string as NSString }
    /// What has changed since the last time it was styled; nil means all of it.
    private var changed: NSRange?
    private var changes = 0

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        let ok = super.shouldChangeText(inRanges: ranges, replacementStrings: strings)
        guard ok else { return ok }
        changes += ranges.count
        changed = ranges.first.map { NSRange(location: $0.rangeValue.location, length: strings?.first?.utf16.count ?? $0.rangeValue.length) }
        return ok
    }

    func restyle() {
        guard let s = textStorage else { return }
        let all = NSRange(location: 0, length: s.length)
        let part = changes == 1 ? changed.map { NSIntersectionRange($0, all) } : nil
        // An empty result can be the place where something was deleted.
        NoteStyle.apply(to: s, in: part.map { $0.length > 0 ? $0 : NSRange(location: min(changed!.location, s.length), length: 0) } ?? all)
        changed = nil; changes = 0
        needsDisplay = true
    }

    static func make() -> (NSScrollView, NoteTextView) {
        let storage = NSTextStorage(), layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let v = NoteTextView(frame: .zero, textContainer: container)
        v.isVerticallyResizable = true
        v.autoresizingMask = .width
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.drawsBackground = false
        v.allowsUndo = true
        v.isRichText = true
        v.importsGraphics = false
        v.usesFontPanel = false
        v.usesRuler = false
        // Codes and key names must stay as they are written.
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isAutomaticLinkDetectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.setAccessibilityLabel(t("Texto de la nota", "Note text"))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = v
        return (scroll, v)
    }

    func load(_ markdown: String) {
        textStorage?.setAttributedString(NoteStyle.attributed(markdown))
        setSelectedRange(NSRange(location: text.length, length: 0))
        typingAttributes = plainTyping
    }

    private var plainTyping: [NSAttributedString.Key: Any] {
        [.font: NoteStyle.font(heading: false, bold: false, italic: false), .foregroundColor: NSColor.labelColor]
    }

    // MARK: What is under the cursor

    private func paragraph(_ at: Int) -> NSRange { text.paragraphRange(for: NSRange(location: min(at, text.length), length: 0)) }

    var kind: NoteLine {
        let p = paragraph(selectedRange().location)
        if p.length == 0 { return typingAttributes[.noteHeading] == nil ? .body : .heading }
        return NoteStyle.kind(textStorage!, p)
    }
    func has(_ key: NSAttributedString.Key) -> Bool {
        let s = selectedRange()
        return s.length == 0 ? typingAttributes[key] != nil : textStorage!.attribute(key, at: firstLetter(s), effectiveRange: nil) != nil
    }
    /// A selection may begin on a list's circle, which has no format.
    private func firstLetter(_ s: NSRange) -> Int {
        let p = paragraph(s.location), start = p.location + NoteStyle.kind(textStorage!, p).marker.utf16.count
        return min(max(s.location, start), NSMaxRange(s) - 1)
    }

    // MARK: Changes, all of them undoable

    private func replace(_ r: NSRange, with new: NSAttributedString, select: NSRange) {
        breakUndoCoalescing()
        guard shouldChangeText(in: r, replacementString: new.string) else { return }
        textStorage!.replaceCharacters(in: r, with: new)
        didChangeText()
        setSelectedRange(select)
        breakUndoCoalescing()
        formatChanged()
    }

    func toggle(_ key: NSAttributedString.Key) {
        let s = selectedRange(), on = !has(key)
        if s.length == 0 {
            typingAttributes[key] = on ? true : nil
        } else {
            breakUndoCoalescing()
            guard shouldChangeText(in: s, replacementString: nil) else { return }
            if on { textStorage!.addAttribute(key, value: true, range: s) } else { textStorage!.removeAttribute(key, range: s) }
            didChangeText()
            breakUndoCoalescing()
        }
        formatChanged()
    }

    /// Every selected line becomes this, or normal text if they already were.
    func toggle(_ wanted: NoteLine) {
        let sel = selectedRange(), whole = text.paragraphRange(for: sel), storage = textStorage!
        var lines: [(NSRange, NoteLine)] = [], at = whole.location
        repeat {
            let p = paragraph(at)
            lines.append((p, NoteStyle.kind(storage, p)))
            at = NSMaxRange(p)
        } while at < NSMaxRange(whole)
        if lines.count > 1 { lines = lines.filter { NoteStyle.content(text, $0.0).length > 0 } }
        guard !lines.isEmpty else { return }
        let same = { (k: NoteLine) in k == wanted || (wanted == .todo && k == .done) }
        if whole.length == 0, wanted == .heading {   // an empty last line has no text to carry it
            typingAttributes[.noteHeading] = kind == .heading ? nil : true
            typingAttributes[.font] = NoteStyle.font(heading: typingAttributes[.noteHeading] != nil, bold: false, italic: false)
            return formatChanged()
        }
        let target = lines.allSatisfy { same($0.1) } ? NoteLine.body : wanted
        let new = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: whole))
        var shift = 0
        for (p, k) in lines.reversed() where !(target != .body && same(k)) {
            let here = p.location - whole.location, old = k.marker.utf16.count, marker = target.marker
            new.removeAttribute(.noteHeading, range: NSRange(location: here, length: p.length))
            if target == .heading { new.addAttribute(.noteHeading, value: true, range: NSRange(location: here, length: p.length)) }
            new.replaceCharacters(in: NSRange(location: here, length: old), with: NSAttributedString(string: marker))
            shift += marker.utf16.count - old
        }
        if lines.count == 1 {
            let start = whole.location + (target == .body ? "" : same(lines[0].1) ? lines[0].1.marker : target.marker).utf16.count
            replace(whole, with: new, select: NSRange(location: max(start, sel.location + shift), length: sel.length))
        } else {
            replace(whole, with: new, select: NoteStyle.content(new.string as NSString, NSRange(location: 0, length: new.length)).moved(whole.location))
        }
    }

    private func setMarker(_ p: NSRange, _ k: NoteLine) {
        replace(NSRange(location: p.location, length: 2), with: NSAttributedString(string: k.marker), select: selectedRange())
    }

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange(), p = paragraph(sel.location), k = NoteStyle.kind(textStorage!, p)
        if k.isList, sel.location >= p.location + 2 {
            if NoteStyle.content(text, p).length == 2, sel.length == 0 { return toggle(k == .done ? .todo : k) }   // an empty item ends the list
            let next = k == .bullet ? k : NoteLine.todo
            return replace(sel, with: NSAttributedString(string: "\n" + next.marker), select: NSRange(location: sel.location + 3, length: 0))
        }
        super.insertNewline(sender)
        // What follows a title is normal text.
        if k == .heading || typingAttributes[.noteHeading] != nil {
            let new = paragraph(selectedRange().location)
            if NoteStyle.content(text, new).length == 0 {
                textStorage!.removeAttribute(.noteHeading, range: new)
                NoteStyle.apply(to: textStorage!, in: new)
                typingAttributes = plainTyping
                didChangeText()
            }
        }
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange(), p = paragraph(sel.location), k = NoteStyle.kind(textStorage!, p)
        if sel.length == 0, k.isList, sel.location == p.location + 2 { return toggle(k == .done ? .todo : k) }
        super.deleteBackward(sender)
    }

    /// Joining a list line to the one above leaves its circle behind.
    override func deleteForward(_ sender: Any?) {
        let sel = selectedRange(), p = paragraph(sel.location), next = NSMaxRange(p)
        if sel.length == 0, NSMaxRange(NoteStyle.content(text, p)) == sel.location, next > sel.location, next < text.length,
           NoteStyle.kind(textStorage!, paragraph(next)).isList {
            return replace(NSRange(location: sel.location, length: next + 2 - sel.location), with: NSAttributedString(), select: sel)
        }
        super.deleteForward(sender)
    }

    /// "- " and "[] " at the start of a line begin a list, as in other notes apps.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        guard string as? String == " ", !hasMarkedText() else { return }
        let at = selectedRange().location, p = paragraph(at)
        guard NoteStyle.kind(textStorage!, p) == .body else { return }
        let start = NSRange(location: p.location, length: at - p.location)
        let kinds: [String: NoteLine] = ["- ": .bullet, "* ": .bullet, "[] ": .todo, "[ ] ": .todo]
        guard let k = kinds[text.substring(with: start)] else { return }
        replace(start, with: NSAttributedString(string: k.marker), select: NSRange(location: p.location + 2, length: 0))
    }

    override func paste(_ sender: Any?) {
        let board = NSPasteboard.general
        if let own = board.string(forType: Self.ownType) {
            var new = NoteStyle.attributed(own)
            let sel = selectedRange(), p = paragraph(sel.location)
            // A list pasted inside a line leaves its first circle out.
            let k = NoteStyle.kind(new, (new.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
            if k.isList, sel.location != p.location || NoteStyle.kind(textStorage!, p).isList {
                new = NSMutableAttributedString(attributedString: new.attributedSubstring(from: NSRange(location: 2, length: new.length - 2)))
            }
            replace(sel, with: new, select: NSRange(location: sel.location + new.length, length: 0))
        } else if let s = board.string(forType: .string) {
            let clean = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            insertText(clean, replacementRange: selectedRange())
        }
    }
    override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
    override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0 else { return }
        let piece = textStorage!.attributedSubstring(from: sel), board = NSPasteboard.general
        board.clearContents()
        board.setString(piece.string.replacingOccurrences(of: "\t", with: " "), forType: .string)
        board.setString(NoteStyle.markdown(piece), forType: Self.ownType)
    }
    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        copy(sender)
        insertText("", replacementRange: selectedRange())
    }
    /// Dropped text comes in without the format of the app it is from.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: Keys and mouse

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: e) }
        let f = e.modifierFlags.intersection([.command, .shift, .option, .control]), key = e.charactersIgnoringModifiers?.lowercased()
        switch (f, key) {
        case (.command, "b"): toggle(.noteBold)
        case (.command, "i"): toggle(.noteItalic)
        case ([.command, .shift], "x"): toggle(.noteStrike)
        case ([.command, .shift], "h"): toggle(.heading)
        case ([.command, .shift], "l"): toggle(.todo)
        default: return super.performKeyEquivalent(with: e)
        }
        return true
    }

    /// Esc is for closing the overlay or the window, not for suggesting words.
    override func cancelOperation(_ sender: Any?) { nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender) }
    override func complete(_ sender: Any?) { cancelOperation(sender) }

    override func mouseDown(with e: NSEvent) {
        let point = convert(e.locationInWindow, from: nil)
        if let p = todo(at: point) { setMarker(p, NoteStyle.kind(textStorage!, p) == .done ? .todo : .done) } else { super.mouseDown(with: e) }
    }

    /// The to-do whose circle is at that point.
    func todo(at point: NSPoint) -> NSRange? {
        circles().first { $0.box.insetBy(dx: -5, dy: -4).contains(point) }?.paragraph
    }

    private func circles() -> [(paragraph: NSRange, box: NSRect, done: Bool)] {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return [] }
        let origin = textContainerOrigin
        let seen = layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container),
                                         actualGlyphRange: nil)
        var out: [(NSRange, NSRect, Bool)] = [], at = paragraph(seen.location).location
        while at < storage.length, at <= NSMaxRange(seen) {
            let p = paragraph(at), k = NoteStyle.kind(storage, p)
            if k == .todo || k == .done {
                let line = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: p.location), effectiveRange: nil)
                out.append((p, NSRect(x: origin.x, y: origin.y + line.minY + 1, width: 16, height: 16), k == .done))
            }
            at = NSMaxRange(p)
        }
        return out
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        for c in circles() where c.box.intersects(rect) {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
                .applying(.init(paletteColors: c.done ? [.white, .controlAccentColor] : [.secondaryLabelColor]))
            guard let image = NSImage(systemSymbolName: c.done ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { continue }
            let s = image.size
            image.draw(in: NSRect(x: c.box.midX - s.width / 2, y: c.box.midY - s.height / 2, width: s.width, height: s.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in self.map { _ = $0.window?.makeFirstResponder($0) } }
    }
}

private extension NSRange { func moved(_ by: Int) -> NSRange { NSRange(location: location + by, length: length) } }

// MARK: - In SwiftUI

/// Joins the buttons with the text that is being written.
@MainActor final class NoteFormat: ObservableObject {
    struct State: Equatable { var bold = false, italic = false, strike = false, kind = NoteLine.body }
    @Published private(set) var state = State()
    weak var view: NoteTextView?

    func refresh() {
        guard let v = view else { return }
        let now = State(bold: v.has(.noteBold), italic: v.has(.noteItalic), strike: v.has(.noteStrike), kind: v.kind)
        if now != state { state = now }
    }
    func toggle(_ key: NSAttributedString.Key) { view?.toggle(key); focus() }
    func toggle(_ kind: NoteLine) { view?.toggle(kind); focus() }
    func focus() { view.map { _ = $0.window?.makeFirstResponder($0) } }
}

struct NoteEditor: NSViewRepresentable {
    @ObservedObject var store: NotesStore
    let id: String
    let format: NoteFormat

    func makeCoordinator() -> Coordinator { Coordinator(store: store, id: id, format: format) }

    func makeNSView(context: Context) -> NSScrollView {
        let (scroll, view) = NoteTextView.make(), c = context.coordinator
        c.written = store.text(id)
        view.load(c.written)
        view.delegate = c
        view.formatChanged = { [weak format] in format?.refresh() }
        format.view = view
        DispatchQueue.main.async { format.refresh() }
        return scroll
    }

    /// Only when something else changed the note, such as its other view.
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator, now = store.text(id)
        guard now != c.written, let view = scroll.documentView as? NoteTextView, !view.hasMarkedText() else { return }
        c.written = now
        c.undo.removeAllActions()
        view.load(now)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let store: NotesStore, id: String, format: NoteFormat
        let undo = UndoManager()   // each note has its own
        var written = ""
        init(store: NotesStore, id: String, format: NoteFormat) { self.store = store; self.id = id; self.format = format }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ n: Notification) {
            // While an accent is being composed the text is not final.
            guard let view = n.object as? NoteTextView, let s = view.textStorage, !view.hasMarkedText() else { return }
            view.restyle()
            written = NoteStyle.markdown(s)
            store.edit(id, written)
        }
        func textViewDidChangeSelection(_ n: Notification) { format.refresh() }

        /// The circle of a list line is one piece: the cursor never goes before or inside it.
        func textView(_ view: NSTextView, willChangeSelectionFromCharacterRange old: NSRange, toCharacterRange new: NSRange) -> NSRange {
            guard let s = view.textStorage, s.length > 0 else { return new }
            let text = s.string as NSString
            func line(_ at: Int) -> (start: Int, inside: Bool) {
                let p = text.paragraphRange(for: NSRange(location: min(at, text.length), length: 0))
                return (p.location, NoteStyle.kind(s, p).isList && at < p.location + 2)
            }
            let a = line(new.location)
            if new.length == 0 {
                guard a.inside else { return new }
                if old.length == 0, old.location == a.start + 2, new.location == a.start + 1 { return NSRange(location: max(a.start - 1, a.start == 0 ? 2 : 0), length: 0) }
                return NSRange(location: a.start + 2, length: 0)
            }
            // Undoing a tick selects the circle, and the next key would replace it.
            if a.inside, NSMaxRange(new) <= a.start + 2 { return NSRange(location: a.start + 2, length: 0) }
            var from = new.location, to = NSMaxRange(new)
            if a.inside { from = a.start }
            let b = line(to)
            if b.inside, to > b.start || from != a.start { to = b.start + 2 }
            return NSRange(location: from, length: to - from)
        }
    }
}

import AppKit
import SwiftUI

/// Referência ao editor para os botões da barra de formatação.
final class NotesEditorProxy {
    weak var textView: NotesTextView?
}

/// Editor de anotações em Markdown com atalhos de lista:
/// - Tab / Shift+Tab: aumenta / diminui o recuo da linha (ou das linhas selecionadas)
/// - Enter numa linha de lista continua a lista; Enter num item vazio encerra a lista
/// - ⌘B negrito, ⌘L bullet, ⌘⇧L checkbox, ⌘1/⌘2 títulos (pela barra ou atalho)
final class NotesTextView: NSTextView {
    private static let listPrefix = try! NSRegularExpression(pattern: "^(\\t*)(- \\[[ xX]\\] |[-*] |(\\d+)\\. )?")

    // MARK: Linhas da seleção

    private var selectedLinesRange: NSRange {
        (string as NSString).lineRange(for: selectedRange())
    }

    private func replaceLines(_ transform: (String) -> String) {
        let ns = string as NSString
        let range = selectedLinesRange
        let original = ns.substring(with: range)
        let endsWithNewline = original.hasSuffix("\n")
        var lines = original.components(separatedBy: "\n")
        if endsWithNewline { lines.removeLast() }
        let newText = lines.map(transform).joined(separator: "\n") + (endsWithNewline ? "\n" : "")
        guard shouldChangeText(in: range, replacementString: newText) else { return }
        replaceCharacters(in: range, with: newText)
        didChangeText()
        setSelectedRange(NSRange(location: range.location, length: (newText as NSString).length - (endsWithNewline ? 1 : 0)))
    }

    private func currentLine() -> (range: NSRange, text: String) {
        let ns = string as NSString
        let caret = selectedRange().location
        let range = ns.lineRange(for: NSRange(location: caret, length: 0))
        var text = ns.substring(with: range)
        if text.hasSuffix("\n") { text.removeLast() }
        return (range, text)
    }

    // MARK: Recuo

    func indent() {
        replaceLines { line in
            line.isEmpty ? "\t- " : "\t" + line
        }
    }

    func outdent() {
        replaceLines { line in
            line.hasPrefix("\t") ? String(line.dropFirst()) : line.hasPrefix("    ") ? String(line.dropFirst(4)) : line
        }
    }

    override func insertTab(_ sender: Any?) {
        // Com o cursor no meio de um texto comum, Tab insere tabulação normal.
        let (_, text) = currentLine()
        let isList = text.trimmingCharacters(in: .whitespaces).hasPrefix("- ")
            || text.trimmingCharacters(in: .whitespaces).hasPrefix("* ")
        if selectedRange().length > 0 || isList || text.isEmpty {
            indent()
        } else {
            super.insertTab(sender)
        }
    }

    override func insertBacktab(_ sender: Any?) { outdent() }

    // MARK: Listas

    override func insertNewline(_ sender: Any?) {
        let (range, text) = currentLine()
        let ns = text as NSString
        guard let m = Self.listPrefix.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.range(at: 2).location != NSNotFound else {
            // Mantém o recuo mesmo fora de lista
            let tabs = Self.leadingTabs(text)
            super.insertNewline(sender)
            if !tabs.isEmpty { insertText(tabs, replacementRange: selectedRange()) }
            return
        }
        let indentation = ns.substring(with: m.range(at: 1))
        var marker = ns.substring(with: m.range(at: 2))
        let content = ns.substring(from: m.range.location + m.range.length)

        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            // Item vazio: encerra a lista (ou sobe um nível)
            let replacement = indentation.isEmpty ? "" : String(indentation.dropFirst()) + marker
            let lineContentRange = NSRange(location: range.location, length: ns.length)
            insertText(replacement, replacementRange: lineContentRange)
            return
        }
        if m.range(at: 3).location != NSNotFound, let n = Int(ns.substring(with: m.range(at: 3))) {
            marker = "\(n + 1). "
        } else if marker.hasPrefix("- [") {
            marker = "- [ ] "
        }
        insertText("\n" + indentation + marker, replacementRange: selectedRange())
    }

    private static func leadingTabs(_ text: String) -> String {
        String(text.prefix { $0 == "\t" })
    }

    // MARK: Formatação

    func toggleBullet() {
        replaceLines { line in
            let tabs = String(line.prefix { $0 == "\t" })
            let rest = String(line.dropFirst(tabs.count))
            if rest.hasPrefix("- [ ] ") || rest.hasPrefix("- [x] ") { return tabs + "- " + rest.dropFirst(6) }
            if rest.hasPrefix("- ") { return tabs + rest.dropFirst(2) }
            return tabs + "- " + rest
        }
    }

    func toggleCheckbox() {
        replaceLines { line in
            let tabs = String(line.prefix { $0 == "\t" })
            var rest = String(line.dropFirst(tabs.count))
            if rest.hasPrefix("- [ ] ") { return tabs + "- [x] " + rest.dropFirst(6) }
            if rest.hasPrefix("- [x] ") { return tabs + "- " + rest.dropFirst(6) }
            if rest.hasPrefix("- ") { rest = String(rest.dropFirst(2)) }
            return tabs + "- [ ] " + rest
        }
    }

    func toggleHeading(level: Int) {
        let hashes = String(repeating: "#", count: level) + " "
        replaceLines { line in
            var rest = line
            while rest.hasPrefix("#") { rest.removeFirst() }
            rest = rest.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix(hashes) ? rest : hashes + rest
        }
    }

    func wrapSelection(_ marker: String) {
        let range = selectedRange()
        let ns = string as NSString
        let selected = ns.substring(with: range)
        if selected.hasPrefix(marker), selected.hasSuffix(marker), selected.count >= marker.count * 2 {
            let inner = String(selected.dropFirst(marker.count).dropLast(marker.count))
            insertText(inner, replacementRange: range)
            setSelectedRange(NSRange(location: range.location, length: (inner as NSString).length))
        } else {
            insertText(marker + selected + marker, replacementRange: range)
            if range.length == 0 {
                setSelectedRange(NSRange(location: range.location + (marker as NSString).length, length: 0))
            } else {
                setSelectedRange(NSRange(location: range.location, length: (selected as NSString).length + 2 * (marker as NSString).length))
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.contains(.command),
              let key = event.charactersIgnoringModifiers?.lowercased() else {
            return super.performKeyEquivalent(with: event)
        }
        let shift = event.modifierFlags.contains(.shift)
        switch (key, shift) {
        case ("b", false): wrapSelection("**"); return true
        case ("i", false): wrapSelection("*"); return true
        case ("l", false): toggleBullet(); return true
        case ("l", true): toggleCheckbox(); return true
        case ("1", false): toggleHeading(level: 2); return true
        case ("2", false): toggleHeading(level: 3); return true
        case ("]", false): indent(); return true
        case ("[", false): outdent(); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}

struct NotesEditor: NSViewRepresentable {
    @Binding var text: String
    let proxy: NotesEditorProxy
    var isEditable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let tv = NotesTextView(frame: .zero)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .systemFont(ofSize: 14)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.drawsBackground = false
        tv.string = text
        tv.delegate = context.coordinator

        // Tab com largura de ~4 espaços
        let style = NSMutableParagraphStyle()
        style.defaultTabInterval = 22
        style.tabStops = []
        style.lineSpacing = 2
        tv.defaultParagraphStyle = style
        tv.typingAttributes[.paragraphStyle] = style

        scroll.documentView = tv
        proxy.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NotesTextView else { return }
        context.coordinator.parent = self
        if tv.string != text { tv.string = text }
        tv.isEditable = isEditable
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NotesEditor
        init(_ parent: NotesEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

struct NotesFormatBar: View {
    let proxy: NotesEditorProxy

    var body: some View {
        HStack(spacing: 2) {
            button("list.bullet", "Bullet (⌘L)") { proxy.textView?.toggleBullet() }
            button("checklist", "Checkbox (⌘⇧L)") { proxy.textView?.toggleCheckbox() }
            button("decrease.indent", "Diminuir recuo (Shift+Tab)") { proxy.textView?.outdent() }
            button("increase.indent", "Aumentar recuo (Tab)") { proxy.textView?.indent() }
            Divider().frame(height: 16).padding(.horizontal, 4)
            button("bold", "Negrito (⌘B)") { proxy.textView?.wrapSelection("**") }
            button("italic", "Itálico (⌘I)") { proxy.textView?.wrapSelection("*") }
            button("textformat.size.larger", "Título (⌘1)") { proxy.textView?.toggleHeading(level: 2) }
            button("textformat.size", "Subtítulo (⌘2)") { proxy.textView?.toggleHeading(level: 3) }
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private func button(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 24, height: 20) }
            .help(help)
    }
}

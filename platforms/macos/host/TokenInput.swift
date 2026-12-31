// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The `<token-field>` (design 0010 mac-controls 3.10, step MC-S11): an NSTokenField whose
// tokens are the field's `value`, one a line. Return and a comma turn the typed text into a
// token. The app hears the whole list (`change`) when the tokens change, not while a token is
// still typed.

import AppKit

/// A token as AppKit holds it. Text that is typed and is no token yet stays a String.
final class TokenText: NSObject {
    let text: String
    init(_ text: String) { self.text = text }
}

final class TokenInput: NSTokenField {
    /// The tokens that the app has: written by it, or told to it.
    private(set) var reported: [String] = []
    /// While true, the delegate answers plain Strings, so that `objectValue` keeps the typed
    /// text apart from the tokens.
    private(set) var readingEditor = false
    /// The typed text at the last change of the field editor, read before `objectValue`
    /// (which validates the editing) can rewrite the editor. "" once the editing ended.
    private var typedText = ""

    static func clean(_ text: Substring) -> String {
        var out = Substring(text.map { $0 == "\n" || $0 == "\r" ? " " : $0 })
        while out.first?.isWhitespace == true { out = out.dropFirst() }
        while out.last?.isWhitespace == true { out = out.dropLast() }
        return String(out)
    }

    private var contents: [Any] {
        readingEditor = true
        defer { readingEditor = false }
        return objectValue as? [Any] ?? []
    }

    /// The tokens. While the field edits, the typed text is none; after, AppKit has made it one.
    var tokens: [String] {
        let typed = currentEditor() != nil
        return contents.compactMap { object in
            if let token = object as? TokenText { return token.text }
            guard !typed, let text = object as? String else { return nil }
            let clean = TokenInput.clean(text[...])
            return clean.isEmpty ? nil : clean
        }
    }

    /// The text that is typed and is no token yet: what the field editor has, else what it
    /// had at its last change, unless the app has that as a token.
    var draft: String {
        if let editor = currentEditor() as? NSTextView {
            let live = TokenInput.typed(in: editor.string)
            if !live.isEmpty { return live }
        }
        return reported.contains { $0.utf8.elementsEqual(typedText.utf8) } ? "" : typedText
    }

    /// In the field editor each token is one attachment character; the rest is typed text.
    /// `objectValue` need not have the typed text while the field edits.
    static func typed(in editorString: String) -> String {
        editorString.split(separator: "\u{fffc}").map { TokenInput.clean($0) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The field editor's text changed (`controlTextDidChange`).
    func noteTyped(_ editorString: String) { typedText = TokenInput.typed(in: editorString) }

    /// The editing ended: AppKit made a token of the typed text.
    func forgetTyped() { typedText = "" }

    private func same(_ a: [String], _ b: [String]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }

    /// The app's tokens. A draft under way stays after them.
    func show(_ list: [String]) {
        if same(tokens, list) {
            reported = list
            return
        }
        let typed = draft
        reported = list
        objectValue = list.map { TokenText($0) }
        guard !typed.isEmpty, let editor = currentEditor() as? NSTextView else { return }
        editor.replaceCharacters(in: NSRange(location: editor.string.utf16.count, length: 0), with: typed)
    }

    /// The tokens to tell the app, or nil while they are the ones it has.
    func takeChange() -> [String]? {
        let now = tokens
        if same(now, reported) { return nil }
        reported = now
        return now
    }

    /// The draft goes with the field: the end of the editing adds nothing.
    func discardDraft() {
        delegate = nil
        typedText = ""
        _ = abortEditing()
    }
}

extension Host: NSTokenFieldDelegate {
    func makeTokenField(_ n: Node) -> NSTextField {
        let field = TokenInput()
        field.delegate = self
        byView[ObjectIdentifier(field)] = n
        return field
    }

    /// Tell the app the field's tokens (`change`) when they differ from the ones it has.
    func tellTokens(_ field: TokenInput, of n: Node) {
        guard let tokens = field.takeChange() else { return }
        dispatch("change", at: n, text: tokens.joined(separator: "\n"))
    }

    func tokenField(_ tokenField: NSTokenField, representedObjectForEditing editingString: String) -> Any? {
        if (tokenField as? TokenInput)?.readingEditor == true { return editingString }
        let clean = TokenInput.clean(editingString[...])
        return clean.isEmpty ? nil : TokenText(clean)
    }

    func tokenField(_ tokenField: NSTokenField, displayStringForRepresentedObject representedObject: Any) -> String? {
        (representedObject as? TokenText)?.text ?? representedObject as? String
    }

    func tokenField(_ tokenField: NSTokenField, editingStringForRepresentedObject representedObject: Any) -> String? {
        (representedObject as? TokenText)?.text ?? representedObject as? String
    }
}

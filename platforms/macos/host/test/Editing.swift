// The editing steps of the test build's step mode (step M4, C6): `type`, `select` and
// `caret` on a text field, through its field editor, as linux_host.zig names them.
//
//     type LOC "TEXT"   the field gets the focus (first responder, the caret at the end of
//                       its text) unless it has it; TEXT goes in at the caret through the
//                       field editor (`insertText`), as a key press puts it there, so the
//                       field sends `input` (controlTextDidChange) and the engine writes the
//                       value back
//     select LOC N      the field gets the focus, then the caret goes to N
//     caret LOC         `caret focused N` (`N+L` for a selection of L) when the field's
//                       field editor is the window's first responder, else `caret not focused`
//
// C6 holds when the engine's echo of the typed value is skipped (an equal value write) and
// so the caret stays where the typing left it, also in the middle of the text.

import AppKit

extension StepRun {
    /// Run `w` if it is an editing step; false for any other verb.
    func editStep(_ w: [String]) throws -> Bool {
        switch w[0] {
        case "type":
            if w.count < 3 || !StepRun.isQuoted(w[w.count - 1]) { throw Stop.bad }
            let (n, used) = try locate(w[1..<(w.count - 1)])
            if 1 + used + 1 != w.count { throw Stop.bad }
            let editor = try focus(n)
            editor.insertText(StepRun.unquoted(w[w.count - 1]), replacementRange: editor.selectedRange())
        case "select":
            if w.count < 3 { throw Stop.bad }
            let (n, used) = try locate(w[1..<(w.count - 1)])
            guard 1 + used + 1 == w.count, let at = Int(w[w.count - 1]), at >= 0 else { throw Stop.bad }
            let editor = try focus(n)
            let length = (editor.string as NSString).length
            if at > length {
                out.line("FAIL: caret \(at) is past the value's \(length)")
                throw Stop.failed
            }
            editor.setSelectedRange(NSRange(location: at, length: 0))
        case "caret":
            let (n, used) = try locate(w[1...])
            if 1 + used != w.count { throw Stop.bad }
            guard let field = n.view as? NSTextField, let editor = field.currentEditor(), host.window.firstResponder === editor else {
                out.line("caret not focused")
                return true
            }
            let r = editor.selectedRange
            out.line(r.length == 0 ? "caret focused \(r.location)" : "caret focused \(r.location)+\(r.length)")
        default:
            return false
        }
        return true
    }

    /// The field editor of the text field `n`, which gets the focus with the caret at the
    /// end of its text unless it has it.
    private func focus(_ n: Node) throws -> NSTextView {
        guard n.name == Host.elementName("text-field"), let field = n.view as? NSTextField, field.isEditable else {
            out.line("FAIL: \(StepRun.tag(n)) (node \(n.id ?? noHandle)) is not a text-field")
            throw Stop.failed
        }
        if let editor = field.currentEditor() as? NSTextView, host.window.firstResponder === editor { return editor }
        guard host.window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView else {
            out.line("FAIL: text-field (node \(n.id ?? noHandle)) does not take the focus")
            throw Stop.failed
        }
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        return editor
    }
}

// The text fields that are not a plain NSTextField: `secure` and `autofill` of `ui-text-field`,
// `ui-search-field` and `ui-combo-box`.

import AppKit

/// A `<text-field secure={Bool}>`: a container of one field, an NSSecureTextField while
/// `secure` is true and an NSTextField while it is false. AppKit has no switch between the two,
/// so a change swaps the field.
final class SecureField: NSView {
    private(set) var field: NSTextField

    init(secure: Bool) {
        field = SecureField.makeField(secure: secure)
        super.init(frame: .zero)
        hold(field)
        // The container hugs as the field does, so a stack sizes it as a plain field.
        setContentHuggingPriority(field.contentHuggingPriority(for: .horizontal), for: .horizontal)
        setContentHuggingPriority(field.contentHuggingPriority(for: .vertical), for: .vertical)
    }

    required init?(coder: NSCoder) { fatal("SecureField is not archived") }

    static func makeField(secure: Bool) -> NSTextField {
        secure ? NSSecureTextField(string: "") : NSTextField(string: "")
    }

    override var firstBaselineOffsetFromTop: CGFloat { field.firstBaselineOffsetFromTop }

    private func hold(_ view: NSTextField) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let pins = [
            view.topAnchor.constraint(equalTo: topAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        appkitCount("constraints", pins.count)
        NSLayoutConstraint.activate(pins)
    }

    /// Swap the field's kind. The text, the selection, the first responder and the node's
    /// attributes move to the new field. The old field has no delegate when it goes, so it sends
    /// no `blur`. A composition under way commits first (TextEditing.swift).
    func setSecure(_ secure: Bool, of n: Node, in host: Host) {
        let old = field
        if secure == (old is NSSecureTextField) { return }
        host.commitComposition(of: n)
        let selection = (old.currentEditor() as? NSTextView)?.selectedRange()
        let text = old.stringValue
        old.delegate = nil
        host.byView.removeValue(forKey: ObjectIdentifier(old))
        old.removeFromSuperview()

        field = SecureField.makeField(secure: secure)
        hold(field)
        field.stringValue = text
        field.delegate = host
        host.byView[ObjectIdentifier(field)] = n
        for d in n.defs where d.name != "secure" && !AnimPlayer.isSpec(d.name) {
            if let value = n.attrs[d.name] { host.applyAttr(n, d.name, value) }
        }
        guard let selection, (field.window ?? host.window).makeFirstResponder(field) else { return }
        field.currentEditor()?.selectedRange = selection
    }
}

/// A `<search-field>`. Its clear button changes the text without a text notification, so the
/// field also reports through its action. `reported` is the text the engine already has.
final class SearchField: NSSearchField {
    var reported = ""

    override var stringValue: String {
        get { super.stringValue }
        set {
            super.stringValue = newValue
            reported = newValue
        }
    }
}

extension Node {
    /// The view that is the element: the field inside a `SecureField`, the switch of a `SwitchRow`,
    /// the triangle of a `DisclosureView`, else `view`.
    var control: NSView? { (view as? SecureField)?.field ?? (view as? SwitchRow)?.toggle ?? (view as? DisclosureView)?.button ?? view }
}

extension Host {
    /// The view of a `<text-field>`: with `secure` and no value (the word ""), a secure field;
    /// with `secure={Bool}`, a `SecureField`; without `secure`, a plain field.
    func makeTextField(_ n: Node) -> NSView {
        watchSelections()
        switch n.attrs["secure"] {
        case nil where n.attrs["selection"] != nil:
            let field = CaretField(string: "")
            field.focused = { [weak self, weak n] in
                guard let self, let n else { return }
                self.applySelection(n)
            }
            return wired(field, n)
        case nil:
            return wired(NSTextField(string: ""), n)
        case "":
            return wired(NSSecureTextField(string: ""), n)
        case let word?:
            let swap = SecureField(secure: word == "true")
            _ = wired(swap.field, n)
            return swap
        }
    }

    func makeSearchField(_ n: Node) -> NSTextField {
        let field = SearchField()
        field.sendsSearchStringImmediately = false
        field.sendsWholeSearchString = false
        field.target = self
        field.action = #selector(searched(_:))
        return wired(field, n)
    }

    func makeComboBox(_ n: Node) -> NSTextField {
        let combo = NSComboBox()
        combo.completes = true
        return wired(combo, n)
    }

    /// The text of a search field changed by its clear button (or sent again by its action).
    /// Not while an input method composes in it: the commit sends the text.
    @objc func searched(_ sender: SearchField) {
        guard let n = byView[ObjectIdentifier(sender)], composition(of: n) == nil, sender.stringValue != sender.reported else { return }
        sender.reported = sender.stringValue
        dispatch("input", at: n, text: sender.stringValue)
    }

    /// The names of the one-line text fields.
    static let textFieldNames: Set<String> = [elementName("text-field"), elementName("search-field"), elementName("combo-box"), elementName("token-field")]

    /// `field` sends its events as node `n`'s.
    private func wired(_ field: NSTextField, _ n: Node) -> NSTextField {
        field.delegate = self
        byView[ObjectIdentifier(field)] = n
        return field
    }

    /// The system's content type of a `Mac.Autofill` word.
    static func contentType(_ word: String) -> NSTextContentType? {
        switch word {
        case "username": return .username
        case "password": return .password
        case "new-password": return .newPassword
        case "one-time-code": return .oneTimeCode
        case "email": return .emailAddress
        case "name": return .name
        case "phone": return .telephoneNumber
        default: fatal("autofill \(word) is not a Mac.Autofill word")
        }
    }
}

extension Host: NSComboBoxDelegate {
    /// A choice picked from a combo box's list: its text is the value (`input`, which
    /// `bind:value` hears), then `change`.
    func comboBoxSelectionDidChange(_ note: Notification) {
        guard let combo = note.object as? NSComboBox, let n = byView[ObjectIdentifier(combo)] else { return }
        let k = combo.indexOfSelectedItem
        guard k >= 0, let title = combo.itemObjectValue(at: k) as? String else { return }
        dispatch("input", at: n, text: title)
        dispatch("change", at: n, text: title)
    }
}

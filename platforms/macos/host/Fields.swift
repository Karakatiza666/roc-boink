// The text fields that are not a plain NSTextField: `secure` and `autofill` of `ui-text-field`.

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
    /// no `blur`.
    func setSecure(_ secure: Bool, of n: Node, in host: Host) {
        let old = field
        if secure == (old is NSSecureTextField) { return }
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
        guard let selection, host.window.makeFirstResponder(field) else { return }
        field.currentEditor()?.selectedRange = selection
    }
}

extension Node {
    /// The view that is the element: the field inside a `SecureField`, the switch of a `SwitchRow`,
    /// else `view`.
    var control: NSView? { (view as? SecureField)?.field ?? (view as? SwitchRow)?.toggle ?? view }
}

extension Host {
    /// The view of a `<text-field>`: with `secure` and no value (the word ""), a secure field;
    /// with `secure={Bool}`, a `SecureField`; without `secure`, a plain field.
    func makeTextField(_ n: Node) -> NSView {
        switch n.attrs["secure"] {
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

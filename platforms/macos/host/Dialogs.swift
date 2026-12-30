// The `<dialog>` and `<sheet>` elements (design 0010 mac-shell 3.8): while one is mounted it is a
// sheet on its window, the window it is in, else the main window. A dialog is an NSAlert made from
// its `title`, its `text` children and its 1 to 3 `button` children. A sheet is a window with its
// own page (`Page`, Host.swift), whose root stack is the element's view.
//
// The dialogs and sheets on one window wait in mount order, one up at a time. The model decides:
// a button and a cancel key (Escape, Mod+Period) only send events, and the app unmounts the element.
// While one is up, the controls, shortcuts and menu items behind it wait.

import AppKit

/// A mounted `dialog` or `sheet` element.
final class Modal {
    let node: Node
    /// A `sheet`'s window and root stack, made at its first sync.
    var page: Page?
    /// Whether a `sheet` is up.
    var sheetShown = false
    /// A `dialog`'s alert while it is up, and the titles and roles of the buttons it was made with.
    var alert: NSAlert?
    var alertButtons = ""

    init(_ node: Node) { self.node = node }

    /// The window that is up for it; nil while it waits.
    var window: NSWindow? { alert?.window ?? (sheetShown ? page?.window : nil) }
}

extension Host {
    static let dialogName = elementName("dialog")
    static let sheetName = elementName("sheet")

    static func isModal(_ n: Node) -> Bool { n.name == dialogName || n.name == sheetName }

    /// A `dialog` and its children have no views of their own: the alert draws them.
    static func isDialogPart(_ n: Node) -> Bool {
        n.name == dialogName || n.parent?.name == dialogName
    }

    // MARK: The queue

    /// Note the dialogs and sheets of a new block's subtree, in the order of the tree.
    func mountModals(_ top: Node) {
        top.walk { n in
            if Host.isModal(n), !modals.contains(where: { $0.node === n }) { modals.append(Modal(n)) }
        }
    }

    /// The node `n` is removed: its dialog or sheet goes, and the next one on its window is free.
    func dropModal(_ n: Node) {
        guard let at = modals.firstIndex(where: { $0.node === n }) else { return }
        let modal = modals.remove(at: at)
        endAlert(modal)
        if let page = modal.page {
            if modal.sheetShown {
                // A recovery sheet on it moves to the main window (TextEditing.swift).
                lostTextsLeave(page.window)
                endSheet(page.window)
            }
            page.window.delegate = nil
            page.window.close()
        }
    }

    /// Where the elements outside every window, dialog and sheet are: the main window's node.
    private var mainSurface: Node { main.node ?? root }

    /// The window, dialog or sheet that `n` is in.
    private func surface(of n: Node) -> Node {
        var up = n.parent
        while let parent = up {
            if parent.name == Host.windowName || Host.isModal(parent) { return parent }
            up = parent.parent
        }
        return mainSurface
    }

    private func headModal(on surface: Node) -> Modal? {
        modals.first { self.surface(of: $0.node) === surface }
    }

    /// Whether `modal` is the one up on its window, and so is a sheet that holds it.
    private func isFront(_ modal: Modal) -> Bool {
        let under = surface(of: modal.node)
        guard headModal(on: under) === modal else { return false }
        guard Host.isModal(under) else { return true }
        return modals.first { $0.node === under }.map(isFront) ?? false
    }

    /// Whether `n` is a dialog or sheet that waits for another one.
    func isWaitingModal(_ n: Node) -> Bool {
        modals.contains { $0.node === n && !isFront($0) }
    }

    /// Whether `n` is behind a dialog or sheet.
    func isBlocked(_ n: Node) -> Bool {
        !modals.isEmpty && headModal(on: surface(of: n)) != nil
    }

    /// The topmost dialog or sheet of the key window (Windows.swift `keyPage`).
    func frontModal() -> Modal? {
        var front: Modal?
        var on = keyPage.node ?? root
        while let modal = headModal(on: on) {
            front = modal
            on = modal.node
        }
        return front
    }

    /// The window that takes the keys and new panels: the topmost sheet or alert of the key
    /// window, else the key window.
    var frontWindow: NSWindow { frontModal()?.window ?? keyPage.window }

    /// Whether a dialog or sheet is up on `window`, so it does not close.
    func holdsModal(_ window: NSWindow) -> Bool {
        modals.contains { $0.window?.sheetParent === window }
    }

    // MARK: The sync

    /// Before the layout: the window of each new sheet, with its page.
    func prepareModals() {
        for modal in modals where modal.node.name == Host.sheetName && modal.page == nil {
            // A sheet in a list row has no view until the table shows the row.
            build(modal.node)
            guard let stack = modal.node.view as? NSStackView else { fatal("<sheet> has no root stack") }
            let window = HostWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                styleMask: [.titled],
                backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            modal.page = Page(window: window, stack: stack, node: modal.node, host: self)
            markChildren(modal.node)
        }
    }

    /// The pages of the sheets, which the layout sizes with the windows'.
    var sheetPages: [Page] { modals.compactMap(\.page) }

    /// After the layout: put up each dialog or sheet whose turn it is, and bring a shown
    /// dialog's alert up to date.
    func presentModals() {
        for modal in modals where isFront(modal) {
            let under = surface(of: modal.node)
            let owner: NSWindow
            if let sheet = modals.first(where: { $0.node === under }) {
                guard let window = sheet.window else { continue }
                owner = window
            } else {
                let window = under.name == Host.windowName ? page(of: under)?.window : self.window
                // A window that is not on the screen yet takes no sheet: the sync after it shows does.
                guard let window, window.isVisible else { continue }
                owner = window
            }
            if modal.node.name == Host.dialogName {
                showAlert(modal, on: owner)
            } else if let page = modal.page {
                page.window.title = Host.accessibleName(modal.node.attrs["aria-label"]) ?? ""
                if modal.sheetShown { continue }
                modal.sheetShown = true
                owner.beginSheet(page.window)
                focusFirstKeyView(of: modal.node, in: page.window)
            }
        }
    }

    /// Show the alert of `modal`'s dialog, or bring it up to date. A change of its buttons
    /// makes a new alert.
    private func showAlert(_ modal: Modal, on owner: NSWindow) {
        let node = modal.node
        let buttons = node.children.filter { $0.name == Host.elementName("button") }
        guard (1...3).contains(buttons.count) else { fatal("a <dialog> has 1 to 3 buttons, this one has \(buttons.count)") }
        let made = buttons.map { "\($0.textContent)\t\($0.attrs["role"] ?? "normal")" }.joined(separator: "\n")
        if made != modal.alertButtons { endAlert(modal) }
        let alert = modal.alert ?? NSAlert()
        alert.messageText = node.attrs["title"] ?? ""
        let texts = node.children.filter { $0.name == Host.elementName("text") }
        alert.informativeText = texts.map(\.textContent).joined(separator: "\n")
        switch node.attrs["style"] ?? "informational" {
        case "informational": alert.alertStyle = .informational
        case "warning": alert.alertStyle = .warning
        case "critical": alert.alertStyle = .critical
        case let other: fatal("style \(other) is not informational, warning or critical")
        }
        if modal.alert != nil {
            alert.layout()
            return
        }
        for button in buttons { bind(alert.addButton(withTitle: button.textContent), to: button) }
        // Return chooses the first button. The cancel keys are the host's (`modalKey`).
        for (i, button) in alert.buttons.enumerated() { button.keyEquivalent = i == 0 ? "\r" : "" }
        alert.layout()
        modal.alert = alert
        modal.alertButtons = made
        alert.beginSheetModal(for: owner) { _ in }
    }

    /// The alert's button is the view of the `button` node, so its press and its attributes are
    /// the node's. The alert stays up until the app unmounts the dialog.
    private func bind(_ button: NSButton, to node: Node) {
        button.target = self
        button.action = #selector(pressed(_:))
        node.view = button
        node.natural = Natural(
            hugWidth: button.contentHuggingPriority(for: .horizontal),
            hugHeight: button.contentHuggingPriority(for: .vertical),
            resist: button.contentCompressionResistancePriority(for: .horizontal))
        byView[ObjectIdentifier(button)] = node
        for d in node.defs where !AnimPlayer.isSpec(d.name) {
            if let value = node.attrs[d.name] { applyAttr(node, d.name, value) }
        }
    }

    private func endAlert(_ modal: Modal) {
        guard let alert = modal.alert else { return }
        for button in modal.node.children {
            guard let view = button.view else { continue }
            byView.removeValue(forKey: ObjectIdentifier(view))
            button.view = nil
        }
        endSheet(alert.window)
        modal.alert = nil
        modal.alertButtons = ""
    }

    private func endSheet(_ window: NSWindow) {
        window.sheetParent?.endSheet(window)
        window.orderOut(nil)
    }

    private func focusFirstKeyView(of node: Node, in window: NSWindow) {
        var first: NSView?
        node.walk { n in
            guard first == nil, let view = n.view else { return }
            let key = (view as? NSScrollView)?.documentView ?? view
            if key.canBecomeKeyView { first = key }
        }
        guard let first else { return }
        window.initialFirstResponder = first
        _ = window.makeFirstResponder(first)
    }

    // MARK: Keys

    /// A key while `front` is up: Escape and Mod+Period press its enabled `Cancel` button, else
    /// send `close`; Return presses a dialog's first button. True when the key is taken.
    func modalKey(_ front: Modal, _ word: String) -> Bool {
        let node = front.node
        if word == "escape" || word == "cmd+period" {
            if let cancel = cancelButton(in: node) {
                activate(cancel)
            } else if node.listeners["close"] != nil {
                post("close", at: node, text: "close")
            }
            return true
        }
        guard word == "return", node.name == Host.dialogName,
              let first = node.children.first(where: { $0.name == Host.elementName("button") }) else { return false }
        if first.attrs["enabled"] != "false" { activate(first) }
        return true
    }

    /// The first enabled `button` with `role={Cancel}` in `node`, not in a dialog or sheet in it.
    private func cancelButton(in node: Node) -> Node? {
        for child in node.children where !Host.isModal(child) {
            if child.name == Host.elementName("button"), child.attrs["role"] == "cancel", child.attrs["enabled"] != "false" {
                return child
            }
            if let found = cancelButton(in: child) { return found }
        }
        return nil
    }

    private func activate(_ button: Node) {
        if button.attrs["submit"] != nil { submit(from: button) } else { buttonClick(button) }
    }
}

// Window shortcuts (C4, step M7): the matcher of the `shortcut` element (docs/BOINK_SCHEMA.md
// 21.2). Upstream's Keys.swift (roc-signals keymaps) is not taken (platforms/macos/UPSTREAM.md).
//
// Each mounted `shortcut` element has a `keys` attribute (the words of the shortcuts it lists,
// split by a space: `cmd+n shift+cmd+z escape`) and a `key` handler. The host sees every key
// down of the app before AppKit dispatches it (a local event monitor); an event whose word a
// `shortcut` lists is taken (the monitor returns nil, so AppKit does not get it) and each such
// element's `key` handler gets the word. Other keys go on to AppKit as usual. A word with no
// Command and no Control key does not match while a text field or text area edits text, so
// the field keeps its keys. While an input method composes in a field, no word matches: the
// keys are the input method's (design 0010 mac-controls 3.9, TextEditing.swift).

import AppKit
import BoinkEngine

extension Host {
    /// The key codes of the keys that have no character (`Mac.Key` of packages/macos/Mac.roc):
    /// the same on every keyboard layout.
    static let namedKeys: [UInt16: String] = [
        36: "return", 53: "escape", 49: "space", 48: "tab", 51: "delete", 117: "forward-delete",
        115: "home", 119: "end", 116: "page-up", 121: "page-down",
        126: "up", 125: "down", 123: "left", 124: "right",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
        98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
    ]

    /// The punctuation keys of `Mac.Key`, by their character.
    static let punctuationKeys: [String: String] = ["-": "minus", "=": "equal", ",": "comma", ".": "period", "/": "slash"]

    /// The word of a key down in the grammar of `Mac.shortcut_word`: its modifiers in the order
    /// `ctrl`, `option`, `shift`, `cmd`, each with a `+`, then the key. Nil for a key that is
    /// not a `Mac.Key`.
    static func keyWord(of event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var key: String
        if let named = namedKeys[event.keyCode] {
            key = named
        } else if let chars = event.charactersIgnoringModifiers?.lowercased(), chars.count == 1 {
            if let punctuation = punctuationKeys[chars] {
                key = punctuation
            } else if chars.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) {
                key = chars
            } else {
                return nil
            }
        } else {
            return nil
        }
        if flags.contains(.command) { key = "cmd+" + key }
        if flags.contains(.shift) { key = "shift+" + key }
        if flags.contains(.option) { key = "option+" + key }
        if flags.contains(.control) { key = "ctrl+" + key }
        return key
    }

    /// Install the key monitor, once, when the host is made.
    func listenForShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // A game reads each key, also one that a shortcut takes (Devices.swift).
            self.devices.key(event)
            return self.hear(event) ? nil : event
        }
    }

    /// A key down: true when a `shortcut` took it.
    func hear(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        keysHeard += 1
        keyTaken = false
        // The keys of a recovery sheet are its own (Command-D is Discard).
        if lostTexts.contains(where: { $0.window === event.window }) { return false }
        guard let word = Host.keyWord(of: event) else { return false }
        keyTaken = hearKey(word, isRepeat: event.isARepeat)
        return keyTaken
    }

    /// The word of a key: each `shortcut` element that lists it gets `key` with the word, in
    /// the tree's order, and takes it (true), with or without a handler. An element with
    /// `no-repeat` (`<boink:key>` with no `repeat`) takes a key repeat and sends nothing.
    func hearKey(_ word: String, isRepeat: Bool) -> Bool {
        if halted || composingKeys() { return false }
        // Escape ends the pointer lock (Pointer.swift).
        if lockKey(word) { return true }
        // Escape asks an open popover that nothing covers to close (Popovers.swift); else the
        // keys of a dialog or sheet are its own (Dialogs.swift). One Escape does one of the two.
        if word == "escape" && closePopoverAsked() { return true }
        if let front = frontModal(), modalKey(front, word) { return true }
        let chorded = word.contains("cmd+") || word.contains("ctrl+")
        // The key window is a popover or a panel; a window behind a sheet is not it.
        let typing = NSApp.keyWindow.flatMap { $0 === keyPage.window ? nil : $0 } ?? frontWindow
        if !chorded, let editor = typing.firstResponder as? NSText, editor.isEditable { return false }
        let name = Host.shortcutName
        var taken = false
        var events: [(UInt64, UInt32, [UInt8])] = []
        root.walk { n in
            // A `shortcut` in a window applies while that window is the key window (MS-W2).
            guard n.name == name, let keys = n.attrs["keys"], !isBlocked(n), inKeyWindow(n) else { return }
            guard keys.split(separator: " ").contains(where: { String($0) == word }) else { return }
            taken = true
            if isRepeat && n.attrs["no-repeat"] != nil { return }
            if let listener = n.listeners["key"], let block = route(n) {
                events.append((block, listener.handler, Array(word.utf8)))
            }
        }
        send(events, as: .event)
        return taken
    }
}

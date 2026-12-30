// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The `<window>` element (design 0010 mac-shell 3.7): each mounted one is an NSWindow with its
// own page (`Page`, Host.swift), whose root stack is the element's view. Unmount closes it. An
// app with no `<window>` keeps the implicit window, whose root stack is the root node's.
//
// The opening attributes (`size`, `position`, `remember`, `state`) are read at the window's
// first sync, when its content has a size; the others apply at each change. The window sends
// `activate` (it becomes or stops being the main window), `state` (its opening state, then each
// change by the user) and `close` (a close request; the window stays until the app unmounts it).
//
// This host shows one `<window>` at a time: a second one mounted at once is a stop that says so.
//
// Changed from upstream host/window/WindowFrame.swift: `WindowFrame`'s limits and clamp are
// taken; the rest (the saved-frame descriptor, the nearest screen, `WindowPresentation`,
// `WindowDeclaration`) is the host's own here, in the grammar of `Mac.roc`.

import AppKit

/// A window's content size limits: what the content needs (`fit`), within the element's
/// `min-size` and `max-size` and the room of its screen. Content sizes are independent of the
/// title bar and the window's position.
struct WindowFrame {
    static let unbounded = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

    let minimum: NSSize
    let maximum: NSSize

    init(fit: NSSize, minimum: NSSize, maximum: NSSize, room: NSSize) {
        func limits(_ fit: CGFloat, _ minSize: CGFloat, _ maxSize: CGFloat, _ room: CGFloat) -> (CGFloat, CGFloat) {
            let lower = min(room, max(1, min(fit, maxSize), minSize))
            return (lower, min(room, max(lower, maxSize)))
        }
        let (minWidth, maxWidth) = limits(fit.width, minimum.width, maximum.width, room.width)
        let (minHeight, maxHeight) = limits(fit.height, minimum.height, maximum.height, room.height)
        self.minimum = NSSize(width: minWidth, height: minHeight)
        self.maximum = NSSize(width: maxWidth, height: maxHeight)
    }

    func clamp(_ size: NSSize) -> NSSize {
        NSSize(width: min(maximum.width, max(minimum.width, size.width)),
               height: min(maximum.height, max(minimum.height, size.height)))
    }
}

extension Host {
    /// The mirror's name of the `window` element, and of the implicit element that holds the
    /// top-level elements of an app with several root nodes (boink's `roots`, no view).
    static let windowName = elementName("window")
    static let appName = elementName("app")

    /// The attributes of a `window` that configure its NSWindow, not its root stack.
    static let windowAttributes: Set<String> = [
        "title", "subtitle", "size", "min-size", "max-size", "position", "remember", "resizable",
        "title-bar", "background", "state", "visible", "edited",
    ]

    /// The root stack of a `window`: a vertical stack as the implicit window's root (spacing
    /// 12, padding 20, its children across its width).
    func makeWindowStack() -> NSStackView {
        let stack = Stack()  // Frames.swift
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        return stack
    }

    /// `<boink:title>`'s text on the main window, unless that is a `<window>` with a `title`.
    func showTitle(_ text: String) {
        if main.node?.attrs["title"] != nil { return }
        window.title = text
    }

    /// The page of the `window` node `n`; nil before the batch's end makes it.
    func page(of n: Node) -> Page? { pages.first { $0.node === n } }

    /// The `window` nodes of the tree, in its order: children of the root, or of the implicit
    /// `app` element there.
    func windowNodes() -> [Node] {
        var found: [Node] = []
        for child in root.children {
            if child.name == Host.windowName { found.append(child) }
            if child.name == Host.appName { found += child.children.filter { $0.name == Host.windowName } }
        }
        return found
    }

    /// The batch's end: a page for each new `window` node, and the window of each page whose
    /// node is gone closes.
    func syncWindows() {
        let live = windowNodes()
        if live.count > 1 { fatal("\(live.count) <window> elements are mounted, and this host shows one <window> at a time") }
        for gone in pages where !live.contains(where: { $0 === gone.node }) {
            pages.removeAll { $0 === gone }
            gone.window.delegate = nil
            lostTextsLeave(gone.window)
            gone.window.close()
        }
        for n in live where page(of: n) == nil { openPage(n) }
    }

    /// A new NSWindow for the `window` node `n`, with its attributes. It shows at its first sync.
    private func openPage(_ n: Node) {
        guard let stack = n.view as? NSStackView else { fatal("<window> has no root stack") }
        let window = HostWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let page = Page(window: window, stack: stack, node: n, host: self)
        let wasImplicit = pages.isEmpty
        pages.append(page)
        for name in Host.windowAttributes { applyWindowAttr(page, name, n.attrs[name]) }
        // The first `<window>` is the main window: the implicit one is never shown (a step run
        // shows it before the start).
        if wasImplicit { implicit.window.orderOut(nil) }
        markChildren(n)
        relayout = true
    }

    /// Apply the window attribute `name` to `page`'s NSWindow. `size`, `min-size` and `max-size`
    /// are the next sync's; `position`, `remember` and `state` are read at the first sync.
    func applyWindowAttr(_ page: Page, _ name: String, _ value: String?) {
        let window = page.window
        switch name {
        case "title":
            window.title = value ?? titles.last { $0.alive }?.text ?? ProcessInfo.processInfo.processName
        case "subtitle":
            window.subtitle = value ?? ""
        case "resizable":
            if value == "false" { window.styleMask.remove(.resizable) } else { window.styleMask.insert(.resizable) }
        case "title-bar":
            let word = value ?? "standard"
            guard ["standard", "transparent", "over-content"].contains(word) else { fatal("title-bar \(word) is not standard, transparent or over-content") }
            window.titlebarAppearsTransparent = word != "standard"
            if word == "over-content" { window.styleMask.insert(.fullSizeContentView) } else { window.styleMask.remove(.fullSizeContentView) }
        case "background":
            window.backgroundColor = value.map(Host.color) ?? .windowBackgroundColor
        case "visible":
            guard page.opened else { return }
            if value == "false" { window.orderOut(nil) } else { show(page) }
        case "edited":
            window.isDocumentEdited = value == "true"
        case "size", "min-size", "max-size":
            relayout = true
        default:
            break
        }
    }

    /// `WIDTH HEIGHT` (`Mac.size_word`) in points; nil for none.
    static func windowSize(_ word: String?, _ name: String) -> NSSize? {
        guard let word else { return nil }
        let parts = word.split(separator: " ").compactMap { UInt32($0) }
        guard parts.count == 2 else { fatal("\(name) \(word) is not WIDTH HEIGHT") }
        return NSSize(width: CGFloat(parts[0]), height: CGFloat(parts[1]))
    }

    /// The first sync of a `<window>`'s page, before its size: a remembered frame (`remember`)
    /// wins over the opening `size`; with either the size is the user's from now on.
    func beginOpening(_ page: Page) {
        let attrs = page.node?.attrs ?? [:]
        if let name = attrs["remember"], !name.isEmpty, page.window.setFrameUsingName(name) {
            page.restored = true
        } else {
            page.opening = Host.windowSize(attrs["size"], "size")
        }
        page.userSized = page.restored || page.opening != nil
    }

    /// The content size of a `<window>`'s page for this sync, within its `min-size`, `max-size`
    /// and the room of its screen: the opening size, then the user's; or, for a window opened
    /// with neither `size` nor a remembered frame, what its content needs (`fit`), as the
    /// implicit window's (`keepHeight`: it holds a scroll area or list).
    func windowContentSize(_ page: Page, fit: NSSize, keepHeight: Bool) -> NSSize {
        let window = page.window
        let attrs = page.node?.attrs ?? [:]
        let minimum = Host.windowSize(attrs["min-size"], "min-size") ?? .zero
        let maximum = Host.windowSize(attrs["max-size"], "max-size") ?? WindowFrame.unbounded
        let current = window.contentView?.frame.size ?? fit
        // A window the user sizes needs no room for all of its content: its page scrolls.
        let frame = WindowFrame(fit: page.userSized ? NSSize(width: 1, height: 1) : fit, minimum: minimum, maximum: maximum, room: windowRoom(window))
        window.contentMinSize = frame.minimum
        window.contentMaxSize = frame.maximum
        if page.userSized {
            defer { page.opening = nil }
            return frame.clamp(page.opening ?? current)
        }
        let height = keepHeight ? max(fit.height, current.height) : fit.height
        return frame.clamp(NSSize(width: max(fit.width, window.contentLayoutRect.width), height: height))
    }

    /// The first sync of a `<window>`'s page, after its size: its place (unless its frame was
    /// remembered), its autosave name, then it shows (unless `visible` is false) in its opening
    /// state, which it reports.
    func openWindow(_ page: Page) {
        page.opened = true
        let window = page.window
        let attrs = page.node?.attrs ?? [:]
        if !page.restored { place(window, attrs["position"] ?? "system") }
        if let remember = attrs["remember"], !remember.isEmpty, !window.setFrameAutosaveName(remember) {
            fatal("<window remember=\"\(remember)\">: another open window has this name")
        }
        let state = attrs["state"] ?? "normal"
        page.reported = state
        if attrs["visible"] != "false" { show(page) }
        switch state {
        case "normal": break
        case "minimized": window.miniaturize(nil)
        case "zoomed": window.zoom(nil)
        case "full-screen": window.toggleFullScreen(nil)
        default: fatal("state \(state) is not normal, minimized, zoomed or full-screen")
        }
        if let n = page.node { post("state", at: n, text: state) }
    }

    /// Where a window opens: `system` and `centered` centre it (the first window; step W2
    /// cascades later ones), `at X Y` puts its top-left at a point from the main screen's top-left.
    private func place(_ window: NSWindow, _ word: String) {
        switch word {
        case "system", "centered":
            window.center()
        default:
            let parts = word.split(separator: " ")
            guard parts.count == 3, parts[0] == "at", let x = Int32(parts[1]), let y = Int32(parts[2]) else { fatal("position \(word) is not system, centered or at X Y") }
            let screen = NSScreen.screens.first?.frame ?? .zero
            window.setFrameTopLeftPoint(NSPoint(x: screen.minX + CGFloat(x), y: screen.maxY - CGFloat(y)))
        }
    }

    /// Show `page`'s window: in front, and the key window unless a run is driven (a driven run
    /// never takes the focus).
    func show(_ page: Page) {
        if driven { page.window.orderFrontRegardless() } else { page.window.makeKeyAndOrderFront(nil) }
    }

    /// `activate`: the window became the main window (true) or stopped being it.
    func windowActivated(_ page: Page, _ on: Bool) {
        guard let n = page.node else { return }
        post("activate", at: n, text: on ? "true" : "false")
    }

    /// `state`: the window's state now, when it differs from the last one it reported.
    func reportState(_ page: Page) {
        guard let n = page.node, page.opened else { return }
        let window = page.window
        let state: String
        if window.isMiniaturized {
            state = "minimized"
        } else if window.styleMask.contains(.fullScreen) {
            state = "full-screen"
        } else {
            state = page.zoomed ? "zoomed" : "normal"
        }
        if state == page.reported { return }
        page.reported = state
        post("state", at: n, text: state)
    }

    /// The close button, Mod+W or File > Close Window: a `<window>` with `onclose` hears the
    /// request and stays; one without it, and the implicit window, close. A window with a
    /// recovery sheet stays and hears nothing (TextEditing.swift).
    func closeAsked(_ page: Page) -> Bool {
        if holdsLostText(page.window) || holdsModal(page.window) { return false }
        guard let n = page.node, n.listeners["close"] != nil else { return true }
        post("close", at: n, text: "close")
        return false
    }

    /// The event `type` of the node `n`, as `dispatch` sends it; queued when it comes during a
    /// batch or a layout pass (an opening state, a zoom the host made), for the turn after it.
    func post(_ type: String, at n: Node, text: String) {
        if !applying && !syncing && engineDepth == 0 {
            dispatch(type, at: n, text: text)
            return
        }
        guard let listener = n.listeners[type], let block = route(n) else { return }
        queued.append((block, listener.handler, Array(text.utf8)))
        DispatchQueue.main.async { [weak self] in self?.drain() }
    }
}

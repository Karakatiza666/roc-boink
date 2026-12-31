// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The `<window>` element (design 0010 mac-shell 3.7): each mounted one is an NSWindow with its
// own page (`Page`, Host.swift), whose root stack is the element's view. Unmount closes it. An
// app with no `<window>` keeps the implicit window, whose root stack is the root node's.
//
// The opening attributes (`size`, `position`, `remember`, `state`) are read at the window's
// first sync, when its content has a size; the others apply at each change. The window sends
// `activate` (it becomes or stops being the main window), `state` (its opening state, then each
// change by the user) and `close` (a close request; the window stays until the app unmounts it).
// The close guard and the quit (step MS-L1) follow engine/lifecycle.zig: an edited window, and
// the main window while a `<boink:leave>` is mounted, ask before they close or the app quits.
//
// Several windows (step MS-W2): each mounted `<window>` has its page, in mount order; the first
// is the main window. While one is mounted, a view outside every window is a stop. Windows at
// the `system` position cascade, the windows of one template element share a tab group, and
// the app ends when its last window goes. The key window (`keyPage`) is the window that came to
// the front last: its shortcuts, menu bar, dialogs and panels are the ones that count.
//
// Changed from upstream host/window/WindowFrame.swift: `WindowFrame`'s limits and clamp are
// taken; the rest (the saved-frame descriptor, the nearest screen, `WindowPresentation`,
// `WindowDeclaration`) is the host's own here, in the grammar of `Mac.roc`.

import AppKit
import BoinkEngine

/// A window's content size limits: what the content needs (`fit`), within the element's
/// `min-size` and `max-size` and the room of its screen. Content sizes are independent of the
/// title bar and the window's position.
struct WindowFrame {
    static let unbounded = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

    private let least: StoredSize
    private let most: StoredSize
    var minimum: NSSize { least.size }
    var maximum: NSSize { most.size }

    init(fit: NSSize, minimum: NSSize, maximum: NSSize, room: NSSize) {
        func limits(_ fit: CGFloat, _ minSize: CGFloat, _ maxSize: CGFloat, _ room: CGFloat) -> (CGFloat, CGFloat) {
            let lower = min(room, max(1, min(fit, maxSize), minSize))
            return (lower, min(room, max(lower, maxSize)))
        }
        let (minWidth, maxWidth) = limits(fit.width, minimum.width, maximum.width, room.width)
        let (minHeight, maxHeight) = limits(fit.height, minimum.height, maximum.height, room.height)
        least = StoredSize(NSSize(width: minWidth, height: minHeight))
        most = StoredSize(NSSize(width: maxWidth, height: maxHeight))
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
    /// node is gone closes. The app ends when its last window goes.
    func syncWindows() {
        let live = windowNodes()
        let hadWindows = !pages.isEmpty
        if !live.isEmpty { stopOutsideWindows() }
        // A window that goes takes no focus from another: the toolbar search field that
        // edits in a window that stays edits after the closes too.
        let closes = pages.contains { page in !live.contains { $0 === page.node } }
        let typing = closes ? editingSearches(of: live) : []
        for gone in pages where !live.contains(where: { $0 === gone.node }) {
            pages.removeAll { $0 === gone }
            raised.removeAll { $0 === gone }
            gone.window.delegate = nil
            lostTextsLeave(gone.window)
            gone.window.close()
        }
        for (window, field, selection) in typing where field.currentEditor() == nil {
            #if BOINK_TEST
            fputs("boink-macos: a window closed and the search field of another lost the focus; it gets it again\n", __stderrp)
            #endif
            if window.makeFirstResponder(field) { field.currentEditor()?.selectedRange = selection }
        }
        for n in live where page(of: n) == nil { openPage(n) }
        for page in pages { showCloseButton(page) }
        if hadWindows && pages.isEmpty && !keepsRunning() { endApp() }
    }

    /// The toolbar search fields that edit in the windows of `live`, each with its selection.
    private func editingSearches(of live: [Node]) -> [(NSWindow, NSSearchField, NSRange)] {
        toolbars.compactMap { toolbar in
            guard let window = toolbar.window, pages.contains(where: { page in page.window === window && live.contains { $0 === page.node } }),
                  let field = toolbar.search?.searchField, let editor = field.currentEditor() else { return nil }
            return (window, field, editor.selectedRange)
        }
    }

    static let shortcutName = elementName("shortcut")

    /// While a `<window>` is mounted, the implicit window is not shown: an element with a view
    /// outside every window would not be on the screen, so it is a stop that names it. Elements
    /// with no view (`menu-bar`, `toolbar`, `status-item`, `dock-tile`, `shortcut`, `dialog`,
    /// `sheet`, `<boink:...>`) may be there.
    private func stopOutsideWindows() {
        let tops = root.children.flatMap { $0.name == Host.appName ? $0.children : [$0] }
        for n in tops {
            guard let name = n.name, name != Host.shortcutName, shownNode(n) != nil else { continue }
            fatal("<\(name.dropFirst("ui-".count))> is outside every <window>: while a <window> is mounted, each view must be in one")
        }
    }

    /// The close button (design 0010 mac-shell 3.7): on the main window, and on another window
    /// that has `onclose`. A window without it closes when the app unmounts it.
    private func showCloseButton(_ page: Page) {
        let wanted = page === main || page.node?.listeners["close"] != nil
        if page.window.styleMask.contains(.closable) == wanted { return }
        if wanted { page.window.styleMask.insert(.closable) } else { page.window.styleMask.remove(.closable) }
    }

    /// The main window closed while other windows are open: the app quits too, and the other
    /// edited windows still ask (`quitAsked`).
    func quitAfterMainClose() {
        #if BOINK_TEST
        if let take = takeAppEnd {
            take()
            return
        }
        #endif
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    /// The last `<window>` went: the app ends, after the turn. Nothing is left to ask, so the
    /// quit holds nothing (`quitAsked`).
    private func endApp() {
        leavingFree = true
        #if BOINK_TEST
        if let take = takeAppEnd {
            take()
            return
        }
        #endif
        DispatchQueue.main.async { NSApp.terminate(nil) }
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
        // Only the windows of one template element (one `{#each}`) merge into tabs.
        window.tabbingIdentifier = n.tabGroup ?? "boink-window"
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
            guard value == "false" else { return show(page) }
            // A recovery sheet holds a quit: it would be out of sight with the window, so it is
            // shown again elsewhere (`presentLostTexts`).
            lostTextsLeave(window)
            window.orderOut(nil)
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
            page.opening = Host.windowSize(attrs["size"], "size").map { StoredSize($0) }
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
            return frame.clamp(page.opening?.size ?? current)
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
        if !page.restored { place(page, attrs["position"] ?? "system") }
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

    /// Where a window opens: `system` centres the first window and cascades each later one
    /// from the one before, `centered` centres it, `at X Y` puts its top-left at a point from the main
    /// screen's top-left.
    private func place(_ page: Page, _ word: String) {
        let window = page.window
        switch word {
        case "system":
            // From the window that opened last and is on the screen: just below and right of
            // its top-left (`cascadeTopLeft` with zero moves nothing and gives that point).
            if let previous = pages.last(where: { $0 !== page && $0.opened && $0.window.isVisible }) {
                _ = window.cascadeTopLeft(from: previous.window.cascadeTopLeft(from: .zero))
            } else {
                window.center()
            }
        case "centered":
            window.center()
        default:
            let parts = word.split(separator: " ")
            guard parts.count == 3, parts[0] == "at", let x = Int32(parts[1]), let y = Int32(parts[2]) else { fatal("position \(word) is not system, centered or at X Y") }
            let screen = NSScreen.screens.first?.frame ?? .zero
            window.setFrameTopLeftPoint(NSPoint(x: screen.minX + CGFloat(x), y: screen.maxY - CGFloat(y)))
        }
    }

    /// Show `page`'s window: in front, and the key window unless a run is driven (a driven run
    /// never takes the focus, so `raise` keeps the order itself).
    func show(_ page: Page) {
        windowShown = true
        raise(page)
        if driven { page.window.orderFrontRegardless() } else { page.window.makeKeyAndOrderFront(nil) }
    }

    /// `page`'s window came to the front.
    func raise(_ page: Page) {
        raised.removeAll { $0 === page }
        raised.append(page)
        // The menu bar shows the key window's `menu-bar` (Menus.swift).
        menusDirty = true
    }

    /// The key window's page: the window that came to the front last and is still open and on
    /// the screen, else the main window.
    var keyPage: Page {
        let all = windowPages
        return raised.last { p in p.window.isVisible && all.contains { $0 === p } } ?? main
    }

    /// The page of the `<window>` that `n` is in, through its dialogs and sheets; nil outside
    /// every window.
    func windowPage(of n: Node) -> Page? {
        var cursor: Node? = n
        while let c = cursor {
            if c.name == Host.windowName { return page(of: c) }
            cursor = c.parent
        }
        return nil
    }

    /// A `shortcut` or a `menu-bar` in a window counts while that window is the key window; one
    /// outside every window counts in each.
    func inKeyWindow(_ n: Node) -> Bool {
        guard let page = windowPage(of: n) else { return true }
        return page === keyPage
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

    /// The close button, Mod+W or File > Close Window (`boink_engine_close_action`): a
    /// `<window>` with `onclose` hears the request and stays; an edited window without it, and
    /// the main window while a leave guard is mounted, ask "Discard unsaved changes?" first;
    /// any other window closes. A window with a recovery sheet (TextEditing.swift), a dialog or a
    /// sheet stays and hears nothing.
    func closeAsked(_ page: Page) -> Bool {
        if holdsLostText(page.window) || holdsModal(page.window) { return false }
        let flags = windowFlags(page, main: page === main)
        switch boink_engine_close_action(flags, boink_engine_leave_guards()) {
        case UInt32(BOINK_CLOSE_EVENT):
            if let n = page.node { post("close", at: n, text: "close") }
            return false
        case UInt32(BOINK_CLOSE_ASK):
            askDiscard(page) { [weak self] discard in
                guard discard, let self else { return }
                // The changes are gone with the main window: the quit that follows holds nothing.
                // With a status item, no quit follows.
                if page === self.main && (self.pages.count > 1 || !self.keepsRunning()) { self.leavingFree = true }
                self.closeDiscarded(page)
            }
            return false
        default:
            // The main window (only it has a close button without `onclose`): the app ends,
            // also while other windows are open.
            if pages.count > 1 { quitAfterMainClose() }
            return true
        }
    }
}

// MARK: - The close guard and the quit (design 0010 mac-shell 3.9, step MS-L1)

/// The host's sheet "Discard unsaved changes?" on a window, with Discard and Cancel. Escape
/// is Cancel.
final class DiscardQuestion {
    static let message = "Discard unsaved changes?"

    let alert = NSAlert()
    let page: Page

    init(page: Page) {
        self.page = page
        alert.messageText = DiscardQuestion.message
        alert.informativeText = "Your changes will be lost."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Discard").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
    }

    /// The button with `title` (a spec run's `answer-question`).
    func button(_ title: String) -> NSButton? { alert.buttons.first { $0.title == title } }
}

extension Host {
    /// The pages in mount order: the `<window>` pages, else the implicit one. The first is the
    /// main window.
    var windowPages: [Page] { pages.isEmpty ? [implicit!] : pages }

    /// The `BOINK_WIN_*` flags of `page` for engine/lifecycle.zig.
    func windowFlags(_ page: Page, main isMain: Bool) -> UInt32 {
        var flags: UInt32 = 0
        if isMain { flags |= UInt32(BOINK_WIN_MAIN) }
        if page === keyPage { flags |= UInt32(BOINK_WIN_KEY) }
        if let n = page.node {
            if n.listeners["close"] != nil { flags |= UInt32(BOINK_WIN_ONCLOSE) }
            if n.attrs["edited"] == "true" { flags |= UInt32(BOINK_WIN_EDITED) }
            if n.attrs["visible"] == "false" { flags |= UInt32(BOINK_WIN_HIDDEN) }
        }
        // A sheet: a `<dialog>` or `<sheet>`, the app's file panel, a recovery sheet or the
        // Discard question.
        if holdsModal(page.window) || page.window.attachedSheet != nil || question?.page === page { flags |= UInt32(BOINK_WIN_ASKING) }
        flags |= quitMarks?[ObjectIdentifier(page)] ?? 0
        return flags
    }

    /// The batch's end: the main window shows the edited dot while a leave guard is mounted,
    /// else its `edited`.
    func showEdited() {
        let page = main
        page.window.isDocumentEdited = page.node?.attrs["edited"] == "true" || boink_engine_leave_guards() > 0
    }

    /// The sheet "Discard unsaved changes?" on `page`'s window; `answer` gets true for Discard.
    func askDiscard(_ page: Page, _ answer: @escaping (Bool) -> Void) {
        let q = DiscardQuestion(page: page)
        question = q
        q.alert.beginSheetModal(for: page.window) { [weak self] response in
            // After the sheet has ended, so the window has no attached sheet any more.
            DispatchQueue.main.async {
                if self?.question === q { self?.question = nil }
                answer(response == .alertFirstButtonReturn)
            }
        }
    }

    /// `applicationShouldTerminate`: the first step of the quit (`boink_engine_quit_step`). With
    /// nothing edited the app ends now; else the quit goes on between turns (`stepQuit`) and
    /// ends with `NSApp.reply(toApplicationShouldTerminate:)`.
    func quitAsked() -> NSApplication.TerminateReply {
        // The quit waits for its work already.
        if finishing != nil { return .terminateLater }
        if leavingFree { return waitsForWork() ? .terminateLater : .terminateNow }
        // A quit is under way already: it gives the answer.
        if quitMarks != nil { return .terminateLater }
        quitMarks = [:]
        switch stepQuit() {
        case true?:
            quitMarks = nil
            return waitsForWork() ? .terminateLater : .terminateNow
        case false?:
            quitMarks = nil
            return .terminateCancel
        case nil:
            return .terminateLater
        }
    }

    /// The steps of the quit under way until one waits: true when the app may end, false when
    /// the quit stops, nil while it waits for the user or the app.
    @discardableResult
    func stepQuit() -> Bool? {
        let all = windowPages
        let flags = all.enumerated().map { windowFlags($0.element, main: $0.offset == 0) }
        var index: UInt32 = 0
        let next = flags.withUnsafeBufferPointer { boink_engine_quit_step($0.baseAddress, $0.count, boink_engine_leave_guards(), &index) }
        switch next {
        case UInt32(BOINK_QUIT_DONE):
            quitLine(!quitWithoutWork && boink_engine_quit_work() > 0 ? "quit: finishing work" : "quit: done")
            return true
        case UInt32(BOINK_QUIT_EVENT):
            let page = all[Int(index)]
            markQuit(page, UInt32(BOINK_WIN_ASKED))
            show(page)
            quitLine("quit: event")
            if let n = page.node { post("close", at: n, text: "quit") }
            // After the turn of the event: the app unmounted the window, saved, opened a sheet
            // or kept the changes.
            DispatchQueue.main.async { [weak self] in self?.continueQuit() }
            return nil
        case UInt32(BOINK_QUIT_ASK):
            let page = all[Int(index)]
            markQuit(page, UInt32(BOINK_WIN_ASKED))
            show(page)
            quitLine("quit: ask \"\(DiscardQuestion.message)\"")
            askDiscard(page) { [weak self] discard in
                if discard { self?.markQuit(page, UInt32(BOINK_WIN_DISCARDED)) }
                self?.continueQuit()
            }
            return nil
        case UInt32(BOINK_QUIT_WAIT):
            // The window's sheet, dialog or panel: the next step when it ends.
            quitLine("quit: waiting")
            let window = all[Int(index)].window
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: window, queue: .main) { [weak self] _ in
                if let token { NotificationCenter.default.removeObserver(token) }
                DispatchQueue.main.async { self?.continueQuit() }
            }
            return nil
        default:
            // CANCEL: the window that holds the quit comes into sight, also a hidden one.
            show(all[Int(index)])
            quitLine("quit: canceled")
            return false
        }
    }

    /// A step of the quit, in the transcript of the test build's step mode.
    private func quitLine(_ line: String) {
        #if BOINK_TEST
        if let out = Transcript.current, !out.spec { out.line(line) }
        #endif
    }

    private func markQuit(_ page: Page, _ flag: UInt32) {
        guard quitMarks != nil else { return }
        quitMarks![ObjectIdentifier(page), default: 0] |= flag
    }

    /// The next step of a quit that waited; at its end, the answer to AppKit.
    private func continueQuit() {
        guard quitMarks != nil, let done = stepQuit() else { return }
        quitMarks = nil
        if done && waitsForWork() { return }
        replyToQuit(done)
    }

    /// True when the quit must wait for `on_quit: Finish` work: `finishing` answers it later.
    func waitsForWork() -> Bool {
        if quitWithoutWork || boink_engine_quit_work() == 0 { return false }
        finishing = FinishingWork { [weak self] in
            self?.finishing = nil
            self?.quitLine("quit: done")
            self?.replyToQuit(true)
        }
        return true
    }

    private func replyToQuit(_ done: Bool) {
        #if BOINK_TEST
        if let take = takeQuitReply {
            take(done)
            return
        }
        #endif
        NSApp.reply(toApplicationShouldTerminate: done)
    }

    /// The window closes after Discard on its sheet.
    private func closeDiscarded(_ page: Page) {
        #if BOINK_TEST
        if let take = takeDiscardedClose {
            take(page)
            return
        }
        #endif
        page.window.close()
        if pages.count > 1 { quitAfterMainClose() }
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

// MARK: - Keep running and reopen (design 0010 mac-shell 3.10, step MS-H1)

extension Host {
    var hasWindowInSight: Bool { windowPages.contains { $0.window.isVisible } }

    /// Whether the app stays with no window in sight (`boink_engine_keep_running`).
    func keepsRunning() -> Bool {
        let flags = windowPages.enumerated().map { windowFlags($0.element, main: $0.offset == 0) }
        let items = UInt32(statusItems.count)
        return flags.withUnsafeBufferPointer { boink_engine_keep_running($0.baseAddress, $0.count, items, hasDockIcon ? 1 : 0) } != 0
    }

    /// A click on the Dock icon, or a second open of the app: each `<boink:window
    /// event="reopen">` hears it, one turn each. A subscription whose block is gone is dropped.
    func reopen() {
        let data = Array("reopen".utf8)
        for key in reopenSubs where !halted && reopenSubs.contains(key) {
            let block = key.block, index = key.index
            let ran = turn(.timer) { data.withUnsafeBufferPointer { boink_engine_fire(block, index, $0.baseAddress, $0.count) } }
            if ran == 0 { reopenSubs.removeAll { $0 == key } }
        }
        drain()
    }
}

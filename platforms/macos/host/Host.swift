// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The Swift host of the macOS platform (docs/TEMPLATE_TARGETS.md 3.5; step M1 of the
// macOS parity plan): the `Host` class the taken view files extend, the node mirror
// (`Node`), the turns into the Zig engine adapter (`boink_engine.h`, imported as the
// module `BoinkEngine`), and the host callbacks the adapter calls.
//
// The Zig library owns the model, the engine and every Roc call; this host owns the
// run loop and the AppKit views. A turn is one mutating entry (`boink_engine_start`,
// `_dispatch`, `_fire`, `_timer`), then the op buffer applied in order by the applier
// (Applier.swift), then `boink_engine_ops_clear`.
//
// Changed from upstream host/Host.swift, host/Model.swift and host/Runtime.swift: the
// root page layout, `fatal` and the shape of `Node` are theirs; the command stream, its
// reader, the effect tables and the Roc runtime symbols are gone (the adapter defines
// `roc_alloc` and the rest), and an event goes to a block's handler (C5). The app's
// entry is App.swift. A test build (`swiftc -D BOINK_TEST`, scripts/macos.sh host test)
// adds the step mode of test/Steps.swift through the `#if BOINK_TEST` parts here; a
// release build has none of them.

import AppKit
import BoinkEngine

// MARK: - Run state

/// Whether this run is driven by a spec's steps (`BOINK_SPEC`, step M3) or a test
/// build's step list (`BOINK_STEPS`, test/Steps.swift) rather than a person. A driven
/// run never shows an alert or takes focus.
let driven = ProcessInfo.processInfo.environment["BOINK_SPEC"] != nil || ProcessInfo.processInfo.environment["BOINK_STEPS"] != nil

/// `BOINK_TIMING=N` (any build, the benchmark notes tests/macos/bench.md): each turn's engine,
/// apply and layout time and its record count go to stderr (`boink-timing:` lines), and the
/// app quits after turn N (0: it does not). Unset, a turn reads this constant and nothing else.
let turnTiming: Int? = ProcessInfo.processInfo.environment["BOINK_TIMING"].map { Int($0) ?? 0 }

/// Whether a turn reads the clock: always in a test build (its step mode's `Probe`),
/// else only with `BOINK_TIMING`.
#if BOINK_TEST
let timed = true
#else
let timed = turnTiming != nil
#endif

/// A line for the log (`Host.log!`, `dbg`, a failed `expect`, a convention report):
/// stderr, or in a test build's step mode the transcript.
func logLine(_ line: String) {
    #if BOINK_TEST
    if let transcript = Transcript.current {
        if line.hasPrefix("check:") || line.hasPrefix("expect failed:") { transcript.violations += 1 }
        if transcript.spec { fputs("\(line)\n", __stderrp) } else { transcript.line(line) }
        return
    }
    #endif
    fputs("\(line)\n", __stderrp)
}

/// Set once the app is stopping on an error: no further turn runs, so the alert's modal
/// loop cannot enter the engine again from a timer or a queued event.
var halted = false

/// Stop on an error: print it, show it in an alert (not in a driven run, which must
/// never block), then exit non-zero. An engine failure arrives here from inside an
/// engine call (`boink_host_fatal`), so nothing after it calls the engine again.
func fatal(_ message: String) -> Never {
    #if BOINK_TEST
    // In the step mode the error ends the transcript, as on the Linux test host.
    if let transcript = Transcript.current {
        transcript.line("fatal: \(message)")
        transcript.flush()
        exit(3)
    }
    #endif
    fputs("boink-macos: \(message)\n", __stderrp)
    if !halted, !driven, Thread.isMainThread {
        halted = true
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "\(ProcessInfo.processInfo.processName) stopped"
        alert.informativeText = message
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    halted = true
    exit(1)
}

private func utf8(_ bytes: UnsafePointer<UInt8>?, _ len: Int) -> String {
    guard let bytes, len > 0 else { return "" }
    return String(decoding: UnsafeBufferPointer(start: bytes, count: len), as: UTF8.self)
}

// MARK: - Host callbacks (boink_engine.h)

/// An engine failure, a Roc crash, a Zig panic, or no memory.
@_cdecl("boink_host_fatal")
public func boinkHostFatal(_ msg: UnsafePointer<UInt8>?, _ len: Int) -> Never {
    fatal(utf8(msg, len))
}

/// A log line: level 0 `Host.log!`, 1 `dbg`, 2 a failed `expect`.
@_cdecl("boink_host_log")
public func boinkHostLog(_ level: UInt32, _ msg: UnsafePointer<UInt8>?, _ len: Int) {
    let tag: String
    switch level {
    case 0: tag = "log"
    case 1: tag = "dbg"
    default: tag = "expect failed"
    }
    // A task's log line comes on its fiber (the main thread): what it autoreleases goes
    // in a pool of its own, which never stays open across a fiber switch.
    autoreleasepool { logLine("\(tag): \(utf8(msg, len))") }
}

/// The time in ms since the Unix epoch, the task scheduler's clock (sleeps, `io.now!`):
/// the fake clock in the step mode. Called on the main thread, also from a task's fiber.
@_cdecl("boink_host_now")
public func boinkHostNow() -> Int64 {
    #if BOINK_TEST
    if let clock = FakeClock.current { return clock.now }
    #endif
    return Host.nowMs()
}

// MARK: - Parts later steps fill

/// The screen a driven run's window is on, the same on every Mac (`windowRoom`,
/// Views.swift): room for 1440 x 840 points of content. The spec runner (M3) may set it.
enum SpecScreen {
    static var room = NSSize(width: 1440, height: 840)
}

/// Count one piece of AppKit work for the step mode's `expect-appkit` (step M17): views
/// made, constraints activated, table row updates, text sets. The body is empty outside a
/// test build, so a release build has no counter code.
@inline(__always)
func appkitCount(_ name: String, _ by: Int = 1) {
    #if BOINK_TEST
    if Probe.counting { Probe.current?.appkit[name, default: 0] += by }
    #endif
}

/// Benchmark hooks of the upstream views (`Bench.now()`, `Kind`). The M17 counters are `appkitCount` in the test build; `Host.bench` is always nil.
final class Bench {
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// What started an operation.
    enum Kind { case mount, event, hover, timer, scroll }

    /// When the input that started the current operation happened.
    var eventTime: Double?

    /// A pointer move AppKit delivered at `time`.
    func moved(_ time: Double) {}
}

// MARK: - The node mirror

/// A view's own content hugging and compression resistance, before any `width`,
/// `height` or `squeeze` attribute changed them.
struct Natural {
    let hugWidth: NSLayoutConstraint.Priority
    let hugHeight: NSLayoutConstraint.Priority
    let resist: NSLayoutConstraint.Priority
}

/// A handler of a node: the index of its HANDLER record in the node's template (the
/// `handler` of `boink_engine_dispatch`) and its mode bits (`BOINK_MODE_*`).
struct Listener {
    let handler: UInt32
    let mode: UInt32
}

/// One node of a mounted block (a CLONE record makes them), or the root container.
final class Node {
    enum Kind { case element(String), text, comment }

    let kind: Kind
    /// The node handle (boink_engine.h: block base + proto index; 0 the root).
    var id: UInt32?
    /// The handle of the block whose CLONE made the node (64 bits): its events go to that block.
    var block: UInt64?
    var text = ""
    var attrs: [String: String] = [:]
    /// The attributes of the node's proto (its ATTRDEF records), in order: their names
    /// and codes. `attrs` holds the values of those that are set.
    var defs: [AttrDef] = []
    /// Event name to handler, from the HANDLER records of the node's proto.
    /// The selection the app has of this node's editor (Selection.swift).
    var toldSelection: String?
    var listeners: [String: Listener] = [:]
    /// How its view hugged and resisted when it was made (Views.swift).
    var natural: Natural?
    /// The parent, held strongly; `detach` and `Host.forget` let go of it.
    var parent: Node?
    /// A `list`'s or `tiles`' lazy each (the LAZY record of its slot, WN); nil for any other node.
    var lazyEach: LazyList?
    /// A top-level node of a block that was removed and waits for its outro (LEAVE, until its REMOVE or REVIVE).
    var leaving = false
    /// Whether the node is in the host's `dirty` list.
    var marked = false
    /// A `window`'s `tabbingIdentifier`: the template and proto it was cloned from.
    var tabGroup: String?
    /// The children, in order.
    private(set) var children: [Node] = []
    var view: NSView?

    init(_ kind: Kind) { self.kind = kind }

    var name: String? { if case .element(let n) = kind { return n } else { return nil } }

    var textContent: String {
        switch kind {
        case .text: return text
        case .comment: return ""
        // The items of a menu and the content of a popover are not text of the view around it,
        // nor are a dialog's, a sheet's and a toolbar's.
        case .element: return children.reduce(into: "") { if !Host.holdsMenu($1) && $1.name != Host.toolbarName && !Host.isModal($1) && $1.name != Host.popoverName { $0 += $1.textContent } }
        }
    }

    func append(_ child: Node) { insert(child, before: nil) }

    /// The index of `child` among the children, searched from both ends at once. A
    /// list's rows go in before its last child (the each's anchor) and a batch removes
    /// them from either end, so these finds take a step or two; a search from the front
    /// took one step per row before it, O(n²) for a batch of n rows.
    func index(of child: Node) -> Int? {
        var low = 0, high = children.count - 1
        while low <= high {
            if children[high] === child { return high }
            if children[low] === child { return low }
            low += 1
            high -= 1
        }
        return nil
    }

    /// Insert `child` before `before` (one of this node's children), or last.
    func insert(_ child: Node, before: Node?) {
        child.detach()
        child.parent = self
        if let before, before.parent === self, let at = index(of: before) {
            children.insert(child, at: at)
        } else {
            children.append(child)
        }
    }

    func detach() {
        guard let parent else { return }
        if let at = parent.index(of: self) { parent.children.remove(at: at) }
        self.parent = nil
    }

    /// Take the children in `range` out, in one step (the caller forgets them).
    func removeChildren(_ range: ClosedRange<Int>) {
        for child in children[range] { child.parent = nil }
        children.removeSubrange(range)
    }

    /// Drop every child (the caller forgets them).
    func removeAllChildren() {
        for child in children { child.parent = nil }
        children = []
    }

    func walk(_ visit: (Node) -> Void) {
        visit(self)
        for child in children { child.walk(visit) }
    }
}

// MARK: - The pages

/// A size that a type keeps: a stored NSSize (or CGFloat) makes Swift emit field metadata
/// naming CGFloat, an overlay symbol (scripts/macos-overlay-check.sh).
struct StoredSize: Equatable {
    var width = 0.0
    var height = 0.0

    init() {}
    init(_ size: NSSize) { (width, height) = (Double(size.width), Double(size.height)) }

    var size: NSSize { NSSize(width: width, height: height) }
}

/// One window of the app and its page: a scroll view over the document that holds the root
/// stack, which scrolls only when the window is smaller than its content needs. The implicit
/// window's root stack is the root node's view; a `<window>` element's is its own view
/// (Windows.swift).
final class Page: NSObject, NSWindowDelegate {
    let window: NSWindow
    /// The `window` element; nil for the implicit window.
    let node: Node?
    let page = NSScrollView()
    let document = FlippedView()
    /// Whether the last sync found a scroll area or list in the page (the window then stops
    /// growing to fit its content).
    var flexible = false
    /// A `<window>`: whether it was placed and shown (its first sync), whether its size is the
    /// user's (it opened at `size` or at a remembered frame, so it never fits its content), the
    /// zoom the user asked for, and the last state it reported (`onstate`).
    var opened = false
    var userSized = false
    /// Until the first sync: whether the window took a remembered frame, else its `size`.
    var restored = false
    var opening: StoredSize?
    var zoomed = false
    var reported = ""
    weak var host: Host?

    init(window: NSWindow, stack: NSStackView, node: Node?, host: Host) {
        self.window = window
        self.node = node
        self.host = host
        super.init()
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = ContentView()
        content.host = host
        page.hasVerticalScroller = true
        page.hasHorizontalScroller = true
        page.autohidesScrollers = true
        page.drawsBackground = false
        page.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        page.documentView = document
        content.addSubview(page)
        let clip = page.contentView
        // Below the priority that holds a window's size (500), so filling never resizes
        // the window, and below a view's compression resistance (750): what cannot
        // shrink makes the document taller than the window, and the page scrolls it.
        let fillWidth = document.widthAnchor.constraint(equalTo: clip.widthAnchor)
        let fillHeight = document.heightAnchor.constraint(equalTo: clip.heightAnchor)
        fillWidth.priority = .init(490)
        fillHeight.priority = .init(490)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: content.topAnchor),
            page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            page.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualTo: clip.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
            fillWidth, fillHeight,
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
        ])
        window.contentView = content
        // Tab follows the page: AppKit computes the key view loop again when views come and go
        // (a row, a {#key} block). Set once; the content view is never replaced.
        window.autorecalculatesKeyViewLoop = true  // key view loop (tab-mutant)
        window.delegate = self
    }

    // The window's own events (Windows.swift). A screen change sizes the window again, between
    // turns: AppKit may report it from inside a resize the host itself made.
    func windowDidChangeScreen(_ note: Notification) { DispatchQueue.main.async { self.host?.refit() } }
    func windowDidBecomeMain(_ note: Notification) { host?.windowActivated(self, true) }
    func windowDidResignMain(_ note: Notification) { host?.windowActivated(self, false) }
    // A `menu-bar` of a window counts while that window is the key window (Menus.swift), and so
    // does a `shortcut` (Shortcuts.swift).
    func windowDidBecomeKey(_ note: Notification) {
        host?.raise(self)
        host?.syncMenuBar()
    }
    func windowDidResignKey(_ note: Notification) { host?.syncMenuBar() }
    func windowDidMiniaturize(_ note: Notification) { host?.reportState(self) }
    func windowDidDeminiaturize(_ note: Notification) { host?.reportState(self) }
    func windowDidEnterFullScreen(_ note: Notification) { host?.reportState(self) }
    func windowDidExitFullScreen(_ note: Notification) { host?.reportState(self) }

    /// AppKit's standard frame can equal the frame of a window that fits its content, so the
    /// zoom is the page's own record, not `isZoomed`.
    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        zoomed.toggle()
        return true
    }

    func windowDidResize(_ note: Notification) {
        // A resize by the user ends a zoom.
        if window.inLiveResize { zoomed = false }
        host?.reportState(self)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { host?.closeAsked(self) ?? true }
}

// MARK: - The host

final class Host: NSObject, NSTextFieldDelegate {
    /// The implicit window's page, and the page of each mounted `<window>` in mount order
    /// (Windows.swift). The main window is the first `<window>`, else the implicit one.
    private(set) var implicit: Page!
    var pages: [Page] = []
    var main: Page { pages.first ?? implicit! }
    var window: NSWindow { main.window }
    var page: NSScrollView { main.page }
    var document: FlippedView { main.document }
    /// The pages in the order their windows came to the front: the last one still open and
    /// visible is the key window (`keyPage`, Windows.swift).
    var raised: [Page] = []
    /// Set while `sync` lays the pages out: a window event then is queued (`post`).
    var syncing = false
    /// The root container: node handle 0, the window's content.
    let root = Node(.element("ui-vstack"))
    /// Every live node by handle.
    var nodes: [UInt32: Node] = [:]
    var byView: [ObjectIdentifier: Node] = [:]
    /// Nodes whose view needs its children or text refreshed after a batch.
    var dirty: [Node] = []
    /// Set while a batch is applied: an event that comes then is queued (`send`).
    var applying = false
    var queued: [(UInt64, UInt32, [UInt8])] = []
    /// The nodes under the pointer that listen for `hover`, outermost first (Hover.swift).
    var hovered: [Node] = []
    /// The compositions of an input method under way, by node (TextEditing.swift).
    var compositions: [ObjectIdentifier: TextEditing] = [:]
    /// The selection observer of `selection` and `selectionchange` is set (Selection.swift).
    var watchingSelections = false
    /// The recovery sheets of removed fields that composed, in order (TextEditing.swift).
    var lostTexts: [LostText] = []
    /// The mounted `dialog` and `sheet` elements, in mount order (Dialogs.swift).
    var modals: [Modal] = []
    /// The close guard and the quit (Windows.swift, engine/lifecycle.zig): the sheet "Discard
    /// unsaved changes?" while it is open; the windows the quit under way asked, by page
    /// (`BOINK_WIN_ASKED`, `_DISCARDED`), nil with no quit under way; and whether the user
    /// discarded the changes of a closed window, so the quit that follows holds nothing.
    var question: DiscardQuestion?
    var quitMarks: [ObjectIdentifier: UInt32]?
    /// The quit that waits for `on_quit: Finish` work (App.swift), and whether a quit must not
    /// wait for it.
    var finishing: FinishingWork?
    var quitWithoutWork = false
    var leavingFree = false
    /// Upstream hook for benchmark counters; always nil here (see `appkitCount`).
    let bench: Bench? = nil
    /// The local monitor of key downs (`listenForShortcuts`, Shortcuts.swift), and the number
    /// of key downs it has seen (a spec run checks that its key reached it).
    var keyMonitor: Any?
    var keysHeard = 0
    /// Whether a `shortcut` took the last key the matcher heard.
    var keyTaken = false
    /// The local monitor of mouse, wheel, pinch and pen events, the observer of the window's resign, and
    /// what the pointer keeps between events (Pointer.swift).
    var pointerMonitor: Any?
    /// The router (RT6, Router.swift): the swipe monitor, and the scroll positions of the entries.
    var swipeMonitor: Any?
    let scrolling = RouterScroll()
    var resignObserver: NSObjectProtocol?
    var pointers = PointerState()
    /// Layout constraints the host made for a view, by view and purpose.
    var constraints: [ObjectIdentifier: [String: NSLayoutConstraint]] = [:]
    /// Views a framed stack places by frame (Frames.swift).
    var framedViews = Set<ObjectIdentifier>()
    /// The views of the `flow` and `grid` elements (Layouts.swift).
    let flowViews = NSHashTable<FlowView>.weakObjects()
    /// The `<split>` views, whose `first-size` the end of a sync sets (Panes.swift).
    let splitViews = NSHashTable<SplitBox>.weakObjects()
    /// Whether an attribute that can move or resize a view changed since the last
    /// layout pass (`sync`).
    var relayout = false
    /// Whether a `menu-bar` changed since the bar was made (Menus.swift).
    var menusDirty = false
    /// The mounted `status-item`s in the order in which they came, and the Dock tile
    /// (StatusItems.swift).
    var statusItems: [StatusItem] = []
    let dockTile = DockTile()
    /// Set when a window is shown: `chooseMenuItem` reads it.
    var windowShown = false
    /// The mounted `popover` elements, in mount order (Popovers.swift).
    var popovers: [Popover] = []
    /// The mounted `toolbar` elements, in mount order (Toolbar.swift).
    var toolbars: [Toolbar] = []
    #if BOINK_TEST
    /// The search fields that edited before the batch that applies now (`noteSearchFocus`).
    var watchedSearches: [NSSearchField] = []
    #endif
    /// The mounted `panes` elements, in mount order (Panes.swift).
    var panesList: [Panes] = []

    // The applier's state (Applier.swift).
    /// The TEMPLATE records by template number.
    var templates: [UInt32: Template] = [:]
    /// The top-level nodes of the batch's CLONE records: they get their views at the
    /// batch's end (C1).
    var fresh: [Node] = []
    /// One-shot timers by TIMER id, and subscription sources by SUB block and index.
    var timers: [UInt32: Timer] = [:]
    var sources: [SourceKey: Timer] = [:]
    /// The `media` subscriptions by SUB block and index (`prefers-color-scheme`, step M20a, and the
    /// accessibility features of MV-SV20): the feature, and the keyword each was told last (empty:
    /// not yet).
    var media: [SourceKey: MediaSub] = [:]
    /// The observer of the accessibility display options (`reportMedia` on a change).
    var accessibilityObserver: NSObjectProtocol?
    #if BOINK_TEST
    /// The spec mode's `host-event "media"` values of the accessibility features, which win over
    /// the system's (the feature's keyword, by its name).
    var mediaOverride: [String: String] = [:]
    #endif
    /// The `<boink:region>` subscriptions, each with the region it was told last (Region.swift).
    var regions: [SourceKey: String] = [:]
    /// The `storage` subscriptions by SUB block and index (`View.persist`: `AREA\tKEY`). Another
    /// process's change of the suite fires those of its keys (`reportStorage`, Files.swift); the
    /// process's own writes fire none.
    var storageSubs: [SourceKey: String] = [:]
    /// The `notification` subscriptions (`<boink:notification>`) in SUB order (Notify.swift).
    var clickSubs: [SourceKey] = []
    /// The `<boink:window event="reopen">` subscriptions in SUB order (`reopen`, Windows.swift).
    var reopenSubs: [SourceKey] = []
    /// The `paste` subscriptions in SUB order (the newest gets a paste) and the `open`
    /// subscriptions (Paste.swift).
    var pasteSubs: [SourceKey] = []
    var openSubs: [SourceKey] = []
    /// ST9: whether this host observes the key `storageKey` of the defaults (KVO, `observeValue`),
    /// and whether a change came that `drain` did not report yet.
    var storageObserved = false
    var storageDirty = false
    /// The depth of engine entries that run now (`turn`): `drain` reports no storage change
    /// inside one, because the engine is not reentrant.
    var engineDepth = 0
    /// The `title` subscriptions (`<boink:title>`, RT10) by SUB block and index in SUB order: the
    /// last one is the window's title, and `titleBase` is the title before the first.
    /// A stopped title stays in its place until the batch ends: the title that starts next in the batch
    /// (the same node remounted by a change of its text) takes that place (`titleGone`).
    var titles: [(key: SourceKey, text: String, alive: Bool)] = []
    var titleGone: Int?
    var titleBase = ""
    var appearanceObserver: NSKeyValueObservation?
    /// The display link of the frame loop (`main.game`; FrameLoop.swift).
    lazy var frames = FrameDriver(self)
    /// The devices of the frame loop (Devices.swift), and the life of the app for its sounds (Parts.swift).
    lazy var devices = DeviceInput(self)
    private var life: AppLife?
    /// The animation player (Anim.swift).
    lazy var anim = AnimPlayer(self)
    /// The drawing surfaces whose shader attributes the batch wrote (Drawing.swift).
    var dirtySurfaces: [DrawingSurface] = []
    /// Whether `boink_engine_start` ran, and whether `stop` did.
    var started = false
    var stopped = false
    /// The last batch's apply and layout time (s) and record count, and the turns timed
    /// so far (`turnTiming`).
    var lastApply = 0.0, lastLayout = 0.0, lastRecords = 0, timedTurns = 0

    #if BOINK_TEST
    /// The step mode's record counts and fake clock (test/Steps.swift); nil otherwise.
    var probe: Probe?
    var fakeClock: FakeClock?
    /// A spec run takes the quit's answer and the close of a window after Discard
    /// (Windows.swift), so that the run goes on.
    var takeQuitReply: ((Bool) -> Void)?
    var takeDiscardedClose: ((Page) -> Void)?
    /// A spec run takes the end of the app when its last `<window>` goes (Windows.swift).
    var takeAppEnd: (() -> Void)?
    #endif

    init(window: NSWindow) {
        super.init()
        root.id = 0
        nodes[0] = root
        let stack = NSStackView()
        stack.orientation = .vertical
        root.view = stack
        // The app's root element fills the window.
        for (name, value) in [("spacing", "12"), ("padding", "20 20 20 20"), ("align", "fill")] { setAttr(root, name, value) }
        implicit = Page(window: window, stack: stack, node: nil, host: self)
        listenForShortcuts()
        listenForPointers()
        listenForSwipes()
        // The answers of HTTP requests enter the engine as turns of this host (Http.swift).
        http.host = self
        // The app's appearance, set by the system or forced (`NSApp.appearance`): each `media`
        // subscription is told on a change, between turns.
        appearanceObserver = NSApp?.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.drain() }
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.drain() }
        watchRegion()
        // ST9: the local store is the defaults' dictionary, and another process may write it.
        // KVO of the key, not `UserDefaults.didChangeNotification`: that notification is posted
        // only for changes made in this process, synchronously on the writing thread (inside
        // the engine call that wrote), and never for another process's write.
        if storageKept {
            storageDefaults.addObserver(self, forKeyPath: storageKey, options: [], context: nil)
            storageObserved = true
        }
    }

    /// ST9: KVO of the key `storageKey` of the defaults. It comes for this process's own write
    /// (synchronously, on the main thread, inside the engine call of `boink_host_storage_write`)
    /// and for another process's write (`defaults write`, another app of the suite; on any
    /// thread). It only marks the store on the main thread; the next `drain` between turns
    /// reports it (the one after the current turn, or the one asked for here). So no change
    /// enters the engine during a turn, and the writes of one turn give one report.
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        guard keyPath == storageKey, (object as? UserDefaults) === storageDefaults else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
            return
        }
        let mark = { [weak self] in
            guard let self, !self.stopped, !self.storageDirty else { return }
            self.storageDirty = true
            DispatchQueue.main.async { [weak self] in self?.drain() }
        }
        if Thread.isMainThread { mark() } else { DispatchQueue.main.async(execute: mark) }
    }

    /// `dark` or `light`: the appearance of the app.
    static func scheme() -> String {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
    }

    /// The `media` subscription of one feature: the keyword of the setting now, `dark` or `light`
    /// for the appearance, `reduce` or `no-preference` for reduced motion (`Anim.reduced`), and
    /// the accessibility display options of NSWorkspace for the rest.
    struct MediaSub {
        let feature: String
        var told: String
    }

    func mediaWord(_ feature: String) -> String {
        #if BOINK_TEST
        if let word = mediaOverride[feature] { return word }
        #endif
        let workspace = NSWorkspace.shared
        switch feature {
        case "prefers-reduced-motion":
            return anim.reduced ? "reduce" : "no-preference"
        case "prefers-contrast":
            return workspace.accessibilityDisplayShouldIncreaseContrast ? "more" : "no-preference"
        case "prefers-reduced-transparency":
            return workspace.accessibilityDisplayShouldReduceTransparency ? "reduce" : "no-preference"
        case "inverted-colors":
            return workspace.accessibilityDisplayShouldInvertColors ? "inverted" : "none"
        default:
            return Host.scheme()
        }
    }

    /// Tell each `media` subscription its feature's keyword when it differs from what it was told
    /// last (the first time always), one turn each. A subscription whose block is gone is dropped.
    func reportMedia() {
        for key in media.keys.sorted() where !halted {
            guard let sub = media[key] else { continue }
            let now = mediaWord(sub.feature)
            if now == sub.told { continue }
            media[key]?.told = now
            let block = key.block, index = key.index
            let data = Array(now.utf8)
            let ran = turn(.timer) { data.withUnsafeBufferPointer { boink_engine_fire(block, index, $0.baseAddress, $0.count) } }
            if ran == 0 { media.removeValue(forKey: key) }
        }
    }

    // MARK: Turns

    /// `boink_engine_start` with the app's flags, then its batch. Once, after the window
    /// exists. `check`: the convention check (`BOINK_START_CHECK`, spec runs).
    func start(flags: String, check: Bool = false) {
        let bytes = Array(flags.utf8)
        let startFlags: UInt32 = check ? UInt32(BOINK_START_CHECK) : 0
        started = true
        life = AppLife(window)
        turn(.mount) {
            bytes.withUnsafeBufferPointer { boink_engine_start($0.baseAddress, $0.count, startFlags) }
            return 1
        }
        drain()
        focusFirstKeyView()  // key view loop (tab-mutant)
    }

    /// The first view of the page that Tab reaches takes the focus, as in a native window at
    /// launch (a text field; with full keyboard access, any control): the window's initial first
    /// responder, and its first responder now, since the step mode shows the window before the start.
    func focusFirstKeyView() {
        var first: NSView?
        root.walk { n in
            guard first == nil, let view = n.view else { return }
            let key = (view as? NSScrollView)?.documentView ?? view
            if key.canBecomeKeyView { first = key }
        }
        guard let first else { return }
        window.initialFirstResponder = first
        _ = window.makeFirstResponder(first)
    }

    /// Teardown, once: stop every timer and subscription source, then unmount and drop
    /// the engine's Roc values (`boink_engine_deinit`). No turn runs after it.
    func stop() {
        if stopped { return }
        stopped = true
        halted = true
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
        accessibilityObserver = nil
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
        if let swipeMonitor { NSEvent.removeMonitor(swipeMonitor) }
        swipeMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        if storageObserved { storageDefaults.removeObserver(self, forKeyPath: storageKey, context: nil) }
        storageObserved = false
        endLock()
        frames.stop()
        devices.stop()
        life?.stop()
        http.cancelAll()
        for timer in timers.values { timer.invalidate() }
        for source in sources.values { source.invalidate() }
        timers.removeAll()
        sources.removeAll()
        media.removeAll()
        regions.removeAll()
        clickSubs.removeAll()
        reopenSubs.removeAll()
        pasteSubs.removeAll()
        openSubs.removeAll()
        if started {
            // The unmount's records are not applied: the window is going.
            boink_engine_ops_clear()
            boink_engine_deinit()
            boink_engine_ops_clear()
        }
    }

    /// Run handler `handler` of block `block` with `payload`, one turn; queued while a
    /// batch is applied.
    func send(_ block: UInt64, _ handler: UInt32, _ payload: [UInt8], as kind: Bench.Kind = .event) {
        if halted { return }
        if applying { queued.append((block, handler, payload)); return }
        turn(kind) { Host.dispatchEntry(block, handler, payload) }
        drain()
    }

    /// Several events, one turn each and in order, with one layout pass after the last:
    /// a pointer move that leaves one element and enters another lays the window out once.
    func send(_ events: [(UInt64, UInt32, [UInt8])], as kind: Bench.Kind) {
        if halted || events.isEmpty { return }
        if applying { queued.append(contentsOf: events); return }
        for (i, (block, handler, payload)) in events.enumerated() {
            turn(kind, layout: i == events.count - 1) { Host.dispatchEntry(block, handler, payload) }
        }
        drain()
    }

    /// The events queued while a batch was applied, one turn each.
    func drain() {
        repeat {
            while !queued.isEmpty, !halted {
                let (block, handler, payload) = queued.removeFirst()
                turn(.event) { Host.dispatchEntry(block, handler, payload) }
            }
            // After the events: a new `media` subscription, or a change of the appearance.
            if !applying && !halted { reportMedia() }
            if !applying && !halted { reportRegions() }
            if !applying && !halted && engineDepth == 0 && storageDirty { reportStorage() }
            if !applying && !halted && engineDepth == 0 { deliverClicks() }
            if !applying && !halted && engineDepth == 0 { deliverOpens() }
        } while !queued.isEmpty && !halted
        // After the events: the pointer lock that `ctx.unlock_pointer!()` asked to end.
        if !applying && !halted { settlePointer() }
        // And what the app asked of the window: a route change, a URL to open, a focus (Router.swift).
        if !applying && !halted { settleAsks() }
    }

    /// `boink_engine_dispatch`: 1 when the handler ran, 0 when its block is gone.
    private static func dispatchEntry(_ block: UInt64, _ handler: UInt32, _ payload: [UInt8]) -> UInt32 {
        payload.withUnsafeBufferPointer { boink_engine_dispatch(block, handler, $0.baseAddress, $0.count) }
    }

    /// An AppKit event of `type` at `target`: the nearest node at or above it with a
    /// handler for `type` handles it, in that node's block. The payload is the
    /// schema's: `flag` as "true" or "false" (a checkbox's `change`), else `text`.
    func dispatch(_ type: String, at target: Node, text: String = "", flag: Bool? = nil) {
        var cursor: Node? = target
        while let node = cursor {
            if let listener = node.listeners[type] {
                guard let block = route(node) else { return }
                let payload = flag.map { $0 ? "true" : "false" } ?? text
                send(block, listener.handler, Array(payload.utf8))
                return
            }
            cursor = node.parent
        }
    }

    /// The block an event at `node` goes to: the block of the nearest node at or above
    /// it that a CLONE made.
    func route(_ node: Node) -> UInt64? {
        var cursor: Node? = node
        while let c = cursor, c.block == nil { cursor = c.parent }
        return cursor?.block
    }

    /// One mutating engine entry, then its batch (`apply`, Applier.swift), then a layout
    /// pass unless `layout` is false (a later turn of the same input lays out). `call`
    /// gives the entry's result (1: it ran; 0: dropped); so does `turn`.
    @discardableResult
    func turn(_ kind: Bench.Kind = .event, layout: Bool = true, _ call: () -> UInt32) -> UInt32 {
        if halted { return 0 }
        // The tasks run at the end of each entry, on fibers of the main thread: a task
        // that waits suspends while this pool is open, and resumes in a later entry's.
        let origin = page.contentView.bounds.origin
        scrolling.atTurnStart = (x: Double(origin.x), y: Double(origin.y))
        let began = timed ? Bench.now() : 0
        engineDepth += 1
        let ran = autoreleasepool { call() }
        engineDepth -= 1
        let engine = timed ? Bench.now() - began : 0
        #if BOINK_TEST
        if ran != 0 { probe?.ran() }
        probe?.engine += engine
        #endif
        apply(layout: layout)
        // A write may start the loop of `main.game` again, a turn of it may stop it.
        frames.sync()
        if let limit = turnTiming { reportTurn(kind, engine: engine, limit: limit) }
        return ran
    }

    /// The `boink-timing:` line of the turn that just ran (µs), and the quit after the
    /// last one (`turnTiming`).
    func reportTurn(_ kind: Bench.Kind, engine: Double, limit: Int) {
        timedTurns += 1
        func us(_ s: Double) -> Int { Int((s * 1_000_000).rounded()) }
        let name: String
        switch kind {
        case .mount: name = "mount"
        case .event: name = "event"
        case .hover: name = "hover"
        case .timer: name = "timer"
        case .scroll: name = "scroll"
        }
        fputs("boink-timing: turn \(timedTurns) \(name) engine_us \(us(engine)) apply_us \(us(lastApply)) layout_us \(us(lastLayout)) records \(lastRecords)\n", __stderrp)
        if limit > 0, timedTurns == limit { DispatchQueue.main.async { NSApp.terminate(nil) } }
    }

    /// A byte range of the batch's arena (`s1`, `s2` of a record) as text.
    static func string(_ strings: UnsafeBufferPointer<UInt8>, _ offset: UInt32, _ length: UInt32) -> String {
        let from = Int(offset), to = Int(offset) + Int(length)
        guard to <= strings.count else { fatal("a record's string \(from)..<\(to) is outside the arena (\(strings.count) bytes)") }
        return String(decoding: UnsafeBufferPointer(rebasing: strings[from..<to]), as: UTF8.self)
    }

    // MARK: The mirror

    func node(_ handle: UInt32) -> Node {
        guard let n = nodes[handle] else { fatal("a record names unknown node \(handle)") }
        return n
    }

    /// A list row's nodes are made with their block (C2): a row that is not in sight
    /// keeps its values in its nodes' `attrs` until the table shows it (`realize`,
    /// Lists.swift), so there is nothing to build here.
    func materialize(_ row: Node) {}

    /// Drop a removed subtree's handles and views from the host's indexes. Its nodes let
    /// go of their parents, which they hold strongly.
    func forget(_ n: Node) {
        n.walk { d in
            d.parent = nil
            if let id = d.id, nodes[id] === d { nodes.removeValue(forKey: id) }
            if let v = d.view {
                byView.removeValue(forKey: ObjectIdentifier(v))
                if let inner = (v as? NSScrollView)?.documentView ?? (v as? SecureField)?.field ?? (v as? SwitchRow)?.toggle { byView.removeValue(forKey: ObjectIdentifier(inner)) }
                constraints.removeValue(forKey: ObjectIdentifier(v))
                framedViews.remove(ObjectIdentifier(v))
                v.removeFromSuperview()
            }
            if !hovered.isEmpty { hovered.removeAll { $0 === d } }
            forgetPointer(d)
            if d.name == Host.menuBarName { menusDirty = true }
            if Host.isModal(d) { dropModal(d) }
            if d.name == Host.popoverName { removePopover(d) }
            if d.name == Host.toolbarName { removeToolbar(d) }
            if d.name == Host.statusItemName { removeStatusItem(d) }
            if d.name == Host.dockTileName { dockTile.remove(d) }
            if d.name == Host.panesName { removePanes(d) }
        }
    }
}

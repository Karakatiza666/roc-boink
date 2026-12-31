// The session of the live iOS app: one main-thread queue of turns into the engine, the mirror and its SwiftUI models, timers, events,
// lazy lists, the router's asks and the system Back. The Kotlin twin is platforms/android/host/core Host.kt.
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor @Observable final class LiveHost: RenderHost {
    static let shared = LiveHost()

    /// The root of the tree that the window shows.
    private(set) var page: NodeModel?
    /// The build error of dev mode (Dev.swift), "" for none.
    var devError = ""
    /// The element with the focus that the game moves (Devices.swift).
    var ring: NodeKey?
    /// The app has a `main.game`.
    private(set) var playing = false

    @ObservationIgnored let mirror = Mirror()
    @ObservationIgnored let screen: Screen
    @ObservationIgnored let player: Player
    @ObservationIgnored let animator: Animator
    @ObservationIgnored private(set) lazy var frames = FrameDriver(self)
    @ObservationIgnored private(set) lazy var devices = Devices(self)

    private enum Turn {
        case start(options: UInt32)
        case dispatch(owner: NodeKey, block: UInt64, index: Int, data: [UInt8])
        case fire(block: UInt64, sub: Int, data: [UInt8])
        case timer(id: Int, token: Int)
        case left(block: UInt64)
        case call(String, () -> UInt32)
    }

    @ObservationIgnored private var queue: [Turn] = []
    @ObservationIgnored private var appState = AppStateSubs()
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var checking = false
    /// The turns applied so far: the index of the next batch.
    @ObservationIgnored private(set) var turns = 0
    /// The failure that halted the session (a batch that breaks the wire): no turn runs after it.
    @ObservationIgnored private(set) var halted: String?
    /// The app is in the background: timers that come due wait, plays end at once.
    @ObservationIgnored private(set) var stopped = false
    /// A turn runs now.
    var inTurn: Bool { busy }

    private init() {
        Trace.on = false
        let cache = SpecCache(os: .ios)
        screen = Screen(cache: cache)
        player = Player(screen: screen)
        animator = Animator(mirror: mirror, runner: player, cache: cache)
        animator.keepsLog = false
        player.animator = animator
        animator.onLeft = { [unowned self] block in
            MainActor.assumeIsolated { self.post(.left(block: block)) }
        }
        http.host = self
    }

    // ---------------------------------------------------------------- lifecycle

    /// Starts the engine, once per process. `check`: the convention check (a dev build).
    func start(check: Bool) {
        guard !started else { return }
        started = true
        reducedMotion()
        GameParts.give()
        GameLife.start()
        post(.start(options: check ? UInt32(BOINK_START_CHECK) : 0))
    }

    /// The scene went to the background.
    func stop() {
        stopped = true
        animator.enterBackground()
        reportAppState()
    }

    /// The scene is in front again: the timers that came due fire once.
    func resume() {
        guard stopped else { return }
        stopped = false
        animator.enterForeground()
        reportAppState()
        let due = overdue.sorted()
        overdue = []
        for id in due { if let token = timerToken[id] { post(.timer(id: id, token: token)) } }
    }

    /// The system setting Reduce Motion: no play, the end state at once, unless a spec has `always`.
    func reducedMotion() { animator.reducedMotion = UIAccessibility.isReduceMotionEnabled }

    // ---------------------------------------------------------------- turns

    /// An engine entry as its own turn (an effect's answer, a dev swap, a router entry). `run` gives the entry's result.
    func call(_ what: String, _ run: @escaping () -> UInt32) { post(.call(what, run)) }

    private func post(_ t: Turn) {
        guard halted == nil else { return }
        queue.append(t)
        drain()
    }

    // A callback that posts during a turn only queues: the engine is never entered again from inside an entry.
    private func drain() {
        while !busy, halted == nil, !queue.isEmpty { run(queue.removeFirst()) }
    }

    private func run(_ t: Turn) {
        busy = true
        defer { busy = false }
        switch t {
        case .start(let options):
            Storage.load()
            checking = options & UInt32(BOINK_START_CHECK) != 0
            Bytes.with([UInt8]()) { boink_engine_start($0, $1, options) }
        case .dispatch(let owner, let block, let index, let data):
            // A node that went or got a new generation since the event drops it.
            guard mirror.live(owner) != nil else { return }
            _ = Bytes.with(data) { boink_engine_dispatch(block, UInt32(index), $0, $1) }
        case .fire(let block, let sub, let data):
            guard mirror.hasSub(block, sub) else { return }
            _ = Bytes.with(data) { boink_engine_fire(block, UInt32(sub), $0, $1) }
        case .timer(let id, let token):
            guard timerToken[id] == token else { return }
            timerToken[id] = nil
            mirror.timerFired(id)
            _ = boink_engine_timer(UInt32(id), nowMs())
        case .left(let block):
            if boink_engine_left(block) == 1 { mirror.blockLeft(block) }
        case .call(_, let entry):
            _ = entry()
        }
        apply()
    }

    /// The batch of the last entry: copied before the engine may use its buffers again, applied to the mirror, the models and the plays.
    private func apply() {
        var n = 0
        let ops = boink_engine_ops(&n)
        let records: [UInt8] = n > 0 && ops != nil ? Array(UnsafeRawBufferPointer(start: ops, count: n * MemoryLayout<boink_op>.stride)) : []
        var alen = 0
        let arena = Bytes.copy(boink_engine_arena(&alen), alen)
        if checking {
            var rlen = 0
            let report = Bytes.text(boink_engine_check_report(&rlen), rlen).trimmingCharacters(in: .newlines)
            if !report.isEmpty { logLine("check: \(report)") }
        }
        boink_engine_ops_clear()
        do {
            let events = try mirror.apply(try Batch(records: records, arena: arena), turn: turns)
            let root = screen.sync(mirror)
            if page !== root { page = root }
            animator.applied(events, turn: turns)
            player.commit()
            turns += 1
            if turns == 1 { logLine("[host] ios: the first turn, \(records.count / Wire.recordSize) records") }
            for case .timer(let id, let ms) in events { schedule(id, ms) }
            for case .removed(let key) in events { lazy[key] = nil }
            asks()
            reportAppState()
            gameTurned()
        } catch {
            halted = "\(error)"
            queue = []
            logLine("boink: the session halted: \(error)")
            frames.sync()
        }
    }

    // ---------------------------------------------------------------- the game

    private func gameTurned() {
        if !playing, frames.playing { playing = true }
        guard playing else { return }
        devices.turned()
        frames.sync()
    }

    /// A `gpu-surface` has its layer: a frame loop of it can start.
    func surfaceCame() {
        GpuSurfaceView.reportPlaces()
        frames.sync()
    }

    func gpuSurface(_ node: NodeModel, fillsHeight: Bool) -> AnyView { AnyView(GpuSurfaceBox(node: node, fillsHeight: fillsHeight)) }

    func mark(_ node: NodeModel) -> AnyView? {
        let focusable = ["button", "checkbox", "switch"].contains(node.tag)
        guard frames.playing, focusable || node.attrs["data-control"] != nil else { return nil }
        return AnyView(MarkView(key: node.key, button: node.number("data-control"), takesFocus: focusable && node.enabled))
    }

    /// `<boink:media feature="app-state">`: each subscription is told the state when it mounts and at each change, as a turn.
    private func reportAppState() {
        for s in appState.due(mirror, background: stopped) {
            post(.fire(block: s.block, sub: s.sub, data: Array((stopped ? "background" : "active").utf8)))
        }
    }

    // ---------------------------------------------------------------- timers

    @ObservationIgnored private var timerToken: [Int: Int] = [:]
    @ObservationIgnored private var timerWork: [Int: DispatchWorkItem] = [:]
    @ObservationIgnored private var overdue = Set<Int>()
    @ObservationIgnored private var tokens = 0

    /// A TIMER record (ms from now) or its cancel (a negative ms).
    private func schedule(_ id: Int, _ ms: Int64) {
        timerWork.removeValue(forKey: id)?.cancel()
        timerToken[id] = nil
        overdue.remove(id)
        guard ms >= 0 else { return }
        tokens += 1
        let token = tokens
        timerToken[id] = token
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.timerToken[id] == token else { return }
                self.timerWork[id] = nil
                if self.stopped { self.overdue.insert(id) } else { self.post(.timer(id: id, token: token)) }
            }
        }
        timerWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(ms)), execute: work)
    }

    // ---------------------------------------------------------------- events (RenderHost)

    func event(_ key: NodeKey, _ name: String, _ data: String) { _ = send(key, name, Array(data.utf8)) }

    /// The nearest node with a handler of `name` (the node first) gets it. A node in a covered, leaving or hidden screen sends nothing (O7).
    private func send(_ key: NodeKey, _ name: String, _ data: [UInt8]) -> Bool {
        guard halted == nil, let node = mirror.live(key), !Screens.dropped(mirror, node) else { return false }
        var at: Node? = node
        while let n = at {
            if let h = mirror.handler(n, name) {
                post(.dispatch(owner: n.key, block: h.block, index: h.index, data: data))
                return true
            }
            at = n.parent.flatMap { mirror.node($0) }
        }
        return false
    }

    func press(_ key: NodeKey) {
        _ = send(key, "click", [])
        guard let node = mirror.live(key), node.attr("submit") != nil else { return }
        var at = node.parent.flatMap { mirror.node($0) }
        while let p = at, p.tag != "form" { at = p.parent.flatMap { mirror.node($0) } }
        if let form = at { _ = send(form.key, "submit", []) }
    }

    func focused(_ key: NodeKey, _ has: Bool) {
        devices.writes(key, has)
        pinRow(key, has)
    }

    // ---------------------------------------------------------------- lazy lists (WN8)

    /// What the host keeps of a lazy list: the places in view, the last range event, the control that pins a row.
    private struct LazyState {
        var shownFirst = 0, shownEnd = 0
        var sent: String?
        var pinnedBy: NodeKey?
    }

    @ObservationIgnored private var lazy: [NodeKey: LazyState] = [:]
    @ObservationIgnored private var scrolls = 0

    func lazyView(_ list: NodeKey, first: Int, end: Int) {
        guard halted == nil, let node = mirror.live(list), let lz = node.lazy else { return }
        let a = min(max(first, 0), lz.len)
        let b = min(max(end, a), lz.len)
        var st = lazy[list] ?? LazyState()
        st.shownFirst = a
        st.shownEnd = b
        let want0 = max(0, a - lz.overscan)
        let want1 = min(lz.len, b + lz.overscan)
        if want0 < lz.start || want1 > lz.end {
            call("lazy-range") { boink_engine_lazy_range(lz.block, UInt32(lz.slot), UInt32(want0), UInt32(want1), UInt32(a)); return 1 }
        }
        // The range event: the places in view, once for each change (only when the template has `onrange`).
        if lz.range != Wire.none {
            let pin = lz.pin == Wire.none ? "-" : String(lz.pin)
            let data = "\(a) \(b) \(lz.len) \(pin)"
            if data != st.sent {
                st.sent = data
                post(.fire(block: lz.block, sub: lz.range, data: Array(data.utf8)))
            }
        }
        lazy[list] = st
    }

    func scrolled(_ list: NodeKey) {
        screen.nodes[list]?.scroll = nil
        screen.nodes[list]?.reveal = nil
    }

    /// A control in a row of a lazy list took or lost the focus: the row is the engine's pin while the control holds the focus.
    private func pinRow(_ key: NodeKey, _ has: Bool) {
        guard halted == nil, let node = mirror.live(key) else { return }
        var row = node
        var at = node.parent.flatMap { mirror.node($0) }
        while let p = at, p.lazy == nil {
            row = p
            at = p.parent.flatMap { mirror.node($0) }
        }
        guard let list = at, let lz = list.lazy else { return }
        var st = lazy[list.key] ?? LazyState()
        if has {
            st.pinnedBy = key
            lazy[list.key] = st
            call("lazy-pin") { boink_engine_lazy_pin(lz.block, UInt32(lz.slot), node.block); return 1 }
            return
        }
        guard st.pinnedBy == key else { return }
        // A field that scrolled out of the view loses the focus when SwiftUI drops it: its row stays pinned until the focus moves.
        let rows = mirror.kids(list).filter { !$0.leaving }
        if let i = rows.firstIndex(where: { $0.key == row.key }), st.shownEnd > 0 {
            let place = lz.start + i
            if place < st.shownFirst || place >= st.shownEnd { return }
        }
        st.pinnedBy = nil
        lazy[list.key] = st
        call("lazy-pin") { boink_engine_lazy_pin(lz.block, UInt32(lz.slot), Wire.noBlock); return 1 }
    }

    // ---------------------------------------------------------------- navigation

    /// What a system Back does now (boink_engine_nav_back): 0 the app leaves, 1 one entry back is free, 2 a leave guard holds it.
    private(set) var backState: UInt32 = 0

    func selectTab(_ k: Int) {
        guard halted == nil, k >= 0, k != Screens.selected(mirror) else { return }
        call("nav-tab") { boink_engine_nav_tab(UInt32(k)) }
    }

    /// O5: the Back of the bar of `screen`; it does nothing when another screen is on top now.
    func back(_ screen: NodeKey) {
        if dialogBack() { return }
        guard Screens.gestureEnd(mirror, screen) else { return }
        systemBack()
    }

    /// One entry back through the router, as a turn: a leave guard may hold it. False at the first entry and with no router.
    @discardableResult func systemBack() -> Bool {
        if dialogBack() { return true }
        guard halted == nil, backState != 0 else { return false }
        call("nav-back") { boink_engine_nav_go(-1) }
        return true
    }

    func backMenu(_ top: NodeKey, count: Int) {
        if dialogBack() { return }
        guard halted == nil, count > 0, Screens.gestureEnd(mirror, top) else { return }
        call("nav-menu") { boink_engine_nav_go(Int32(-count)) }
    }

    /// The containers that show now (tabs: one for each tab that has shown). The animator waits for the screens while one is there.
    @ObservationIgnored private var containers = 0

    func containerCame() {
        containers += 1
        if containers == 1 { animator.attach() }
    }

    func containerGone() {
        containers -= 1
        if containers == 0 { animator.detach() }
    }

    func screenEnded(_ screen: NodeKey) { animator.screenEnded(screen) }

    /// A link of the app's URL scheme (`scripts/ios.sh link --scheme NAME`): the router answers (`Router.link`, `Router.reset!`).
    func link(_ url: URL) {
        let text = url.absoluteString
        guard let route = DeepLink.route(text) else {
            logLine("[host] a link was dropped: \(DeepLink.shown(text))")
            return
        }
        guard halted == nil else { return }
        call("nav-link") { Bytes.with(route) { boink_engine_nav_link($0, $1) }; return 1 }
    }

    /// GP4: the dialog that shows (Screens.dialog), after each turn; the container presents it as an alert.
    private(set) var dialog: NodeModel?

    /// GP4 (A2): a Back while a dialog shows is its `close`, before the stack, the sheets and the leave guards. True when one showed.
    @discardableResult func dialogBack() -> Bool {
        guard let k = Screens.backToDialog(mirror) else { return false }
        _ = send(k, "close", [])
        return true
    }

    @discardableResult func closeModal(_ screen: NodeKey) -> Bool {
        // A2: a dialog over the sheet takes the close first; the sheet stays.
        if dialogBack() { return false }
        let n = Screens.closeCount(mirror, screen)
        if n == 0 { return true }
        guard halted == nil else { return false }
        call("nav-close") { boink_engine_nav_go(Int32(-n)) }
        return Screens.closeCount(mirror, screen) == 0
    }

    /// The asks of the last turn: `Router.load!` (4) and `ctx.scroll_to!` (6). A navigation (1 to 3) and a tab change (7) show in the tree;
    /// `ctx.focus!` (5) is not on iOS yet.
    private func asks() {
        while true {
            var from: UInt32 = 0, to: UInt32 = 0, len = 0
            var text: UnsafePointer<UInt8>?
            let kind = boink_engine_ask(&from, &to, &text, &len)
            if kind == 0 { break }
            let s = Bytes.text(text, len)
            switch kind {
            case 4: opened(s)
            case 6: scrollAsk(s)
            default: break
            }
        }
        backState = boink_engine_nav_back()
        let d = Screens.dialog(mirror).flatMap { screen.nodes[$0.key] }
        if d !== dialog { dialog = d }
    }

    /// A URL that the app asked the system to open, or a `Mobile` effect in the form of one.
    private func opened(_ url: String) {
        guard url.hasPrefix(PhoneCommand.scheme) else { return open(url) }
        guard let command = PhoneCommand(url: url) else { return logLine("boink: not a phone command: \(url.prefix(40))") }
        logLine(command.log)
        Phone.run(command)
    }

    /// `Router.load!`: the system opens a web or mail link; any other text is dropped.
    private func open(_ url: String) {
        guard url.hasPrefix("https://") || url.hasPrefix("http://") || url.hasPrefix("mailto:"), let u = URL(string: url) else { return }
        UIApplication.shared.open(u)
    }

    /// `ctx.scroll_to!`: "SELECTOR\ni INDEX ALIGN" or "SELECTOR\nk KEY ALIGN"; the first lazy list or `scroll` at or in the first match scrolls.
    private func scrollAsk(_ text: String) {
        guard let nl = text.firstIndex(of: "\n") else { return }
        let selector = String(text[..<nl])
        let req = String(text[text.index(after: nl)...])
        guard let first = firstMatch(mirror.root, selector), let box = firstScroller(first) else { return }
        guard req.count >= 5, let sp = req.lastIndex(of: " "), req.distance(from: req.startIndex, to: sp) >= 3 else { return }
        let what = String(req[req.index(req.startIndex, offsetBy: 2)..<sp])
        let align = String(req[req.index(after: sp)...])
        guard let lz = box.lazy else {
            // A `scroll`: the element of the id `what`, or its element child at the place `what`.
            let target: Node?
            switch req.first {
            case "i":
                guard let i = Int(what) else { return }
                let kids = mirror.kids(box).filter { $0.kind == Wire.element }
                target = kids.isEmpty ? nil : kids[min(max(i, 0), kids.count - 1)]
            case "k": target = mirror.subtree(box).dropFirst().first { $0.kind == Wire.element && $0.attr("id") == what }
            default: return
            }
            guard let target else { return }
            scrolls += 1
            screen.nodes[box.key]?.reveal = Reveal(target: target.key, align: align, serial: scrolls)
            return
        }
        guard lz.len > 0 else { return }
        let place: Int
        switch req.first {
        case "i":
            guard let i = Int(what) else { return }
            place = min(max(i, 0), lz.len - 1)
        case "k":
            let p = Bytes.with(what) { boink_engine_lazy_find(lz.block, UInt32(lz.slot), $0, $1) }
            guard Int(p) != Wire.none else { return }
            place = Int(p)
        default: return
        }
        scrolls += 1
        screen.nodes[box.key]?.scroll = LazyScroll(place: place, align: align, serial: scrolls)
    }

    private func firstMatch(_ n: Node, _ selector: String) -> Node? {
        if n.id != mirror.root.id, n.kind == Wire.element {
            let hit = selector.hasPrefix("#") ? n.attr("id") == String(selector.dropFirst()) : n.tag == selector
            if hit { return n }
        }
        for k in mirror.kids(n) { if let m = firstMatch(k, selector) { return m } }
        return nil
    }

    private func firstScroller(_ n: Node) -> Node? {
        if n.lazy != nil || n.tag == "scroll" { return n }
        for k in mirror.kids(n) { if let m = firstScroller(k) { return m } }
        return nil
    }
}

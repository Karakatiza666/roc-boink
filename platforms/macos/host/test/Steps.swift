// The step mode of the Swift host's test build (step M2 of the macOS parity plan): with
// `BOINK_STEPS=<file>` the app runs the step list of the Linux test host
// (platforms/macos/engine/linux_host.zig, tests/macos/<app>.steps) on the real AppKit
// applier, prints the same transcript to stdout, and exits. `BOINK_SHOT=<file>` also
// writes a PNG of the window's content after the last step, for a person to look at.
//
// Test only: scripts/macos.sh host test compiles this directory with `-D BOINK_TEST`
// and links the test variant of the engine (`boink_engine_test.h`); the release host
// has none of it.
//
// Step list, locators, transcript, limits, exit status and the counts of the `=` line: as
// linux_host.zig.

import AppKit
import BoinkEngine
import BoinkEngineTest

/// The transcript, written to stdout at the end or at a fatal error.
final class Transcript {
    static var current: Transcript?
    private var bytes: [UInt8] = []
    /// Spec mode (test/Spec.swift): stdout has the verdict lines only; the log goes to stderr.
    var spec = false
    /// Convention reports and failed `expect`s seen so far (the `expect-law` step).
    var violations = 0

    func put(_ s: String) { bytes.append(contentsOf: s.utf8) }
    func put(bytes more: UnsafeBufferPointer<UInt8>) { bytes.append(contentsOf: more) }
    func line(_ s: String) { put(s); put("\n") }

    /// A quoted string: `"`, `\` and control characters escaped (as linux_host.zig).
    func quoted(_ s: String) {
        put("\"")
        for c in s.utf8 {
            switch c {
            case 0x22: put("\\\"")
            case 0x5C: put("\\\\")
            case 0x0A: put("\\n")
            case 0x09: put("\\t")
            case let c where c < 0x20:
                let hex = String(c, radix: 16)
                put("\\x" + (hex.count < 2 ? "0" + hex : hex))
            default: bytes.append(c)
            }
        }
        put("\"")
    }

    /// The bytes written so far.
    var count: Int { bytes.count }

    /// Move what was written since `start` to stderr (the `dump` step of a spec).
    func moveToStderr(from start: Int) {
        FileHandle.standardError.write(Data(bytes[start...]))
        bytes.removeSubrange(start...)
    }

    func flush() {
        FileHandle.standardOutput.write(Data(bytes))
        bytes = []
    }
}

/// The step's counts: records by code, elements made, hole calls.
final class Probe {
    /// The probe of the running step list, for `appkitCount` (Host.swift).
    static var current: Probe?
    /// `BOINK_NO_COUNTERS` (the timings job): no record or AppKit counts, so a timed pass
    /// shows what the counters cost (its count checks then fail).
    static let counting = ProcessInfo.processInfo.environment["BOINK_NO_COUNTERS"] == nil
    /// `BOINK_SPLIT` (the timings job): the apply time by record code (`split`).
    static let splitting = ProcessInfo.processInfo.environment["BOINK_SPLIT"] != nil
    /// Apply seconds by record code since the last action; `UInt32.max` is the batch end
    /// (`finishBatch`: the views of the new nodes).
    var split: [UInt32: Double] = [:]
    /// AppKit work since the last action (`expect-appkit`, step M17): by counter name.
    var appkit: [String: Int] = [:]
    /// The turns' engine, apply and layout time since the last action, in seconds, and
    /// the part of the engine time that was the convention check (`BOINK_START_CHECK`,
    /// which a spec run turns on and a release run never does).
    var engine = 0.0, apply = 0.0, layout = 0.0, check = 0.0
    var counts: [UInt32: Int] = [:]
    /// The elements the step's CLONE records made.
    var made: [Node] = []
    var calls: UInt32 = 0

    func count(_ code: UInt32) { counts[code, default: 0] += 1 }
    func add(_ n: Node) { if n.name != nil { made.append(n) } }
    /// An engine entry ran: its hole calls.
    func ran() {
        calls += boink_engine_test_calls()
        check += Double(boink_engine_test_check_ns()) / 1e9
    }

    func reset() {
        counts = [:]
        made = []
        calls = 0
        appkit = [:]
        engine = 0
        apply = 0
        layout = 0
        check = 0
        split = [:]
    }
}

/// The fake clock of the step mode: TIMER records wait here for `advance`.
final class FakeClock {
    /// The clock of the running step list, for `boink_host_now` (the task scheduler's).
    static var current: FakeClock?
    /// ms since the Unix epoch.
    var now: Int64 = 1_700_000_000_000
    var timers: [(id: UInt32, due: Int64)] = []

    func add(_ id: UInt32, _ ms: UInt64) {
        let d = Int64(clamping: ms)
        timers.append((id, d > Int64.max - now ? Int64.max : now + d))
    }

    func cancel(_ id: UInt32) {
        if let i = timers.firstIndex(where: { $0.id == id }) { timers.remove(at: i) }
    }

    /// `every` subscriptions: fire `boink_engine_fire(block, index)` each `period` ms.
    var everies: [(block: UInt64, index: UInt32, period: Int64, due: Int64)] = []
    /// SUB records less UNSUB records (the `expect-subs` step).
    var subs = 0

    func addEvery(_ block: UInt64, _ index: UInt32, _ ms: Int64) {
        everies.append((block, index, ms, now + ms))
    }

    func removeEvery(_ block: UInt64, _ index: UInt32) {
        if let i = everies.firstIndex(where: { $0.block == block && $0.index == index }) { everies.remove(at: i) }
    }
}

/// One run of a step list.
final class StepRun {
    static let maxSteps = 1_000
    /// The AppKit counters `expect-appkit` reads beside `ops` and `handler` (`Step.appkit_counters`).
    static let appkitCounters = ["makeView", "constraints", "insertRows", "removeRows", "moveRow", "reload", "stringValue", "insertAnimated", "removeAnimated", "rowsChanged", "fadeInMarked", "finishWindowed", "animatedChangeNone", "noneDelta", "noneMarks", "noneFadedOut", "insertFade", "insertSlideUp", "insertSlideDown", "insertSlideLeft", "insertSlideRight", "insertGap", "removeFade", "removeSlideUp", "removeSlideDown", "removeSlideLeft", "removeSlideRight", "removeGap", "transitionFade", "transitionPush", "transitionMoveIn", "transitionReveal", "transitionFromLeft", "transitionFromRight", "transitionFromTop", "transitionFromBottom", "swapLayerFlipped", "swapViewFlipped", "discloseShow", "discloseHide", "discloseNeighbours", "springPlay", "playStart"]
    static let maxFires = 10_000
    /// The Mac-only steps, which print their own lines and no `=` line.
    static let quietVerbs = quietEditVerbs.union(windowVerbs).union(axVerbs).union(menuVerbs).union(toolbarVerbs).union(panesVerbs).union(statusVerbs).union(["undoprobe", "tabprobe", "tabpass", "taborder"])

    let host: Host
    let out = Transcript()
    let probe = Probe()
    let clock = FakeClock()
    var started = false
    /// The reason of the last failed step (spec mode; the step list mode prints `FAIL:` lines).
    var reason = ""
    /// Spec mode: the files of the setup (`file NAME TYPE TEXT`, for `files` and `drop`) and
    /// the app's flags (for `reload`).
    var setupFiles: [(name: String, mime: String, text: String)] = []
    var specFlags = ""
    /// Spec mode, the close guard and the quit (MS-L1): the outcome of the last `close-window`
    /// (`expect-held`: true when the window stayed) and the quit's state (`expect-quit`).
    var closeHeld = false
    var quitState = "none"
    /// Spec mode (MC-S19): the table of the list or outline, or the collection of the tiles
    /// (MC-S22), of the last row click, `dblclick` or `select-rows`, which a Return (and in an
    /// outline Right and Left, MC-S21) goes to while no text has the focus (a driven window is
    /// not key).
    weak var lastTable: NSView?
    /// `noteResponders` (Window.swift).
    var loggedResponders = ""

    enum Stop: Error { case bad, failed }

    init(_ host: Host) {
        self.host = host
        host.probe = probe
        Probe.current = probe
        host.fakeClock = clock
        FakeClock.current = clock
        Transcript.current = out
        clockOrigin = clock.now
        // The animation player runs on the fake clock too (Anim.swift).
        host.anim.fakeTime = animTime(clock.now)
        // A run does not depend on the Mac's setting: motion is on until a `motion reduce` step
        // (a runner may have Reduce motion set).
        fputs("boink-macos: the Mac's reduce motion setting: \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)\n", __stderrp)
        host.anim.reduceOverride = false
        // Nor on the accessibility display options: each is off until a `host-event "media"`.
        host.mediaOverride = ["prefers-contrast": "no-preference", "prefers-reduced-transparency": "no-preference", "inverted-colors": "none"]
    }

    /// The fake clock's start: the animation player's time is seconds since then, plus 1000
    /// (a CAAnimation `beginTime` of 0 would mean "now").
    var clockOrigin: Int64 = 0

    func animTime(_ ms: Int64) -> Double { 1000 + Double(ms - clockOrigin) / 1000 }

    /// Run the steps of file `path`; the exit status.
    func run(_ path: String) -> Int32 {
        let code = steps(path)
        if code == 0, let shot = ProcessInfo.processInfo.environment["BOINK_SHOT"] { screenshot(shot) }
        // A program that does not end leaves its transcript.
        out.flush()
        if started {
            boink_engine_ops_clear()
            boink_engine_deinit()
            boink_engine_ops_clear()
        }
        out.flush()
        return code
    }

    private func steps(_ path: String) -> Int32 {
        guard let data = FileManager.default.contents(atPath: path) else {
            out.line("cannot read \(path)")
            return 2
        }
        let text = String(decoding: data, as: UTF8.self)
        if StepRun.isSpec(text) { return spec(text) }
        var n = 0
        var lineNo = 0
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNo += 1
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
            if line.isEmpty || line.hasPrefix("#") { continue }
            n += 1
            if n > StepRun.maxSteps {
                out.line("FAIL: more than \(StepRun.maxSteps) steps")
                return 2
            }
            echo(line)
            probe.reset()
            do {
                let w = try StepRun.words(line)
                try step(w)
                noteResponders("step \(lineNo)")
                // One display pass, as the window server would give a shown window: a
                // table makes the views of the rows in sight then (`realize`).
                host.window.display()
                noteResponders("display after step \(lineNo)")
                lists()
                if !["dump", "render", "select", "caret"].contains(w[0]), !StepRun.quietVerbs.contains(w[0]) { summary() }
            } catch Stop.bad {
                out.line("bad step at line \(lineNo)")
                return 2
            } catch {
                return 1
            }
        }
        return 0
    }

    // MARK: Secure fields

    /// The text of a field with a `secure` attribute never goes into the transcript: a bullet
    /// for each character, also while `secure={Bool}` is false.
    func masked(_ n: Node, _ value: String) -> String {
        n.attrs["secure"] == nil ? value : String(repeating: "\u{2022}", count: value.count)
    }

    /// The step line as the transcript has it: the text typed or sent into a secure field is
    /// masked.
    private func echo(_ line: String) {
        guard let w = try? StepRun.words(line), ["type", "fill", "send"].contains(w.first ?? ""),
            w.count >= 3, let data = w.last, StepRun.isQuoted(data),
            let n = fieldOfStep(w), n.attrs["secure"] != nil
        else {
            out.line("> \(line)")
            return
        }
        out.put("> ")
        for word in w.dropLast() {
            if StepRun.isQuoted(word) { out.quoted(StepRun.unquoted(word)) } else { out.put(word) }
            out.put(" ")
        }
        out.quoted(masked(n, StepRun.unquoted(data)))
        out.put("\n")
    }

    /// The node of a `type`, `fill` or `send EVENT` step's locator, or nil when the locator does
    /// not match one node: the step then fails and says so.
    private func fieldOfStep(_ w: [String]) -> Node? {
        let start = w[0] == "send" ? 2 : 1
        guard start < w.count - 1, let at = try? stepLocator(w[start..<(w.count - 1)]) else { return nil }
        var found: [Node] = []
        findAll(host.root, at.tag, at.text, &found)
        if let k = at.nth { return k < found.count ? found[k] : nil }
        return found.count == 1 ? found[0] : nil
    }

    // MARK: Words

    /// The words of a line: bare words, and quoted strings (with `\"`, `\\`, `\n`, `\t`),
    /// which keep their opening `"` to tell them apart.
    static func words(_ line: String) throws -> [String] {
        try wordsCut(line).words
    }

    /// `words`, and the byte index of a bare `#`, which starts a comment (the place ` # L:C`
    /// of the canonical lines), or the line's length.
    static func wordsCut(_ line: String) throws -> (words: [String], cut: Int) {
        let b = Array(line.utf8)
        var out: [String] = []
        var i = 0
        var cut = b.count
        while i < b.count {
            if b[i] == 0x20 || b[i] == 0x09 { i += 1; continue }
            if b[i] == 0x23 { cut = i; break }
            if b[i] == 0x22 {
                var w: [UInt8] = [0x22]
                i += 1
                while i < b.count, b[i] != 0x22 {
                    if b[i] == 0x5C, i + 1 < b.count {
                        i += 1
                        switch b[i] {
                        case 0x6E: w.append(0x0A)
                        case 0x74: w.append(0x09)
                        default: w.append(b[i])
                        }
                    } else {
                        w.append(b[i])
                    }
                    i += 1
                }
                if i >= b.count { throw Stop.bad }
                i += 1
                out.append(String(decoding: w, as: UTF8.self))
            } else {
                var j = i
                while j < b.count, b[j] != 0x20, b[j] != 0x09 { j += 1 }
                out.append(String(decoding: b[i..<j], as: UTF8.self))
                i = j
            }
        }
        return (out, cut)
    }

    /// A number as Zig prints it: no point for a whole one.
    static func number(_ v: Float) -> String { v == v.rounded() ? String(Int(v)) : "\(v)" }

    static func isQuoted(_ w: String) -> Bool { w.hasPrefix("\"") }
    static func unquoted(_ w: String) -> String { String(w.dropFirst()) }

    // MARK: The tree

    static func tag(_ n: Node) -> String {
        guard let name = n.name else { return "" }
        return name.hasPrefix("ui-") ? String(name.dropFirst(3)) : name
    }

    /// The dump: one S-expression per element, structure only (no sizes; decision O5).
    func dump(_ n: Node, _ depth: Int) {
        guard n.name != nil else {
            out.quoted(n.text)
            return
        }
        out.put("(")
        if n === host.root {
            out.put("window")
        } else {
            out.put(StepRun.tag(n))
            for d in n.defs {
                guard let value = n.attrs[d.name] else { continue }
                out.put(" :" + d.name)
                if d.code == UInt32(BOINK_ATTR_BOOL) { continue }
                out.put(" ")
                out.quoted(d.name == "value" ? masked(n, value) : value)
            }
        }
        let inlineOnly = !n.children.contains { $0.name != nil }
        for child in n.children {
            switch child.kind {
            case .comment: continue
            case .element, .text: break
            }
            if inlineOnly {
                out.put(" ")
            } else {
                out.put("\n")
                out.put(String(repeating: "  ", count: depth + 1))
            }
            dump(child, depth + 1)
        }
        out.put(")")
    }

    /// The text nodes under `n`, whitespace collapsed, into `out`: text nodes next to each
    /// other join as they are (`n={count}` is "n=0"), and an element's edge is one space, as
    /// whitespace (the Linux test host's `textInto`).
    func textWords(_ n: Node, _ out: inout String, _ gap: inout Bool) {
        switch n.kind {
        case .text:
            for c in n.text {
                if c == " " || c == "\t" || c == "\n" {
                    gap = true
                    continue
                }
                if gap && !out.isEmpty { out.append(" ") }
                gap = false
                out.append(c)
            }
        case .comment:
            break
        case .element:
            // A menu's items are not text of the view around it, nor a toolbar's.
            if Host.holdsMenu(n) || n.name == Host.toolbarName { break }
            gap = true
            // Nor are a dialog's and a sheet's (Dialogs.swift), nor a popover's.
            for child in n.children where !Host.isModal(child) && child.name != Host.popoverName { textWords(child, &out, &gap) }
            gap = true
        }
    }

    /// An element's text: its text nodes, else its `title`, else its `placeholder`.
    func text(_ n: Node) -> String {
        var out = ""
        var gap = false
        textWords(n, &out, &gap)
        if !out.isEmpty { return out }
        return n.attrs["title"] ?? n.attrs["placeholder"] ?? ""
    }

    func findAll(_ n: Node, _ tag: String, _ text: String?, _ found: inout [Node]) {
        if n.name != nil, n !== host.root, StepRun.tag(n) == tag, text == nil || self.text(n) == text { found.append(n) }
        for child in n.children { findAll(child, tag, text, &found) }
    }

    /// The words of a locator at `w`: TAG ["TEXT"] [@N], and how many it used.
    private func stepLocator(_ w: ArraySlice<String>) throws -> (tag: String, text: String?, nth: Int?, used: Int) {
        guard let first = w.first, !StepRun.isQuoted(first) else { throw Stop.bad }
        var used = 1
        var tag = first
        var nth: Int?
        var text: String?
        if let at = tag.firstIndex(of: "@") {
            guard let k = Int(tag[tag.index(after: at)...]), k >= 0 else { throw Stop.bad }
            nth = k
            tag = String(tag[..<at])
        } else if w.count > 1, StepRun.isQuoted(w[w.startIndex + 1]) {
            text = StepRun.unquoted(w[w.startIndex + 1])
            used = 2
            if w.count > 2 {
                let third = w[w.startIndex + 2]
                if third.count > 1, third.hasPrefix("@") {
                    guard let k = Int(third.dropFirst()), k >= 0 else { throw Stop.bad }
                    nth = k
                    used = 3
                }
            }
        }
        return (tag, text, nth, used)
    }

    /// The locator at `w`: the node, and the words it used.
    func locate(_ w: ArraySlice<String>) throws -> (Node, Int) {
        let (tag, text, nth, used) = try stepLocator(w)
        var found: [Node] = []
        findAll(host.root, tag, text, &found)
        if let k = nth {
            if k >= found.count {
                out.line("FAIL: \(tag) @\(k): \(found.count) found")
                throw Stop.failed
            }
            return (found[k], used)
        }
        if found.count != 1 {
            out.put("FAIL: \(tag)")
            if let text {
                out.put(" ")
                out.quoted(text)
            }
            out.line(": \(found.count) found, 1 expected")
            throw Stop.failed
        }
        return (found[0], used)
    }

    /// `checked` is on: a set boolean, or the attribute value "true" (the checkbox's bind).
    func checked(_ n: Node) -> Bool {
        for d in n.defs where d.name == "checked" {
            guard let value = n.attrs[d.name] else { continue }
            return d.code == UInt32(BOINK_ATTR_BOOL) || value == "true"
        }
        return false
    }

    // MARK: Steps

    /// `left [late]` (as linux_host.zig): `boink_engine_left` for each leaving block, with no wait for
    /// the fake clock; `late`: for each block that revived since, which the engine keeps.
    func left(late: Bool) throws {
        let blocks = late ? host.anim.revived : host.anim.leaving
        if late { host.anim.revived = [] }
        if blocks.isEmpty { throw fail(late ? "no revived block" : "no leaving block") }
        // `left` runs no hole, and the engine still has the last entry's count: the step adds none.
        let calls = probe.calls
        for block in blocks {
            if !late { host.anim.gone(block) }
            let ran = host.turn(.timer) { boink_engine_left(block) }
            if late && ran != 0 { throw fail("left \(block): a live block was removed") }
            if !late && ran == 0 { throw fail("left \(block): not a leaving block") }
        }
        probe.calls = calls
        host.drain()
    }

    /// A refresh of the frame loop at `ms`; it draws for `ms` + 16.
    func refresh(_ ms: UInt32) {
        let now = UInt64(ms) * 1_000_000
        FrameDriver.stepNow = now
        // 0: a turn of the loop is no hole call of the transcript (as linux_host.zig).
        host.turn(.event) {
            boink_engine_frame_vsync(now, now + 16_000_000, 1)
            return 0
        }
        host.drain()
    }

    /// Runs the main run loop until `done`, at most `seconds`.
    static func runLoop(_ seconds: TimeInterval, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    /// Event `event` with `data` on node `n`, routed as AppKit events are (C5): the
    /// HANDLER of the node's proto, in the block of its CLONE.
    /// A failed step: in spec mode its reason goes to the verdict line, else a `FAIL:` line.
    func fail(_ message: String) -> Stop {
        if out.spec { reason = message } else { out.line("FAIL: \(message)") }
        return Stop.failed
    }

    func send(_ n: Node, _ event: String, _ data: String) throws {
        guard let listener = n.listeners[event], let block = n.block else {
            throw fail("no \(event) handler on \(StepRun.tag(n)) (node \(n.id ?? noHandle))")
        }
        let bytes = Array(data.utf8)
        let ran = host.turn(.event) { bytes.withUnsafeBufferPointer { boink_engine_dispatch(block, listener.handler, $0.baseAddress, $0.count) } }
        // The events the batch queued (a surface's `shader` status), one turn each.
        host.drain()
        if ran == 0 {
            throw fail("\(event) dropped (block \(block) is gone)")
        }
    }

    func advance(_ ms: Int64) throws {
        let end = clock.now + ms
        var fires = 0
        while true {
            // The earliest due of the timers and the `every` subscriptions (a timer first on a tie).
            var bestTimer: Int?
            for (i, t) in clock.timers.enumerated() where t.due <= end {
                if bestTimer == nil || t.due < clock.timers[bestTimer!].due { bestTimer = i }
            }
            var bestEvery: Int?
            for (i, e) in clock.everies.enumerated() where e.due <= end {
                if bestEvery == nil || e.due < clock.everies[bestEvery!].due { bestEvery = i }
            }
            if bestTimer == nil && bestEvery == nil { break }
            fires += 1
            if fires > StepRun.maxFires { throw fail("more than \(StepRun.maxFires) timer fires in one advance") }
            if let i = bestTimer, bestEvery == nil || clock.timers[i].due <= clock.everies[bestEvery!].due {
                let t = clock.timers.remove(at: i)
                clock.now = t.due
                host.anim.advance(to: animTime(clock.now))
                let now = clock.now
                host.turn(.timer) { boink_engine_timer(t.id, now) }
                host.drain()
            } else if let i = bestEvery {
                let e = clock.everies[i]
                clock.now = e.due
                host.anim.advance(to: animTime(clock.now))
                clock.everies[i].due += e.period
                let data = Array(String(clock.now).utf8)
                let ran = host.turn(.timer) { data.withUnsafeBufferPointer { boink_engine_fire(e.block, e.index, $0.baseAddress, $0.count) } }
                // The block is gone: its subscription with it.
                if ran == 0 { clock.removeEvery(e.block, e.index) }
                host.drain()
            }
        }
        clock.now = end
        host.anim.advance(to: animTime(clock.now))
    }

    func step(_ w: [String]) throws {
        let verb = w[0]
        if verb == "host-parts" {
            // The parts of Parts.swift, with a line for each call of a motor or of the focus (as
            // linux_host.zig). A font whose bytes start with `font` is the one of its fake text engine.
            guard !started, w.count == 1 else { throw Stop.bad }
            HostParts.give(host) { parts, text in
                parts.audio_open = { Transcript.current?.line("host: audio opens") }
                parts.rumble = { pad, device, low, high, ms in
                    Transcript.current?.line("host: rumble pad \(pad) device \(device) \(StepRun.number(low)) \(StepRun.number(high)) \(ms) ms")
                }
                parts.focus = { Transcript.current?.line("host: focus \($0)") }
                text.add = { family, familyLen, bytes, len in
                    let data = Data(UnsafeBufferPointer(start: bytes, count: len))
                    return data.starts(with: Array("font".utf8)) || TextEngine.add("test", data) ? 1 : 0
                }
            }
            return
        }
        if verb == "start" {
            if started || w.count > 2 || (w.count == 2 && !StepRun.isQuoted(w[1])) { throw Stop.bad }
            started = true
            host.start(flags: w.count == 2 ? StepRun.unquoted(w[1]) : "", check: true)
            return
        }
        if !started { throw Stop.bad }
        switch verb {
        case "dump":
            if w.count != 1 { throw Stop.bad }
            dump(host.root, 0)
            out.put("\n")
        case "render":
            if w.count != 1 { throw Stop.bad }
            var n = 0
            if let r = boink_engine_render(&n), n > 0 { out.put(bytes: UnsafeBufferPointer(start: r, count: n)) }
            out.put("\n")
        case "press":
            // `press "WORD"`: a key in the words of Shortcuts.swift (`cmd+n`).
            guard w.count == 2, StepRun.isQuoted(w[1]) else { throw Stop.bad }
            try pressKey(StepRun.unquoted(w[1]))
        case "advance":
            guard w.count == 2, let ms = Int64(w[1]), ms >= 0 else { throw Stop.bad }
            try advance(ms)
        case "await-work":
            guard w.count == 1 else { throw Stop.bad }
            try awaitWork()
        case "await-http":
            // Live HTTP (step M12, scripts/macos.sh live): the run loop runs, with the real
            // clock, until every request has answered (at most 20 s). The Linux test host has
            // no such step: its requests are the simulation's.
            guard w.count == 1 else { throw Stop.bad }
            let deadline = Date().addingTimeInterval(20)
            while http.pending > 0 {
                if Date() > deadline { throw fail("await-http: \(http.pending) requests still in flight after 20 s") }
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
        case "left":
            guard w.count == 1 || (w.count == 2 && w[1] == "late") else { throw Stop.bad }
            try left(late: w.count == 2)
        case "frame":
            // `frame MS` (as linux_host.zig): a display refresh at MS; the step draws for MS + 16.
            guard w.count == 2, let ms = UInt32(w[1]) else { throw Stop.bad }
            refresh(ms)
        case "visible":
            // Mac only: `visible`: waits until the system says that the window is visible, because the GPU thread
            // takes no drawable of a covered window. It tries what a start from the Finder does. A line on stderr
            // for each second tells the state of the window and of the app, and the last ones tell what is on the
            // screen. The whole screen goes to $BOINK_CAPTURE-screen.png.
            guard w.count == 1 else { throw Stop.bad }
            let window = host.window
            let shown = { window.occlusionState.contains(.visible) }
            let screen = NSScreen.main.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "none"
            for second in 0..<12 where second == 0 || !shown() {
                var tried = ""
                switch second {
                case 3:
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    tried = ", then activated"
                case 6:
                    window.makeKeyAndOrderFront(nil)
                    tried = ", then makeKeyAndOrderFront"
                case 9:
                    window.orderFrontRegardless()
                    tried = ", then orderFrontRegardless"
                default: break
                }
                StepRun.runLoop(1) { false }
                let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"
                FileHandle.standardError.write(Data("visible: second \(second)\(tried): window \(shown() ? "visible" : "covered"), key \(window.isKeyWindow), on the active space \(window.isOnActiveSpace), app active \(NSApp.isActive), front app \(front), screen \(screen), asleep \(CGDisplayIsAsleep(CGMainDisplayID()) != 0)\n".utf8))
            }
            let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            for one in all.prefix(12) {
                let owner = one[kCGWindowOwnerName as String] as? String ?? "?", layer = one[kCGWindowLayer as String] as? Int ?? 0
                let place = one[kCGWindowBounds as String] as? [String: Double] ?? [:]
                let numbers = ["X", "Y", "Width", "Height"].map { String(Int(place[$0] ?? 0)) }.joined(separator: " ")
                FileHandle.standardError.write(Data("visible: on the screen: \(owner), layer \(layer), \(numbers)\n".utf8))
            }
            if let given = ProcessInfo.processInfo.environment["BOINK_CAPTURE"] {
                let shot = Process()
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "\(given)-screen.png"]
                try shot.run()
                StepRun.runLoop(10) { !shot.isRunning }
                if shot.isRunning { shot.terminate() }
            }
            out.put("visible: \(shown() ? "yes" : "no")\n")
        case "frames":
            // Mac only: `frames NAME FROM STEP COUNT`: COUNT refreshes, STEP ms apart. Each waits at most 5 s until the
            // GPU thread took a drawable of the surface. Prints how many it took in all.
            guard w.count == 5, let from = UInt32(w[2]), let step = UInt32(w[3]), let count = UInt32(w[4]), let layer = GpuSurface.named(w[1])?.layer as? CountedLayer else { throw Stop.bad }
            let before = layer.counts.taken
            var missed = false
            for i in 0..<count {
                refresh(from + i * step)
                // After a refresh with no drawable the next ones wait less, so that a run with none ends.
                StepRun.runLoop(missed ? 0.05 : 5) { layer.counts.taken > before + Int(i) }
                missed = missed || layer.counts.taken <= before + Int(i)
            }
            // One more than expected would come now.
            StepRun.runLoop(0.3) { false }
            out.put("frames \(w[1]): \(count) refreshes, \(layer.counts.taken - before) drawables\n")
        case "frame-times":
            // Mac only: `frame-times NAME COUNT`: the real display link for COUNT refreshes, at most 60 s. The
            // times go to stderr, because they are those of the machine.
            guard w.count == 3, let count = Int(w[2]), let layer = GpuSurface.named(w[1])?.layer as? CountedLayer else { throw Stop.bad }
            let before = layer.counts.taken
            let done = host.frames.awaitRefreshes(count, seconds: 60)
            FileHandle.standardError.write(Data("frame-times \(w[1]): \(host.frames.report()), \(layer.counts.taken - before) drawables\n".utf8))
            out.put("frame-times \(w[1]): \(done ? "all" : "too few") refreshes, \(layer.counts.taken > before ? "drawn" : "nothing drawn")\n")
        case "mac-key":
            // Mac only: `mac-key CODE down|up`: a key event of the window, by its key code.
            guard w.count == 3, let code = UInt16(w[1]), w[2] == "down" || w[2] == "up" else { throw Stop.bad }
            host.devices.begin(steps: true)
            guard let key = NSEvent.keyEvent(with: w[2] == "down" ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: host.window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { throw Stop.bad }
            host.devices.key(key)
        case "await-frame":
            // Wakes of the GPU thread and their delivery, until an arrival turn ran.
            guard w.count == 1 else { throw Stop.bad }
            let before = boink_engine_test_frame_arrivals()
            while boink_engine_test_frame_arrivals() == before {
                guard boink_engine_test_frame_wait(30_000) == 1 else { throw fail("no arrival turn in 30 s") }
                host.turn(.event) {
                    boink_engine_work_done()
                    return 0
                }
                host.drain()
            }
        case "frame-visible":
            guard w.count == 2, w[1] == "0" || w[1] == "1" else { throw Stop.bad }
            boink_engine_frame_visible(w[1] == "1" ? 1 : 0)
        case "frame-state":
            guard w.count == 1 else { throw Stop.bad }
            let st = boink_engine_frame_state()
            out.put("frame-state: game \(st & 1) running \((st >> 1) & 1)\n")
        case "frame-link":
            // The real display link of the window (the Swift host only; no Linux twin): the
            // run loop runs until three refreshes came, at most 5 s.
            guard w.count == 1 else { throw Stop.bad }
            out.put(host.frames.awaitRefreshes(3, seconds: 5) ? "frame-link: 3 refreshes\n" : "frame-link: no refresh\n")
        case "drawables":
            // Mac only: `drawables NAME N` waits at most 5 s for N drawables of the real layer of the surface, then
            // prints how many the GPU thread took. How many the display showed goes to stderr: a runner can have
            // no display.
            guard w.count == 3, let least = Int(w[2]), let layer = GpuSurface.named(w[1])?.layer as? CountedLayer else { throw Stop.bad }
            StepRun.runLoop(5) { layer.counts.taken >= least && layer.counts.shown >= least }
            // One more than expected would come now.
            StepRun.runLoop(0.3) { false }
            FileHandle.standardError.write(Data("drawables \(w[1]): \(layer.counts.shown) shown\n".utf8))
            out.put("drawables \(w[1]): \(layer.counts.taken)\n")
        case "capture":
            // Mac only: `capture NAME [LABEL COLOURS]`: the window from the screen into $BOINK_CAPTURE, and the colour
            // in the middle of the surface on stderr. With LABEL the file is $BOINK_CAPTURE-LABEL.png, and the
            // transcript tells whether the surface shows at least COLOURS colours.
            guard w.count == 2 || w.count == 4, let view = GpuSurface.named(w[1]), let given = ProcessInfo.processInfo.environment["BOINK_CAPTURE"] else { throw Stop.bad }
            let path = w.count == 4 ? "\(given)-\(w[2]).png" : given
            var colours: Set<UInt32> = []
            StepRun.runLoop(0.3) { false }
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(host.window.windowNumber), path]
            try shot.run()
            StepRun.runLoop(10) { !shot.isRunning }
            if shot.isRunning { shot.terminate() }
            var line = "no picture"
            if let data = FileManager.default.contents(atPath: path), let picture = NSBitmapImageRep(data: data) {
                let middle = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                let scale = Double(picture.pixelsWide) / Double(host.window.frame.width)
                let x = Int(Double(middle.x) * scale), y = picture.pixelsHigh - Int(Double(middle.y) * scale)
                if let c = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    line = "\(Int(c.redComponent * 255)) \(Int(c.greenComponent * 255)) \(Int(c.blueComponent * 255))"
                }
                if w.count == 4 {
                    let left = x - Int(Double(view.bounds.width) * scale / 2), top = y - Int(Double(view.bounds.height) * scale / 2)
                    for j in stride(from: 2, to: Int(Double(view.bounds.height) * scale) - 2, by: 4) {
                        for i in stride(from: 2, to: Int(Double(view.bounds.width) * scale) - 2, by: 4) {
                            guard let c = picture.colorAt(x: left + i, y: top + j) else { continue }
                            colours.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255))
                        }
                    }
                    line += ", \(colours.count) colours, \(picture.pixelsWide)x\(picture.pixelsHigh)"
                }
            }
            FileHandle.standardError.write(Data("capture \(w[1])\(w.count == 4 ? " \(w[2])" : ""): \(line)\n".utf8))
            if w.count == 4 {
                guard let least = Int(w[3]) else { throw Stop.bad }
                out.put("capture \(w[1]) \(w[2]): \(colours.count >= least ? "drawn" : "empty")\n")
            }
        case "picture":
            // `picture NAME COLOURS` (as linux_host.zig): the last picture of a surface with no layer.
            guard w.count == 3, let least = UInt32(w[2]) else { throw Stop.bad }
            let name = Array(w[1].utf8)
            var colours: UInt32 = 0
            let size = boink_engine_test_picture(name, name.count, ProcessInfo.processInfo.environment["BOINK_PICTURE"] ?? "/dev/null", &colours)
            FileHandle.standardError.write(Data("picture \(w[1]): \(colours) colours\n".utf8))
            out.put("picture \(w[1]): \(size >> 32)x\(size & 0xffff_ffff), \(colours >= least ? "drawn" : "empty")\n")
        case "gpu-surface":
            // `gpu-surface NAME W H`, `NAME size W H`, `NAME gone` (as linux_host.zig): a surface with no layer.
            guard w.count >= 3, w.count <= 5 else { throw Stop.bad }
            let name = Array(w[1].utf8)
            var width: UInt32 = 0, height: UInt32 = 0, what: UInt32 = 2
            if w.count == 3 {
                guard w[2] == "gone" else { throw Stop.bad }
            } else {
                guard w.count == 4 || w[2] == "size", let pw = UInt32(w[w.count - 2]), let ph = UInt32(w[w.count - 1]) else { throw Stop.bad }
                (width, height, what) = (pw, ph, w.count == 5 ? 1 : 0)
            }
            name.withUnsafeBufferPointer { boink_engine_gpu_surface($0.baseAddress, $0.count, nil, width, height, what) }
        case "devices-mac-press", "devices-mac-release":
            // Mac only: `devices-mac-press ID` presses the primary button on the middle of an element, and
            // `devices-mac-release` lets it go at 5, 7, which is outside.
            let down = w[0] == "devices-mac-press"
            guard w.count == (down ? 2 : 1), let content = host.window.contentView else { throw Stop.bad }
            host.devices.begin(steps: true)
            content.layoutSubtreeIfNeeded()
            // As before a turn of the display link: the engine tells which surface the frame loop draws on.
            GpuSurface.reportPlaces(host)
            var at = content.convert(NSPoint(x: 5, y: content.isFlipped ? 7 : content.bounds.height - 7), to: nil)
            if down {
                var found: NSView?
                host.root.walk { n in if n.attrs["id"] == w[1] { found = n.view } }
                guard let view = found else { throw fail("no element \(w[1])") }
                at = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            }
            guard let event = NSEvent.mouseEvent(with: down ? .leftMouseDown : .leftMouseUp, location: at, modifierFlags: [], timestamp: 1, windowNumber: host.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: down ? 1 : 0) else { throw Stop.bad }
            host.devices.mouse(event)
        case "devices-mac":
            // Mac only: what the other steps give by hand comes from AppKit here. The key W and the
            // primary button go down as events of the window, and each line says what a part of the host gave.
            guard w.count == 1 else { throw Stop.bad }
            host.devices.begin(steps: true)
            guard let content = host.window.contentView else { throw Stop.bad }
            let at = content.convert(NSPoint(x: 5, y: content.isFlipped ? 7 : content.bounds.height - 7), to: nil)
            let number = host.window.windowNumber
            if let key = NSEvent.keyEvent(with: .keyDown, location: at, modifierFlags: [], timestamp: 1, windowNumber: number, context: nil, characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13),
                let press = NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 1, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            {
                host.devices.key(key)
                host.devices.mouse(press)
                out.line("devices-mac: a key and a press")
            }
            host.devices.pads.send()
            out.line("devices-mac: pads read")
            // A row of two boxes over one: right, down, and left from the first.
            let boxes = [FocusOrder.Center(NSRect(x: 0, y: 50, width: 10, height: 10)), FocusOrder.Center(NSRect(x: 50, y: 50, width: 10, height: 10)), FocusOrder.Center(NSRect(x: 0, y: 0, width: 10, height: 10))]
            let moves = [5, 3, 4, 0, 1].map { FocusOrder.next(boxes, from: 0, $0).map(String.init) ?? "none" }
            out.line("devices-mac: focus \(moves.joined(separator: " "))")
            let font = FileManager.default.contents(atPath: "/System/Library/Fonts/Supplemental/Georgia.ttf") ?? Data()
            let added = TextEngine.add("Own Font", font)
            let family = Array("own font, serif".utf8).withUnsafeBufferPointer {
                TextEngine.font(boink_font(family: $0.baseAddress, family_len: $0.count, weight: 400, px: 32)).familyName ?? ""
            }
            out.line("devices-mac: font \(added) \(family)")
        case "input":
            // `input WHAT ID [X [Y [Z [W]]]]` (as linux_host.zig): an event at the time of the last frame.
            let names = [
                "key", "pointer", "pointer_leave", "motion", "button", "wheel", "zoom", "touch", "virtual", "lock", "focus",
                "rotation", "unit",
            ]
            guard w.count >= 3, w.count <= 7, let what = names.firstIndex(of: w[1]), let id = UInt64(w[2]) else { throw Stop.bad }
            var v = try w[3...].map { t in
                guard let x = Float(t) else { throw Stop.bad }
                return x
            }
            while v.count < 4 { v.append(0) }
            boink_engine_input(UInt32(what), id, v[0], v[1], v[2], v[3], FrameDriver.stepNow ?? 0)
        case "place":
            // `place NAME X Y W H`: where the surface NAME is; prints whether the game has it.
            let name = Array(w.count == 6 ? w[1].utf8 : "".utf8), v = w.dropFirst(2).compactMap { Float($0) }
            guard w.count == 6, v.count == 4 else { throw Stop.bad }
            out.line("place: \(name.withUnsafeBufferPointer { boink_engine_surface_place($0.baseAddress, $0.count, v[0], v[1], v[2], v[3]) })")
        case "pads":
            // `pads [DEVICE MODEL FAMILY RUMBLE BUTTONS]`: the one gamepad, or none.
            let n = w.dropFirst().compactMap { UInt32($0) }
            guard w.count == 1 || w.count == 6, n.count == w.count - 1 else { throw Stop.bad }
            var pads: [boink_pad] = []
            if n.count == 5 {
                var pad = boink_pad()
                (pad.device, pad.model, pad.time_ns) = (UInt64(n[0]), UInt64(n[1]), FrameDriver.stepNow ?? 0)
                (pad.family, pad.rumble, pad.buttons) = (n[2], n[3], n[4])
                pads = [pad]
            }
            pads.withUnsafeBufferPointer { boink_engine_pads($0.baseAddress, UInt32($0.count)) }
        case "labels":
            guard w.count == 2, StepRun.isQuoted(w[1]) else { throw Stop.bad }
            Array(StepRun.unquoted(w[1]).utf8).withUnsafeBufferPointer { boink_engine_key_labels($0.baseAddress, $0.count) }
        case "app":
            // `app shown|hidden|audio-lost|audio-back|audio-device|flush [MS]`; prints the result.
            let names = ["shown", "hidden", "audio-lost", "audio-back", "audio-device", "flush"]
            guard w.count == 2 || w.count == 3, let what = names.firstIndex(of: w[1]), let ms = w.count == 3 ? UInt32(w[2]) : 0 else { throw Stop.bad }
            out.line("app: \(boink_engine_app(UInt32(what), ms))")
        case "reply":
            // `reply ID STATUS "BODY"` (as linux_host.zig): the step is the answer of request ID, so the real one is dropped.
            guard w.count == 4, let id = UInt32(w[1]), let status = UInt16(w[2]), StepRun.isQuoted(w[3]) else { throw Stop.bad }
            http.cancel(id: id)
            let body = Array(StepRun.unquoted(w[3]).utf8)
            host.turn(.event) {
                body.withUnsafeBufferPointer { boink_engine_http_done(id, status, nil, 0, $0.baseAddress, $0.count) }
                return 1
            }
            host.drain()
        case "send":
            if w.count < 4 || StepRun.isQuoted(w[1]) || !StepRun.isQuoted(w[w.count - 1]) { throw Stop.bad }
            let (n, used) = try locate(w[2..<(w.count - 1)])
            if 2 + used + 1 != w.count { throw Stop.bad }
            try send(n, w[1], StepRun.unquoted(w[w.count - 1]))
        default:
            // type, select, caret, and the Edit menu: the field editor (Editing.swift).
            if try editStep(w) { return }
            // The menu bar (Menus.swift).
            if try menuStep(w) { return }
            // The toolbars (Toolbar.swift).
            if try toolbarStep(w) { return }
            // The status items and the Dock tile (StatusItems.swift).
            if try statusStep(w) { return }
            // The split views and panes (Panes.swift).
            if try panesStep(w) { return }
            // The window (Window.swift) and its accessibility tree (Accessibility.swift).
            if try windowStep(w) { return }
            if try axStep(w) { return }
            // What a driver and a control do to the undo groups (UndoProbe.swift).
            if try undoProbeStep(w) { return }
            // Real Tab keys and the key view loop (TabProbe.swift).
            if try tabProbeStep(w) { return }
            // click, submit, toggle: LOC; fill, choose: LOC "TEXT".
            let verbs: [String: (event: String, data: Bool)] = [
                "click": ("click", false), "submit": ("submit", false), "toggle": ("change", false),
                "fill": ("input", true), "choose": ("change", true),
            ]
            guard let v = verbs[verb] else { throw Stop.bad }
            let nd = v.data ? 1 : 0
            if w.count < 2 + nd { throw Stop.bad }
            let (n, used) = try locate(w[1..<(w.count - nd)])
            if 1 + used + nd != w.count { throw Stop.bad }
            var data = ""
            if v.data {
                if !StepRun.isQuoted(w[w.count - 1]) { throw Stop.bad }
                data = StepRun.unquoted(w[w.count - 1])
            } else if verb == "toggle" {
                data = checked(n) ? "false" : "true"
            }
            if verb == "click" && n.name == Host.toolbarButtonName { try pressToolbarButton(n); return }
            try send(n, v.event, data)
        }
    }

    // MARK: Summary

    /// The views of the step: elements it made that are still there.
    func views() -> Int {
        // As the Linux test host counts them: also the elements with no AppKit view (`app`,
        // `dock-tile`, the parts of a dialog, a menu or a toolbar).
        probe.made.filter { n in n.id.map { host.nodes[$0] === n } == true }.count
    }

    /// The `=` line of a step.
    func summary() {
        let names: [(UInt32, String)] = [
            (UInt32(BOINK_OP_TEMPLATE), "TEMPLATE"), (UInt32(BOINK_OP_PROTO), "PROTO"), (UInt32(BOINK_OP_ATTRDEF), "ATTRDEF"),
            (UInt32(BOINK_OP_HANDLER), "HANDLER"), (UInt32(BOINK_OP_SLOT), "SLOT"), (UInt32(BOINK_OP_CLONE), "CLONE"),
            (UInt32(BOINK_OP_TEXT), "TEXT"), (UInt32(BOINK_OP_ATTR), "ATTR"), (UInt32(BOINK_OP_PROP), "PROP"),
            (UInt32(BOINK_OP_BOOL), "BOOL"), (UInt32(BOINK_OP_STYLE), "STYLE"), (UInt32(BOINK_OP_SUB), "SUB"),
            (UInt32(BOINK_OP_UNSUB), "UNSUB"), (UInt32(BOINK_OP_MOVE), "MOVE"), (UInt32(BOINK_OP_REMOVE), "REMOVE"),
            (UInt32(BOINK_OP_INTRO), "INTRO"), (UInt32(BOINK_OP_LEAVE), "LEAVE"), (UInt32(BOINK_OP_REVIVE), "REVIVE"),
            (UInt32(BOINK_OP_FLIP), "FLIP"), (UInt32(BOINK_OP_TIMER), "TIMER"), (UInt32(BOINK_OP_TIMER_CANCEL), "TIMER_CANCEL"),
        ]
        out.put("=")
        for (code, name) in names {
            if let c = probe.counts[code], c > 0 { out.put(" \(name) \(c)") }
        }
        let leaving = host.anim.leaving.count
        let tasks = boink_engine_test_tasks()
        out.line(" | views \(views()) calls \(probe.calls) blocks \(boink_engine_live_blocks())" + (leaving > 0 ? " leaving \(leaving)" : "") + (tasks > 0 ? " tasks \(tasks)" : ""))
        // The task trace of the step (M9), as the Linux test host prints it.
        var n = 0
        if let trace = boink_engine_test_trace(&n), n > 0 { out.put(bytes: UnsafeBufferPointer(start: trace, count: n)) }
    }

    /// Each list's size and rows on stderr (not the transcript): what the table shows.
    func lists() {
        host.root.walk { n in
            guard let box = n.view as? ListBox else { return }
            let f = box.frame, t = box.table.frame
            let shown = (0..<box.table.numberOfRows).filter { box.table.view(atColumn: 0, row: $0, makeIfNecessary: false) != nil }.count
            fputs("boink-macos: list \(n.id ?? noHandle): box \(Double(f.width))x\(Double(f.height)), table \(Double(t.width))x\(Double(t.height)), rows \(box.table.numberOfRows), views \(shown), window \(box.window != nil), hidden \(box.isHiddenOrHasHiddenAncestor)\n", __stderrp)
        }
    }

    // MARK: Screenshot

    /// A PNG of the window's content (`NSView.cacheDisplay`), for a person to look at.
    /// `layers`: the layer tree as it is drawn now (`presentation()`, with the animations at
    /// the fake time), which `cacheDisplay` does not show.
    func screenshot(_ path: String, layers: Bool = false) {
        guard let view = host.window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            // No interpolation of the rect: its CGFloat metadata is in libswiftCoreGraphics, which the app does not link.
            fputs("boink-macos: screenshot: no bitmap\n", __stderrp)
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        if layers, let layer = view.layer, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            CATransaction.flush()
            let c = ctx.cgContext
            c.clear(CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh))))
            c.saveGState()
            // The bitmap has the backing scale; the layer tree is in points.
            let scale = Double(rep.pixelsWide) / max(Double(view.bounds.size.width), 1)
            c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            (layer.presentation() ?? layer).render(in: c)
            c.restoreGState()
            fputs("boink-macos: screenshot of the layer tree (presentation \(layer.presentation() != nil))\n", __stderrp)
        }
        // The window's background behind the views, in the window's appearance (the views draw
        // none): a dark run's light text then shows on its dark background.
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            let c = ctx.cgContext
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                c.setBlendMode(.destinationOver)
                c.setFillColor(NSColor.windowBackgroundColor.cgColor)
                c.fill(CGRect(origin: CGPoint(x: 0, y: 0), size: CGSize(width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh))))
            }
        }
        guard let png = rep.representation(using: .png, properties: [:]) else {
            fputs("boink-macos: screenshot: no PNG\n", __stderrp)
            return
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
        } catch {
            fputs("boink-macos: screenshot: \(error)\n", __stderrp)
        }
    }
}

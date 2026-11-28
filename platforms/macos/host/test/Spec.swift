// Spec mode of the test build's step run (step M3): a file whose first line is `test "NAME"`
// is a spec in the canonical step lines of `packages/spec` (`Emit.driver`, host `macos`:
// `tests/spec/emit.roc --host macos --driver`), which the other runners read too. The host
// runs the spec on the real AppKit applier and prints its verdict lines (docs/BOINK_SPECS.md
// 3.4) on stdout; the `dump` step's tree and the log go to stderr.
//
// It is the Swift twin of the spec mode of platforms/macos/engine/linux_host.zig (read the
// two side by side): the same locators, the same steps, the same reasons. Locators:
// `role R "NAME"`, `label "T"`, `text "T"`, `css "TAG"`, each with an optional `@N`. The fake
// clock fires TIMER records and `every` subscriptions (SUB records) on `advance`.
//
// Test only, as Steps.swift.

import AppKit
import BoinkEngine
import BoinkEngineTest

enum SpecBy { case role, label, text, testId, css }

struct SpecLoc {
    var by: SpecBy
    /// The role (`role`) or the locator's word.
    var name: String
    var arg: String
    var nth: Int?
}

extension StepRun {
    static let setupVerbs: Set<String> = ["app", "args", "seed", "initial-location", "file"]

    static func isSpec(_ text: String) -> Bool {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
            if line.isEmpty || line.hasPrefix("#") { continue }
            return line.hasPrefix("test ")
        }
        return false
    }

    /// The macOS element tags of an accessibility role (the vocabulary of `packages/macos`).
    static func roleTags(_ role: String) -> [String]? {
        switch role {
        case "button": return ["button"]
        case "checkbox": return ["checkbox"]
        case "textbox": return ["text-field", "text-area"]
        case "slider": return ["slider"]
        case "combobox", "listbox": return ["dropdown"]
        case "radiogroup", "tablist": return ["segmented"]
        case "progressbar": return ["progress"]
        case "img": return ["image", "asset-image"]
        case "separator": return ["divider"]
        case "list": return ["list"]
        case "listitem": return ["row"]
        default: return nil
        }
    }

    /// The locator at the front of `a` and the words it used.
    func specLoc(_ a: [String]) throws -> (SpecLoc, Int) {
        guard a.count >= 2 else { throw Stop.bad }
        var loc: SpecLoc
        var used = 2
        if a[0] == "role" {
            guard a.count >= 3, !StepRun.isQuoted(a[1]), StepRun.isQuoted(a[2]) else { throw Stop.bad }
            loc = SpecLoc(by: .role, name: a[1], arg: StepRun.unquoted(a[2]), nth: nil)
            used = 3
        } else {
            guard StepRun.isQuoted(a[1]) else { throw Stop.bad }
            let by: SpecBy
            switch a[0] {
            case "label": by = .label
            case "text": by = .text
            case "test-id": by = .testId
            case "css": by = .css
            default: throw Stop.bad
            }
            loc = SpecLoc(by: by, name: a[0], arg: StepRun.unquoted(a[1]), nth: nil)
        }
        if a.count > used, a[used].count > 1, a[used].hasPrefix("@") {
            guard let k = Int(a[used].dropFirst()), k >= 0 else { throw Stop.bad }
            loc.nth = k
            used += 1
        }
        return (loc, used)
    }

    func specMatch(_ n: Node, _ l: SpecLoc) -> Bool {
        guard n.name != nil, n !== host.root else { return false }
        switch l.by {
        case .css:
            return StepRun.tag(n) == l.arg
        case .role:
            guard let tags = StepRun.roleTags(l.name), tags.contains(StepRun.tag(n)) else { return false }
            return l.arg.isEmpty || text(n) == l.arg
        case .label:
            guard let t = n.attrs["title"] ?? n.attrs["placeholder"] else { return false }
            return t == l.arg
        case .text:
            // The innermost element whose text is exactly the string.
            if text(n) != l.arg { return false }
            for kid in n.children where kid.name != nil && text(kid) == l.arg { return false }
            return true
        case .testId:
            return false
        }
    }

    func specAll(_ n: Node, _ l: SpecLoc, _ found: inout [Node]) {
        if specMatch(n, l) { found.append(n) }
        for kid in n.children { specAll(kid, l, &found) }
    }

    /// The one element of the locator (with `@N`, the Nth).
    func specOne(_ l: SpecLoc) throws -> Node {
        if l.by == .testId { throw fail("the macOS runner has no test ids") }
        var found: [Node] = []
        specAll(host.root, l, &found)
        if let k = l.nth {
            if k >= found.count { throw fail("\(l.name) \"\(l.arg)\" @\(k): \(found.count) found") }
            return found[k]
        }
        if found.count != 1 { throw fail("\(l.name) \"\(l.arg)\": \(found.count) found, 1 expected") }
        return found[0]
    }

    func specCount(_ l: SpecLoc) throws -> Int {
        if l.by == .testId { throw fail("the macOS runner has no test ids") }
        var found: [Node] = []
        specAll(host.root, l, &found)
        if let k = l.nth { return k < found.count ? 1 : 0 }
        return found.count
    }

    /// The records of the last action that write the tree.
    func writes() -> Int {
        let codes: [UInt32] = [
            UInt32(BOINK_OP_CLONE), UInt32(BOINK_OP_TEXT), UInt32(BOINK_OP_ATTR), UInt32(BOINK_OP_PROP),
            UInt32(BOINK_OP_BOOL), UInt32(BOINK_OP_STYLE), UInt32(BOINK_OP_MOVE), UInt32(BOINK_OP_REMOVE),
        ]
        return codes.reduce(0) { $0 + (probe.counts[$1] ?? 0) }
    }

    func expectNum(_ what: String, _ got: Int, _ want: UInt64) throws {
        if UInt64(got) != want { throw fail("\(what): got \(got)") }
    }

    func expectStr(_ got: String, _ want: String) throws {
        if got != want { throw fail("got \"\(got)\"") }
    }

    func num(_ w: String) throws -> UInt64 {
        guard let k = UInt64(w) else { throw Stop.bad }
        return k
    }

    func text1(_ w: [String], _ at: Int) throws -> String {
        guard at < w.count, StepRun.isQuoted(w[at]) else { throw Stop.bad }
        return StepRun.unquoted(w[at])
    }

    /// One step of a spec: the verbs of `Step.macos_runs`. A failed expect is `Stop.failed`
    /// with its reason in `reason`; a verb the runner does not read is `Stop.bad`.
    func specStep(_ w: [String]) throws {
        let verb = w[0]
        let rest = Array(w.dropFirst())
        switch verb {
        case "advance":
            guard rest.count == 1 else { throw Stop.bad }
            probe.reset()
            try advance(Int64(try num(rest[0])))
            return
        case "expect-law":
            guard rest.isEmpty else { throw Stop.bad }
            if out.violations != 0 { throw fail("\(out.violations) convention reports") }
            return
        case "dump":
            guard rest.isEmpty else { throw Stop.bad }
            let before = out.count
            dump(host.root, 0)
            out.put("\n")
            out.moveToStderr(from: before)
            return
        case "expect-calls", "expect-writes", "expect-blocks", "expect-subs":
            guard rest.count == 1 else { throw Stop.bad }
            let want = try num(rest[0])
            switch verb {
            case "expect-calls": try expectNum("calls", Int(probe.calls), want)
            case "expect-writes": try expectNum("writes", writes(), want)
            case "expect-blocks": try expectNum("blocks", Int(boink_engine_live_blocks()), want)
            default: try expectNum("subs", clock.subs, want)
            }
            return
        default:
            break
        }
        let (l, used) = try specLoc(rest)
        let args = Array(rest[used...])
        // Checks that need no single element.
        if verb == "expect-absent" {
            guard args.isEmpty else { throw Stop.bad }
            let n = try specCount(l)
            if n != 0 { throw fail("\(n) found") }
            return
        }
        if verb == "expect-count" {
            guard args.count == 1 else { throw Stop.bad }
            try expectNum("count", try specCount(l), try num(args[0]))
            return
        }
        let n = try specOne(l)
        switch verb {
        case "expect-visible":
            guard args.isEmpty else { throw Stop.bad }
            return
        case "expect-text":
            guard args.count == 1 else { throw Stop.bad }
            try expectStr(text(n), try text1(args, 0))
            return
        case "expect-value":
            guard args.count == 1 else { throw Stop.bad }
            try expectStr(n.attrs["value"] ?? text(n), try text1(args, 0))
            return
        case "expect-attr":
            guard args.count == 2 else { throw Stop.bad }
            let name = try text1(args, 0)
            guard let got = n.attrs[name] else { throw fail("no attribute \"\(name)\"") }
            try expectStr(got, try text1(args, 1))
            return
        case "expect-no-attr":
            guard args.count == 1 else { throw Stop.bad }
            let name = try text1(args, 0)
            if let v = n.attrs[name] { throw fail("attribute \"\(name)\" is \"\(v)\"") }
            return
        case "expect-rows":
            // The table's rows (C3): the whole list, mounted or not.
            guard args.count == 1 else { throw Stop.bad }
            guard let box = n.view as? ListBox else { throw fail("not a list") }
            fputs(box.countsLine(n), __stderrp)
            try expectNum("rows", box.table.numberOfRows, try num(args[0]))
            return
        case "expect-views":
            // The cell views the table holds (C2): only the rows in sight have one.
            guard args.count == 2 else { throw Stop.bad }
            guard let box = n.view as? ListBox else { throw fail("not a list") }
            let got = box.viewCount
            fputs(box.countsLine(n), __stderrp)
            let fewest = Int(try num(args[0]))
            let most = Int(try num(args[1]))
            if got < fewest || got > most { throw fail("views: got \(got)") }
            return
        case "expect-checked", "expect-disabled":
            guard args.count == 1, args[0] == "true" || args[0] == "false" else { throw Stop.bad }
            let want = args[0] == "true"
            let got = verb == "expect-checked" ? checked(n) : n.attrs["enabled"] == "false"
            if got != want { throw fail("got \(got ? "true" : "false")") }
            return
        default:
            break
        }
        // Actions: one event at the element.
        probe.reset()
        switch verb {
        case "click", "submit":
            guard args.isEmpty else { throw Stop.bad }
            if verb == "click", n.name == Host.elementName("row"), let box = n.parent?.view as? ListBox {
                // A click on a table row selects it, as the user does: the table's selection.
                box.select(n)
            } else {
                try send(n, verb, "")
            }
        case "scroll":
            // The list scrolled so row FIRST is the first in sight; the list then reports
            // the rows it sees (A5). COUNT is the Linux test host's, which has no table.
            guard args.count == 2, let first = Int(args[0]), Int(args[1]) != nil else { throw Stop.bad }
            guard let box = n.view as? ListBox else { throw fail("not a list") }
            host.window.display()
            box.scroll(toRow: first)
            settleLists()
        case "fill":
            guard args.count == 1 else { throw Stop.bad }
            try send(n, "input", try text1(args, 0))
        case "select-option":
            guard args.count == 1 else { throw Stop.bad }
            try send(n, "change", try text1(args, 0))
        case "slide":
            guard args.count == 1 else { throw Stop.bad }
            try send(n, "change", args[0])
        case "check", "uncheck":
            guard args.isEmpty else { throw Stop.bad }
            let want = verb == "check"
            if checked(n) != want { try send(n, "change", want ? "true" : "false") }
        default:
            throw Stop.bad
        }
    }

    /// Let each windowed list report the rows in sight, as it does once the run loop is idle
    /// (`ListBox.queueReport`), until the engine has them: a report draws the rows it names.
    func settleLists() {
        for _ in 0..<4 {
            var lists: [ListBox] = []
            host.root.walk { n in if let box = n.view as? ListBox, box.windowed { lists.append(box) } }
            host.window.display()
            var sent = false
            for box in lists where box.report() { sent = true }
            if !sent { return }
        }
    }

    /// Run a spec: the verdict lines on stdout. Exit 0 passed, 1 a failed step, 2 a bad file.
    func spec(_ text: String) -> Int32 {
        out.spec = true
        var name = ""
        var flags = ""
        var list: [(text: String, place: String, w: [String])] = []
        var lineNo = 0
        let ws = CharacterSet(charactersIn: " \t\r")
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNo += 1
            let line = raw.trimmingCharacters(in: ws)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let (w, cut) = try? StepRun.wordsCut(line), !w.isEmpty else {
                fputs("bad line \(lineNo)\n", __stderrp)
                return 2
            }
            let bytes = Array(line.utf8)
            let head = String(decoding: bytes[0..<cut], as: UTF8.self).trimmingCharacters(in: ws)
            let place = cut < bytes.count ? String(decoding: bytes[(cut + 1)...], as: UTF8.self).trimmingCharacters(in: ws) : ""
            if w[0] == "test" {
                guard w.count == 2, StepRun.isQuoted(w[1]), name.isEmpty else {
                    fputs("bad spec near line \(lineNo)\n", __stderrp)
                    return 2
                }
                name = String(head.dropFirst("test ".count)).trimmingCharacters(in: ws)
                continue
            }
            if StepRun.setupVerbs.contains(w[0]) {
                if w[0] == "args", w.count == 2, StepRun.isQuoted(w[1]) { flags = StepRun.unquoted(w[1]) }
                continue
            }
            if list.count >= StepRun.maxSteps {
                fputs("more than \(StepRun.maxSteps) steps\n", __stderrp)
                return 2
            }
            list.append((head, place, w))
        }
        guard !name.isEmpty, !list.isEmpty else {
            fputs("bad spec near line \(lineNo)\n", __stderrp)
            return 2
        }
        started = true
        host.start(flags: flags, check: true)
        out.line("test \(name)")
        var failed: Int?
        for (i, st) in list.enumerated() {
            let k = i + 1
            if failed != nil {
                out.line("skip \(k) \(st.text)")
                continue
            }
            do {
                try specStep(st.w)
                // One display pass, as the window server would give a shown window.
                host.window.display()
                settleLists()
                out.line("ok \(k) \(st.text)")
            } catch {
                failed = k
                let why = (error as? Stop) == .bad ? "the macOS runner does not read this step" : reason
                out.line("fail \(k) \(st.text) # \(st.place): \(why)")
            }
        }
        if let k = failed {
            out.line("failed at step \(k) of \(list.count)")
            return 1
        }
        out.line("passed \(list.count) of \(list.count)")
        return 0
    }
}

// The scripted cases of tests/mobile/anim/registry.cases: the plan rules (design 6.1) and the registry rows (6.2) on a fake player,
// and those of tests/mobile/anim/play.cases (docs/KEYFRAMES_DESIGN.md 2). The Kotlin host reads the same files; the play logs of both must be byte-equal to the lines of the case.
import Foundation

extension Mirror {
    /// A node for a case: a bare element in block `block`, the last child of `parent`, with static attributes.
    func makeForTest(_ id: Int, block: UInt64, parent: Int, attrs: [(String, String)], tag: String = "column") {
        t.generations += 1
        let defs = attrs.map { AttrDef(code: Wire.staticAttr, name: $0.0, value: $0.1) }
        var n = Node(id: id, generation: t.generations, block: block, tmpl: Wire.none, base: id, kind: Wire.element, name: tag, defs: defs)
        n.parent = parent
        t.nodes[id] = n
        t.nodes[parent]!.kids.append(id)
    }

    /// REMOVE of a node and everything under it: the events, children first.
    func removeForTest(_ id: Int) -> [Event] {
        var out: [Event] = []
        if let p = t.nodes[id]?.parent { t.nodes[p]!.kids.removeAll { $0 == id } }
        Mirror.drop(&t, id, &out)
        return out
    }

    func setLeaving(_ keys: [NodeKey], _ on: Bool) {
        for k in keys { t.nodes[k.id]!.leaving = on }
    }

    func siblingRange(_ first: Int, _ last: Int) -> [NodeKey] {
        let p = t.nodes[first]!.parent!
        let kids = t.nodes[p]!.kids
        return kids[kids.firstIndex(of: first)!...kids.firstIndex(of: last)!].map { t.nodes[$0]!.key }
    }
}

struct CaseResult {
    var name: String
    var errors: [String] = []
}

final class CaseRun {
    let mirror = Mirror()
    let runner = FakeRunner()
    let animator: Animator
    let log: ReasonLog
    var events: [Event] = []
    var expectPlays: [String] = []
    var expectReasons: [String] = []
    var counted = false
    var errors: [String] = []

    init() {
        log = ReasonLog()
        runner.autoEnd = false
        runner.guards = false
        animator = Animator(mirror: mirror, runner: runner, cache: SpecCache(os: .android, log: log))
        runner.animator = animator
        animator.onLeft = { [unowned self] _ in self.animator.applied([], turn: self.animator.turn) }
    }

    func fail(_ s: String) { errors.append(s) }

    func finish() {
        if !expectPlays.isEmpty || !counted {
            let got = lines(animator.playsJSONL)
            if got != expectPlays { fail("play log differs\n    got:  \(got.joined(separator: "\n          "))\n    want: \(expectPlays.joined(separator: "\n          "))") }
        }
        if log.lines != expectReasons { fail("reason log differs: got \(log.lines), want \(expectReasons)") }
    }
}

func runCases(_ path: String) -> [CaseResult] {
    var aliases: [String: String] = [:]
    var results: [CaseResult] = []
    var run: CaseRun?
    var name = ""
    func close() {
        if let r = run {
            r.finish()
            results.append(CaseResult(name: name, errors: r.errors))
        }
    }
    for (ln, raw) in readText(path).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let line = String(raw)
        if line.isEmpty || line.hasPrefix("#") { continue }
        let w = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let rest = { (n: Int) in w.dropFirst(n).joined(separator: " ") }
        let at = "\(path):\(ln + 1)"
        switch w[0] {
        case "spec": aliases[w[1]] = rest(2); continue
        case "case":
            close()
            name = w[1]
            run = CaseRun()
            continue
        default: break
        }
        guard let r = run else { continue }
        if !r.errors.isEmpty { continue }
        func attrs(_ ws: ArraySlice<String>) -> (block: UInt64, parent: Int, attrs: [(String, String)]) {
            var block: UInt64 = 0, parent = 0
            var a: [(String, String)] = []
            for x in ws {
                let kv = x.split(separator: "=", maxSplits: 1).map(String.init)
                switch kv[0] {
                case "block": block = UInt64(kv[1])!
                case "parent": parent = Int(kv[1])!
                case "in", "out", "t", "animate", "play": a.append(("data-boink-\(kv[0])", aliases[kv[1]] ?? ""))
                default: r.fail("\(at): unknown field \(kv[0])")
                }
            }
            return (block, parent, a)
        }
        switch w[0] {
        case "node":
            let a = attrs(w[2...])
            r.mirror.makeForTest(Int(w[1])!, block: a.block, parent: a.parent, attrs: a.attrs)
        case "nodes":
            let a = attrs(w[3...])
            for k in 0..<Int(w[2])! { r.mirror.makeForTest(Int(w[1])! + k, block: a.block, parent: a.parent, attrs: a.attrs) }
        case "batch": r.events = []; r.runner.flips = []
        case "intro": r.events.append(.intro(block: UInt64(w[1])!, range: r.mirror.siblingRange(Int(w[2])!, Int(w[3])!)))
        case "leave": r.events.append(.leave(block: UInt64(w[1])!, range: r.mirror.siblingRange(Int(w[2])!, Int(w[3])!)))
        case "revive": r.events.append(.revive(block: UInt64(w[1])!, range: r.mirror.siblingRange(Int(w[2])!, Int(w[3])!)))
        case "pose":
            let key = r.mirror.node(Int(w[1])!)!.key
            r.events.append(.pose(key, new: w[2] == "-" ? "" : aliases[w[2]] ?? ""))
        case "flip": r.events.append(.flip(r.mirror.node(Int(w[1])!)!.key))
        case "moves":
            let got = r.runner.flips.joined().filter { !$0.jump }.map(\.node.id)
            if got != w.dropFirst().map({ Int($0)! }) { r.fail("\(at): the player got \(got)") }
        case "claim":
            let got = (0..<Int(w[1])!).filter { _ in r.animator.plan.claimMove() }.count
            if got != Int(w[2])! { r.fail("\(at): \(got) moves, want \(w[2])") }
        case "gone": r.events += r.mirror.removeForTest(Int(w[1])!)
        case "commit": r.animator.applied(r.events, turn: r.animator.turn)
        case "made": r.events.append(.made((Int(w[1])!...Int(w[2])!).map { n in PlayMark(node: r.mirror.node(n)!.key, text: r.mirror.node(n)!.attr("data-boink-play")!) }))
        case "running":
            if r.runner.running.count != Int(w[1])! { r.fail("\(at): \(r.runner.running.keys.sorted()) run, want \(w[1])") }
        case "end":
            r.runner.running[Int(w[1])!] = nil
            r.animator.ended(Int(w[1])!)
        // A `play:` (an id below 0) runs on: a case ends one by its id.
        case "endall": for id in r.runner.running.keys.sorted() where id > 0 { r.runner.running[id] = nil; r.animator.ended(id) }
        case "time": r.runner.advance(Double(w[1])! - r.runner.now)
        case "turn":
            if r.runner.turns.isEmpty { r.fail("\(at): turn with an empty queue") } else { r.animator.runTurn(r.runner.turns.removeFirst()) }
        case "queued":
            if r.runner.turns.count != Int(w[1])! { r.fail("\(at): queued \(r.runner.turns.count), want \(w[1])") }
        case "container": r.animator.hasContainer = w[1] == "on"
        case "reduced": r.animator.reducedMotion = w[1] == "on"
        case "background": if w[1] == "on" { r.animator.enterBackground() } else { r.animator.enterForeground() }
        case "count":
            r.counted = true
            let want = Int(w[1])!
            let text = rest(2)
            let got = lines(r.animator.playsJSONL).filter { $0.contains(text) }.count
            if got != want { r.fail("\(at): count \(text): \(got), want \(want)") }
        case ">": r.expectPlays.append(rest(1))
        case "!": r.expectReasons.append(rest(1))
        default: r.fail("\(at): unknown command \(w[0])")
        }
    }
    close()
    return results
}

func caseTests() {
    for (file, least) in [("registry", 30), ("play", 15)] {
        let results = runCases("tests/mobile/anim/\(file).cases")
        check(results.count >= least, "\(file) cases: \(results.count)")
        for r in results {
            test("\(file) case \(r.name)") { for e in r.errors { check(false, "\(r.name): \(e)") } }
        }
    }
}

// ---------------------------------------------------------------- tests/mobile/nav/stack.cases

/// The host rules of the native stack (Core/Nav.swift), where the case is the container. The Kotlin host reads the same file.
func runStackCases(_ path: String) -> [CaseResult] {
    var aliases: [String: String] = [:]
    var results: [CaseResult] = []
    var run: CaseRun?
    var name = ""
    var gesture: NodeKey?
    func close() {
        if let r = run {
            r.finish()
            results.append(CaseResult(name: name, errors: r.errors))
        }
    }
    for raw in readText(path).split(separator: "\n", omittingEmptySubsequences: false) {
        let line = String(raw)
        if line.isEmpty || line.hasPrefix("#") { continue }
        let w = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        let rest = { (n: Int) in w.dropFirst(n).joined(separator: " ") }
        switch w[0] {
        case "spec": aliases[w[1]] = rest(2); continue
        case "case":
            close()
            name = w[1]
            run = CaseRun()
            gesture = nil
            continue
        default: break
        }
        guard let r = run else { continue }
        func node(_ s: String) -> Node { r.mirror.node(Int(s)!)! }
        func expect<T: Equatable>(_ got: T, _ want: T) { if got != want { r.fail("`\(line)`: got \(got)") } }
        switch w[0] {
        case "node":
            var block: UInt64 = 0, parent = 0
            var attrs: [(String, String)] = []
            for x in w.dropFirst(3) {
                // NV11: a flag, present with an empty value.
                if x == Screens.selectedAttr {
                    attrs.append((x, ""))
                    continue
                }
                let kv = x.split(separator: "=", maxSplits: 1).map(String.init)
                switch kv[0] {
                case "block": block = UInt64(kv[1])!
                case "parent": parent = Int(kv[1])!
                case "out": attrs.append(("data-boink-out", aliases[kv[1]] ?? kv[1]))
                case "present": attrs.append((Screens.presentAttr, kv[1]))
                default: r.fail("`\(line)`: unknown field \(kv[0])")
                }
            }
            r.mirror.makeForTest(Int(w[1])!, block: block, parent: parent, attrs: attrs, tag: w[2])
        case "container":
            if w[1] == "off" { r.animator.detach() } else if w.count > 2 { r.animator.attach(transitionMs: Double(w[2])!) } else { r.animator.attach() }
        case "batch": r.events = []
        case "commit": r.animator.applied(r.events, turn: r.animator.turn)
        case "leave", "revive":
            let range = r.mirror.siblingRange(Int(w[2])!, Int(w[3])!)
            r.mirror.setLeaving(range, w[0] == "leave")
            r.events.append(w[0] == "leave" ? .leave(block: UInt64(w[1])!, range: range) : .revive(block: UInt64(w[1])!, range: range))
        case "gone": r.events += r.mirror.removeForTest(Int(w[1])!)
        case "screens": expect(Screens.live(r.mirror).map(\.id), w.dropFirst().map { Int($0)! })
        case "groups": expect(Screens.groups(r.mirror).map { $0.map { String($0.id) }.joined(separator: " ") }.joined(separator: " | "), rest(1))
        case "tabs": expect(Screens.tabs(r.mirror).map(\.id), w.dropFirst().map { Int($0)! })
        case "selected": expect(Screens.selected(r.mirror), Int(w[1])!)
        case "close": expect(Screens.closeCount(r.mirror, node(w[1]).key), Int(w[2])!)
        case "gesture":
            if w[1] == "start" { gesture = Screens.gestureStart(r.mirror) } else { expect(Screens.gestureEnd(r.mirror, gesture) ? "sent" : "ignored", w[2]) }
        case "event": expect(Screens.dropped(r.mirror, node(w[1])) ? "dropped" : "sent", w[2])
        // GP4: the dialog that shows (A1), and where a Back goes first (A2).
        case "dialog": expect(Screens.dialog(r.mirror).map { String($0.id) } ?? "none", w[1])
        case "back": expect(Screens.backToDialog(r.mirror).map { "dialog \($0.id)" } ?? "router", rest(1))
        case "ended": r.animator.screenEnded(node(w[1]).key)
        case "end":
            r.runner.running[Int(w[1])!] = nil
            r.animator.ended(Int(w[1])!)
        case "time": r.runner.advance(Double(w[1])! - r.runner.now)
        case "turn":
            if r.runner.turns.isEmpty { r.fail("turn with an empty queue") } else { r.animator.runTurn(r.runner.turns.removeFirst()) }
        case "queued": expect(r.runner.turns.count, Int(w[1])!)
        case "reduced": r.animator.reducedMotion = w[1] == "on"
        case "background": if w[1] == "on" { r.animator.enterBackground() } else { r.animator.enterForeground() }
        case "agree": expect(Screens.disagreement(r.mirror, entries: Int(w[1])!) == nil ? "ok" : "differs", w[2])
        case ">": r.expectPlays.append(rest(1))
        case "!": r.expectReasons.append(rest(1))
        default: r.fail("`\(line)`: unknown command")
        }
    }
    close()
    return results
}

func stackCaseTests() {
    let results = runStackCases("tests/mobile/nav/stack.cases")
    check(results.count >= 19, "stack cases: \(results.count)")
    for r in results {
        test("stack case \(r.name)") { for e in r.errors { check(false, "\(r.name): \(e)") } }
    }
}

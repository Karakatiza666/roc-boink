// The animation player of the macOS host (step M16 of the macOS parity plan, T18c; section
// 2.2): the engine's INTRO, LEAVE, REVIVE and FLIP records (boink_engine.h) played with Core
// Animation on the layers of the nodes' views. The specs are the `data-boink-*` attributes
// of the nodes (`packages/macos/MacAnim.roc`, the keyframes wire); they are no view
// attributes (the applier keeps them in the mirror only).
//
// - Spec: parsed once per distinct text (the TEMPLATE record parses its static ones), so
//   at most once per template. `keyframes duration= delay= easing= frames= [always]
//   [global]`; a frame's fields are `opacity` and the transform functions `translate`,
//   `shift` (multiples of the FLIP delta), `scale`, `rotate`. A spec that does not play is
//   one `check:` line.
// - Play: per animated view, one `CAKeyframeAnimation` per key path (`opacity`,
//   `transform`): `keyTimes` from the frame offsets (the own state added at 0 and 1 where a
//   frame is missing), `timingFunction` the spec's cubic Bézier (or linear), fill both ways.
//   An outro plays the frames reversed (the closed state at its end) and holds its end
//   until the nodes go. A spring timing (MAA4b, `easing=spring(mass,stiffness,damping)`, no
//   `duration=`) plays one `CASpringAnimation` per key path instead, from the closed state to
//   the open one (or back) from rest; the play lasts the spring's `settlingDuration`. A FLIP
//   with a spring timing does not play.
// - Records: INTRO and LEAVE name a block's range; its own marked elements play, and the
//   marked elements of blocks inside it whose spec is `global`. The plays start at the
//   batch's end, after its layout, when the views exist (C1). A LEAVE whose range plays
//   nothing is given back at once (`boink_engine_left` after the batch); one whose plays
//   end is given back when its last outro ends (the animation's completion). REVIVE turns
//   the outros into the intros from where they are, and a LEAVE over an intro turns it the same
//   way: the new play starts at the progress `p0` where its easing gives the value that the old
//   play draws now (`AnimTurn.turn`; `1 - p` only for a symmetric easing; AN13, defect D3), so the
//   layer goes on from its `presentation()` value. A play over a running one starts at once (no delay).
// - FLIP (plain stacks of views only; the rows of a windowed list are NSTableView rows,
//   which AppKit moves itself): the record keeps the places of the marked items before the anchor (their frames,
//   with the offset of a running FLIP), before the batch moves anything; after the batch's
//   layout each item that moved plays its `data-boink-animate` spec as an additive
//   transform from the old place (`shift(1,1)`: the whole delta) to the new one. One play
//   per node: an item that plays an intro or an outro does not FLIP.
// - Table rows: an INTRO of rows of a `list` plays no layer: the table inserts them with
//   `insertRows(at:withAnimation:)` and the row kind's effect (`row effect=fade|slide|gap`, MAA2:
//   `.effectFade`, `.slideUp`, `.slideDown`, `.slideLeft`, `.slideRight`, `.effectGap`). A LEAVE of
//   rows of a `list` plays no layer: the rows are given back at once and the table removes them
//   with `removeRows(at:withAnimation:)` and the effect. Under Reduce Motion a slide or a gap is
//   `.effectFade`, unless the spec has `always`. In a windowed list only a model insert or removal inside the window has
//   a record, so a row that a scroll or an edge crossing mounts or unmounts does not fade.
// - Swaps (MAA3, `swap kind=fade|push|movein|reveal [edge=...] duration=D`, `transition:swap` on
//   a stack): a container whose children a batch removes and inserts (a branch of an `{#if}` goes
//   and another comes) plays one `CATransition` on its layer, of the spec's type and edge, at the
//   batch's end. The container's own intro and outro play nothing. Under Reduce Motion a push, a
//   move-in or a reveal is a fade, unless the spec has `always`.
// - Disclosures (MAA4a, `disclose duration=D`, `in:disclose` and `out:disclose` on a stack child):
//   the child shows or hides with its `NSStackView`'s layout animated: `isHidden` changes in an
//   `NSAnimationContext` group with `allowsImplicitAnimation`, and the stack lays out in the group
//   (`layoutSubtreeIfNeeded`), so it opens or closes the child's place and the neighbours move. An
//   intro first hides the child at once (the batch laid it out shown). An outro keeps the node
//   until the group's duration ends, as a layer outro does. A stack with such a child is
//   arranged by NSStackView, never framed (Frames.swift). Under Reduce Motion it does not play,
//   unless `always`: the child shows at once, and goes at once.
// - Loops (K5, `play:`, `data-boink-play`): a node with the mark plays its keyframes from the end of
//   the batch that made it (also the first mount) until it goes, as additive animations of their own
//   keys (`boink.play.*`) on its layer: Core Animation repeats them (`repeatCount`, `autoreverses`;
//   with `autoreverses` a count is a pass and its pass back, so the count is half the passes). The
//   delay is once; in it and after the last pass the layer has its own state (no fill). An intro or
//   an outro is not additive, so the loop's animations go back on top after it. No exit waits for a
//   loop, and a REVIVE does not start it again. Under Reduce Motion a loop without `always` does not
//   play; when the setting goes on the loops stop, and when it goes off an endless one starts at its
//   first pass. A duration of 0, a spring with passes, or a kind that is not `keyframes` does not
//   play: one log line for each text.
// - Reduced motion (`accessibilityDisplayShouldReduceMotion`): a spec without `always`
//   has duration 0: an intro shows the own state, an outro ends at once. A table row's fade
//   follows the same rule: under Reduce Motion the table inserts and removes the row with no
//   animation unless its spec has `always`. The spec mode's `motion reduce` step sets it.
//
// A test build's spec mode (test/Spec.swift) runs the plays on the fake clock: each
// animated layer has `speed = 0` and `timeOffset = t`, `advance` moves `t` and ends the
// plays that are due, so `presentation()` gives the values at a chosen time and `left`
// happens in fake time. Those parts are `#if BOINK_TEST`.

import AppKit
import BoinkEngine

/// One frame of a spec: its offset (0 to 1) and its fields, nil for the own state.
struct AnimFrame {
    var t: Double
    var v: [Double?] = Array(repeating: nil, count: AnimSpec.fields.count)
}

/// A parsed spec.
struct AnimSpec {
    /// The fields of a frame, in `MacAnim.Frame` order, and the own state of a layer.
    static let fields = ["opacity", "dx", "dy", "mx", "my", "sx", "sy", "rotate"]
    static let own: [Double] = [1, 0, 0, 0, 0, 1, 1, 0]

    var duration = 0.4
    var delay = 0.0
    /// The control points of the timing function; nil: linear.
    var bezier: [Float]?
    var frames: [AnimFrame] = []
    var always = false
    var global = false
    /// A table row kind (`row effect=fade|slide|gap [dir=...]`, MAA2): the effect, and a slide's
    /// direction (nil: Down for an insert, Up for a removal). nil: a layer play.
    var row: (effect: RowEffect, dir: RowEffect?)?
    /// A swap (`swap kind=fade|push|movein|reveal [edge=...] duration=D`, MAA3): the
    /// `CATransition` the container's layer plays when a batch swaps its children. nil: not a swap.
    var swap: (kind: SwapKind, edge: SwapEdge)?
    /// A disclosure (`disclose duration=D`, MAA4a): no frames, the stack animates the child's
    /// `isHidden` and its layout for `duration`.
    var disclose = false
    /// A spring timing (`easing=spring(m,k,c)`, MAA4b): mass, stiffness, damping; `duration` is
    /// its `settlingDuration`. nil: the `bezier` curve.
    var spring: [Double]?
    /// The passes of a `play:` (`repeat=N|forever`, K5); 0 is forever. Each second pass plays
    /// back with `alternate`. Only a loop reads them.
    var passes = 1
    var alternate = false

    /// The timing as `AnimTurn` takes it.
    var curve: AnimCurve { AnimCurve(bezier: bezier?.map { Double($0) }, spring: spring, duration: duration) }

    /// `disclose duration=D [always] [global]`.
    static func parseDisclose(_ words: [String]) -> Result<AnimSpec, Bad> {
        var spec = AnimSpec()
        spec.duration = 0.25
        spec.disclose = true
        for w in words.dropFirst() {
            switch w {
            case "always": spec.always = true
            case "global": spec.global = true
            default:
                if w.hasPrefix("duration=") {
                    guard let ms = UInt32(w.dropFirst("duration=".count)) else { return .failure(.why("a bad duration")) }
                    spec.duration = Double(ms) / 1000
                }
            }
        }
        return .success(spec)
    }

    /// Whether node `n` discloses (a `disclose` spec on either side): its stack is not framed.
    static func discloses(_ n: Node) -> Bool {
        ["data-boink-in", "data-boink-out", "data-boink-t"].contains { n.attrs[$0]?.hasPrefix("disclose") == true }
    }

    /// `swap kind=K [edge=E] duration=D [always] [global]`.
    static func parseSwap(_ words: [String]) -> Result<AnimSpec, Bad> {
        var spec = AnimSpec()
        spec.duration = 0.25
        var kind: SwapKind?
        var edge = SwapEdge.left
        for w in words.dropFirst() {
            switch w {
            case "always": spec.always = true
            case "global": spec.global = true
            case "kind=fade": kind = .fade
            case "kind=push": kind = .push
            case "kind=movein": kind = .moveIn
            case "kind=reveal": kind = .reveal
            case "edge=left": edge = .left
            case "edge=right": edge = .right
            case "edge=top": edge = .top
            case "edge=bottom": edge = .bottom
            default:
                if w.hasPrefix("kind=") { return .failure(.why("an unknown swap kind (fade, push, movein, reveal)")) }
                if w.hasPrefix("edge=") { return .failure(.why("an unknown swap edge (left, right, top, bottom)")) }
                if w.hasPrefix("duration=") {
                    guard let ms = UInt32(w.dropFirst("duration=".count)) else { return .failure(.why("a bad duration")) }
                    spec.duration = Double(ms) / 1000
                }
            }
        }
        guard let k = kind else { return .failure(.why("a swap spec without kind=")) }
        spec.swap = (k, edge)
        return .success(spec)
    }

    /// The effect of a row kind for a row that comes (`insert`) or goes.
    func rowEffect(insert: Bool) -> RowEffect? {
        guard let r = row else { return nil }
        if r.effect != .slideDown { return r.effect }
        return r.dir ?? (insert ? .slideDown : .slideUp)
    }

    /// `row effect=E [dir=D] [always] [global]`.
    static func parseRow(_ words: [String]) -> Result<AnimSpec, Bad> {
        var spec = AnimSpec()
        spec.duration = 0
        var effect: RowEffect?
        var dir: RowEffect?
        var slide = false
        for w in words.dropFirst() {
            switch w {
            case "always": spec.always = true
            case "global": spec.global = true
            case "effect=fade": effect = .fade
            case "effect=gap": effect = .gap
            case "effect=slide": effect = .slideDown; slide = true
            case "dir=up": dir = .slideUp
            case "dir=down": dir = .slideDown
            case "dir=left": dir = .slideLeft
            case "dir=right": dir = .slideRight
            default:
                if w.hasPrefix("effect=") { return .failure(.why("an unknown row effect (fade, slide, gap)")) }
                if w.hasPrefix("dir=") { return .failure(.why("an unknown row direction (up, down, left, right)")) }
            }
        }
        guard let e = effect else { return .failure(.why("a row spec without effect=")) }
        spec.row = (e, slide ? dir : nil)
        return .success(spec)
    }

    /// The frames with the own state at 0 and at 1 where they have none, every field set.
    func full() -> [(t: Double, v: [Double])] {
        var out: [(t: Double, v: [Double])] = frames.map { f in
            (f.t, (0..<AnimSpec.own.count).map { f.v[$0] ?? AnimSpec.own[$0] })
        }
        if let first = frames.first, first.t > 0 { out.insert((0, AnimSpec.own), at: 0) }
        if let last = frames.last, last.t < 1 { out.append((1, AnimSpec.own)) }
        return out
    }

    /// Whether any frame sets field `k`.
    func sets(_ k: Int) -> Bool { frames.contains { $0.v[k] != nil } }

    /// `%XX` decoded.
    static func decode(_ s: String) -> String {
        let b = Array(s.utf8)
        var out: [UInt8] = []
        var i = 0
        while i < b.count {
            if b[i] == 0x25, i + 2 < b.count, let x = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(x)
                i += 3
            } else {
                out.append(b[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `NAME(a,b,...)`: the numbers, or nil when `f` is not that function with `n` of them.
    static func call(_ f: String, _ name: String, _ n: Int) -> [Double]? {
        guard f.hasPrefix(name + "("), f.hasSuffix(")") else { return nil }
        let inner = f.dropFirst(name.count + 1).dropLast()
        let nums = inner.split(separator: ",", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == n, nums.allSatisfy({ $0 != nil }) else { return nil }
        return nums.map { $0! }
    }

    enum Bad: Error { case why(String) }

    static func frames(_ body: String) throws -> [AnimFrame] {
        var out: [AnimFrame] = []
        var rest = Substring(body)
        while !rest.isEmpty {
            guard let pct = rest.firstIndex(of: "%") else { throw Bad.why("a frame without %") }
            guard let t = Double(rest[..<pct]) else { throw Bad.why("a bad frame time") }
            let open = rest.index(after: pct)
            guard open < rest.endIndex, rest[open] == "{", let close = rest[open...].firstIndex(of: "}") else { throw Bad.why("a frame without { }") }
            var f = AnimFrame(t: min(max(t / 100, 0), 1))
            for d in rest[rest.index(after: open)..<close].split(separator: ";") {
                guard let colon = d.firstIndex(of: ":") else { throw Bad.why("a declaration without :") }
                let name = String(d[..<colon]), value = String(d[d.index(after: colon)...])
                switch name {
                case "opacity":
                    guard let x = Double(value) else { throw Bad.why("a bad number") }
                    f.v[0] = x
                case "transform":
                    for fn in value.split(separator: " ").map(String.init) {
                        if let a = call(fn, "translate", 2) { f.v[1] = a[0]; f.v[2] = a[1] }
                        else if let a = call(fn, "shift", 2) { f.v[3] = a[0]; f.v[4] = a[1] }
                        else if let a = call(fn, "scale", 2) { f.v[5] = a[0]; f.v[6] = a[1] }
                        else if let a = call(fn, "rotate", 1) { f.v[7] = a[0] }
                        else { throw Bad.why("an unknown transform function (translate, shift, scale, rotate play on macOS)") }
                    }
                default:
                    throw Bad.why("an unknown property (opacity and transform play on macOS)")
                }
            }
            if let last = out.last, f.t < last.t { throw Bad.why("frames out of order") }
            out.append(f)
            rest = rest[rest.index(after: close)...]
        }
        if out.isEmpty { throw Bad.why("no frames") }
        return out
    }

    /// Parse a spec text, or say why it does not play.
    static func parse(_ text: String) -> Result<AnimSpec, Bad> {
        let words = text.split(separator: " ").map(String.init)
        if words.first == "row" { return parseRow(words) }
        if words.first == "swap" { return parseSwap(words) }
        if words.first == "disclose" { return parseDisclose(words) }
        guard words.first == "keyframes" else { return .failure(.why("only keyframes specs play on macOS (macos.MacAnim)")) }
        var spec = AnimSpec()
        var sawFrames = false
        for w in words.dropFirst() {
            if w == "always" { spec.always = true; continue }
            if w == "global" { spec.global = true; continue }
            guard let eq = w.firstIndex(of: "=") else { continue }
            let name = String(w[..<eq]), value = decode(String(w[w.index(after: eq)...]))
            switch name {
            case "duration", "delay":
                guard let ms = UInt32(value) else { return .failure(.why("a bad duration or delay")) }
                if name == "duration" { spec.duration = Double(ms) / 1000 } else { spec.delay = Double(ms) / 1000 }
            case "easing":
                if let sp = call(value, "spring", 3) {
                    guard sp[0] > 0, sp[1] > 0, sp[2] >= 0 else { return .failure(.why("a spring takes a positive mass and stiffness and a damping of 0 or more")) }
                    spec.spring = sp
                } else if value == "linear" { spec.bezier = nil }
                else if let b = call(value, "cubic-bezier", 4) { spec.bezier = b.map { Float($0) } }
                else { return .failure(.why("an unknown easing (linear or cubic-bezier(x1,y1,x2,y2))")) }
            case "repeat":
                guard let n = value == "forever" ? 0 : Int(value), n >= 1 || value == "forever" else { return .failure(.why("a bad repeat (repeat=N or forever, alternate=1)")) }
                spec.passes = n
            case "alternate":
                guard value == "1" || value == "0" else { return .failure(.why("a bad repeat (repeat=N or forever, alternate=1)")) }
                spec.alternate = value == "1"
            case "frames":
                do { spec.frames = try frames(value) } catch let e as Bad { return .failure(e) } catch { return .failure(.why("\(error)")) }
                sawFrames = true
            default:
                continue
            }
        }
        if !sawFrames { return .failure(.why("no frames=")) }
        if let sp = spec.spring {
            if spec.frames.contains(where: { $0.t != 0 && $0.t != 1 }) { return .failure(.why("a spring plays between two states: frames 0% and 100% only")) }
            let probe = CASpringAnimation()
            probe.mass = CGFloat(sp[0])
            probe.stiffness = CGFloat(sp[1])
            probe.damping = CGFloat(sp[2])
            probe.initialVelocity = 0
            spec.duration = probe.settlingDuration
        }
        return .success(spec)
    }
}

/// One play of a node's view.
final class AnimPlay {
    enum Side { case intro, outro }

    let node: Node
    let layer: CALayer
    let spec: AnimSpec
    let side: Side
    /// The player's time (seconds) of progress 0, before the delay.
    let begin: Double
    /// The leaving block of an outro; `noBlock` otherwise.
    let block: UInt64
    /// A FLIP: the delta (old place less the new one, points, in the superview).
    let flip: (x: Double, y: Double)?
    /// The animation keys on the layer.
    var keys: [String] = []

    init(node: Node, layer: CALayer, spec: AnimSpec, side: Side, begin: Double, block: UInt64, flip: (x: Double, y: Double)?) {
        self.node = node
        self.layer = layer
        self.spec = spec
        self.side = side
        self.begin = begin
        self.block = block
        self.flip = flip
    }

    /// The player time the play ends at.
    var end: Double { begin + spec.delay + spec.duration }
}

/// The `play:` of a node (K5): its spec, and the keys of its animations while it runs.
final class AnimLoop {
    let node: Node
    let spec: AnimSpec
    var layer: CALayer?
    var keys: [String] = []
    /// The player time of its start, before the delay.
    var begin = 0.0

    init(node: Node, spec: AnimSpec) {
        self.node = node
        self.spec = spec
    }

    var running: Bool { !keys.isEmpty }
}

/// The completion of a play's first animation (not in the spec mode, whose fake clock ends
/// the plays): the play ends, and an outro's block may be given back.
final class AnimEnd: NSObject, CAAnimationDelegate {
    weak var player: AnimPlayer?
    let play: AnimPlay

    init(_ player: AnimPlayer, _ play: AnimPlay) {
        self.player = player
        self.play = play
    }

    func animationDidStop(_ anim: CAAnimation, finished: Bool) {
        if finished { player?.ended(play) }
    }
}

final class AnimPlayer {
    unowned let host: Host
    /// Spec text to its spec, or nil when it does not play.
    private var specs: [String: AnimSpec?] = [:]
    /// The play of each animated node.
    private(set) var plays: [ObjectIdentifier: AnimPlay] = [:]
    /// The blocks of LEAVE records that wait for `boink_engine_left`, in order.
    private(set) var leaving: [UInt64] = []
    /// The records of the batch, played at its end.
    private enum Pending {
        case intro([Node], UInt64)
        case leave([Node], UInt64)
        case revive([Node], UInt64)
    }
    private var pending: [Pending] = []
    /// FLIP: the marked items' places before the batch.
    private var firsts: [(node: Node, x: Double, y: Double)] = []
    /// Leaving blocks to give back after the batch.
    private var due: [UInt64] = []
    /// The containers with a `data-boink-t` whose children the batch changed (MAA3): those with a
    /// removal and an insertion play their swap at the batch's end.
    private var swapping: [ObjectIdentifier: (node: Node, removed: Bool, inserted: Bool)] = [:]

    /// The `play:` of each node that has one, and the nodes with one that the batch made (K5).
    private var loops: [ObjectIdentifier: AnimLoop] = [:]
    private var madeLoops: [Node] = []
    /// The `play:` texts that do not play, each logged once.
    private var loopLogged: Set<String> = []
    private var reduceObserver: NSObjectProtocol?

    #if BOINK_TEST
    /// The spec mode's fake time (seconds) and its reduced-motion switch (`motion`).
    var fakeTime: Double?
    var reduceOverride: Bool?
    /// The blocks revived since the last `left late` (Steps.swift).
    var revived: [UInt64] = []
    #endif

    init(_ host: Host) {
        self.host = host
        reduceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reduceChanged()
        }
    }

    var reduced: Bool {
        #if BOINK_TEST
        if let r = reduceOverride { return r }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// The player's clock, seconds.
    func now() -> Double {
        #if BOINK_TEST
        if let t = fakeTime { return t }
        #endif
        return CACurrentMediaTime()
    }

    var fake: Bool {
        #if BOINK_TEST
        return fakeTime != nil
        #else
        return false
        #endif
    }

    // MARK: Specs

    /// The spec of `text` (attribute `name` of a `<tag>`), parsed once per distinct text.
    func spec(_ text: String, _ tag: String, _ name: String) -> AnimSpec? {
        if let known = specs[text] { return known }
        switch AnimSpec.parse(text) {
        case .success(let s):
            specs[text] = s
            return s
        case .failure(.why(let why)):
            specs[text] = .some(nil)
            logLine("check: <\(tag)> \(name): \(why), it does not play (\"\(text)\")")
            return nil
        }
    }

    static func isSpec(_ name: String) -> Bool { name.hasPrefix("data-boink-") }

    /// A TEMPLATE's static specs, parsed with it.
    func parseStatics(_ protos: [Proto]) {
        for p in protos {
            for d in p.defs where d.code == UInt32(BOINK_ATTR_STATIC) && AnimPlayer.isSpec(d.name) {
                _ = spec(d.value, p.name, d.name)
            }
        }
    }

    private func specFor(_ n: Node, _ side: AnimPlay.Side) -> AnimSpec? {
        let tag = n.name ?? ""
        let name = side == .intro ? "data-boink-in" : "data-boink-out"
        if let v = n.attrs[name] { return spec(v, tag, name) }
        if let v = n.attrs["data-boink-t"] { return spec(v, tag, "data-boink-t") }
        return nil
    }

    private func playsNow(_ s: AnimSpec) -> Bool { !reduced || s.always }

    /// The table's animation of a row with spec `s` that comes (`insert`) or goes (MAA2): a row
    /// kind's effect, where Reduce Motion makes a slide or a gap a fade unless `always`; a layer
    /// spec (MA1) a fade when it plays. nil: the table inserts or removes the row with no animation.
    private func rowEffect(_ s: AnimSpec, insert: Bool) -> RowEffect? {
        if let e = s.rowEffect(insert: insert) {
            if e != .fade, reduced, !s.always { return .fade }  // (reduce-motion-mutant)
            return e
        }
        return playsNow(s) ? .fade : nil
    }

    /// The `CATransition` type a swap spec plays now: under Reduce Motion a push, a move-in or
    /// a reveal is a fade, unless `always`.
    private func swapKind(_ s: AnimSpec) -> SwapKind? {
        guard let w = s.swap else { return nil }
        if w.kind != .fade, reduced, !s.always { return .fade }  // (swap-reduce-mutant)
        return w.kind
    }

    // MARK: Records

    /// A child of `container` came (`insert`, a CLONE's top node) or went (REMOVE): kept when the
    /// container has a view and a `data-boink-t` (Applier.swift).
    func swapped(_ container: Node, insert: Bool) {
        guard container.view != nil, container.attrs["data-boink-t"] != nil else { return }
        let k = ObjectIdentifier(container)
        var e = swapping[k] ?? (node: container, removed: false, inserted: false)
        if insert { e.inserted = true } else { e.removed = true }
        swapping[k] = e
    }

    /// The batch's swaps (MAA3): a container with a swap spec whose children the batch removed
    /// and inserted plays one `CATransition` on its layer. The batch changed its subviews in this
    /// Core Animation transaction, so the transition goes from what was drawn to the new children.
    private func playSwaps() {
        let todo = swapping
        swapping = [:]
        for (_, e) in todo where e.removed && e.inserted && alive(e.node) {
            guard let view = e.node.view, let text = e.node.attrs["data-boink-t"],
                  let s = spec(text, e.node.name ?? "", "data-boink-t"), let kind = swapKind(s), let edge = s.swap?.edge else { continue }
            view.wantsLayer = true
            guard let layer = view.layer else { continue }
            let t = CATransition()
            t.type = kind.type
            if kind != .fade {
                let sub = edge.subtype(flipped: layer.isGeometryFlipped)
                t.subtype = sub
                appkitCount("transition" + SwapEdge.counter(sub))
            }
            // Which space the subtype was mapped in (a step-readable fact, MAA3): the layer's
            // `isGeometryFlipped`, the one the mapping reads, and the view's `isFlipped`.
            if layer.isGeometryFlipped { appkitCount("swapLayerFlipped") }
            if view.isFlipped { appkitCount("swapViewFlipped") }
            t.duration = s.duration
            t.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(t, forKey: "boink.swap")
            appkitCount("transition" + kind.counter)
        }
    }

    /// INTRO: the range's top nodes (`siblings`), `base` the block's first node.
    func intro(_ tops: [Node], base: UInt32) {
        let block = host.nodes[base]?.block ?? noBlock
        for n in tops {
            // A table row: the table fades it in as it inserts it (MA1), as it fades a leaving
            // row out. A window move has no INTRO record, so a scrolled-in row is not here.
            guard let box = n.parent?.view as? ListBox, let s = specFor(n, .intro), n.block == block || s.global, let e = rowEffect(s, insert: true) else { continue }
            box.fadeIn(n, e)
        }
        pending.append(.intro(tops, block))
    }

    /// LEAVE of block `block`: its nodes stay until it is given back.
    func leave(_ tops: [Node], block: UInt64) {
        leaving.append(block)
        pending.append(.leave(tops, block))
    }

    /// REVIVE of leaving block `block`.
    func revive(_ tops: [Node], block: UInt64) {
        leaving.removeAll { $0 == block }
        due.removeAll { $0 == block }
        #if BOINK_TEST
        revived.append(block)
        #endif
        pending.append(.revive(tops, block))
    }

    /// FLIP before `anchor`: keep the places of the marked items now, before the batch.
    func flip(before anchor: Node) {
        guard let parent = anchor.parent else { return }
        for n in parent.children {
            if n === anchor { break }
            guard n.attrs["data-boink-animate"] != nil, let view = n.view else { continue }
            if firsts.contains(where: { $0.node === n }) { continue }
            var x = Double(view.frame.origin.x), y = Double(view.frame.origin.y)
            // Where it is drawn: with the offset of a running FLIP.
            if let p = plays[ObjectIdentifier(n)], p.flip != nil {
                let t = (p.layer.presentation() ?? p.layer).transform
                x += Double(t.m41)
                y += Double(t.m42)
            }
            firsts.append((n, x, y))
        }
    }

    /// The batch's end, after its layout: the records' plays start, the moves play, and the
    /// blocks with nothing to play are returned (the caller gives them back).
    func finish() -> [UInt64] {
        playSwaps()
        let todo = pending
        pending = []
        for p in todo {
            switch p {
            case let .intro(tops, block):
                for n in tops where alive(n) {
                    // A table row fades in by the table (`intro`); an outline row and a tile have no intro.
                    if n.parent?.view is ListBox || n.parent?.view is OutlineBox || n.parent?.view is TilesBox { continue }
                    walk(n) { self.introNode($0, own: $0.block == block) }
                }
            case let .leave(tops, block):
                var started = false
                for n in tops where alive(n) {
                    if let box = n.parent?.view as? ListBox {
                        // A table row: the table fades it out as it removes it; under Reduce Motion
                        // only with `always`, as a layer play (the Linux host's `tableRow`).
                        if let s = specFor(n, .outro), n.block == block || s.global, let e = rowEffect(s, insert: false) { box.fadeOut(n, e) }
                        continue
                    }
                    // An outline row has no outro: the outline loads its rows again (MC-S21), and so
                    // do tiles (MC-S22).
                    if n.parent?.view is OutlineBox || n.parent?.view is TilesBox { continue }
                    walk(n) { if self.leaveNode($0, block, own: $0.block == block) { started = true } }
                }
                if !started { due.append(block) }
            case let .revive(tops, block):
                for n in tops where alive(n) { walk(n) { self.reviveNode($0, block, own: $0.block == block) } }
            }
        }
        let kept = firsts
        firsts = []
        for f in kept where alive(f.node) {
            guard let view = f.node.view, let text = f.node.attrs["data-boink-animate"], let s = spec(text, f.node.name ?? "", "data-boink-animate") else { continue }
            let dx = f.x - Double(view.frame.origin.x), dy = f.y - Double(view.frame.origin.y)
            if abs(dx) < 0.5 && abs(dy) < 0.5 { continue }
            if let p = plays[ObjectIdentifier(f.node)], p.flip == nil { continue }
            if !playsNow(s) { stop(f.node); continue }
            start(f.node, s, .intro, p0: 0, block: noBlock, flip: (dx, dy))
        }
        startLoops()
        let out = due
        due = []
        return out
    }

    /// Block `block` was given back (its REMOVE came) or freed.
    func gone(_ block: UInt64) { leaving.removeAll { $0 == block } }

    private func alive(_ n: Node) -> Bool { n.id.map { host.nodes[$0] === n } ?? false }

    /// `visit` on `n` and the nodes under it; a leaving block inside a revived one stays
    /// leaving (the caller's `own` and the play's block decide).
    private func walk(_ n: Node, _ visit: (Node) -> Void) {
        visit(n)
        for c in n.children { walk(c, visit) }
    }

    private func introNode(_ n: Node, own: Bool) {
        guard n.name != nil, let s = specFor(n, .intro), s.row == nil, s.swap == nil, own || s.global else { return }
        if !playsNow(s) { stop(n); return }
        start(n, s, .intro, p0: 0, block: noBlock, flip: nil)
    }

    private func leaveNode(_ n: Node, _ block: UInt64, own: Bool) -> Bool {
        guard n.name != nil, let s = specFor(n, .outro), s.row == nil, s.swap == nil, own || s.global else { return false }
        if !playsNow(s) { stop(n); return false }
        var p0 = 0.0
        if let p = plays[ObjectIdentifier(n)], p.side == .intro, p.flip == nil { p0 = AnimTurn.turn(p.spec.curve, progress(p), s.curve) }
        return start(n, s, .outro, p0: p0, block: block, flip: nil)
    }

    private func reviveNode(_ n: Node, _ block: UInt64, own: Bool) {
        guard let p = plays[ObjectIdentifier(n)], p.side == .outro, p.block == block else { return }
        guard let s = specFor(n, .intro), own || s.global, playsNow(s) else { stop(n); return }
        start(n, s, .intro, p0: AnimTurn.turn(p.spec.curve, progress(p), s.curve), block: noBlock, flip: nil)
    }

    // MARK: Plays

    /// Linear progress 0 to 1 of `p` now.
    func progress(_ p: AnimPlay) -> Double {
        if p.spec.duration <= 0 { return 1 }
        return min(max((now() - p.begin - p.spec.delay) / p.spec.duration, 0), 1)
    }

    func play(of n: Node) -> AnimPlay? { plays[ObjectIdentifier(n)] }

    /// End `n`'s play with no end (replaced, reduced motion).
    private func stop(_ n: Node) {
        guard let p = plays.removeValue(forKey: ObjectIdentifier(n)) else { return }
        for k in p.keys { p.layer.removeAnimation(forKey: k) }
        // A disclosure that stops ends shown (a hide that a revive under Reduce Motion stops).
        if p.spec.disclose { n.view?.isHidden = false }
    }

    /// +1 when the layer's space (its superlayer's) has y down on screen, -1 when y is up (a
    /// superview that is not flipped: a layer-backed NSView's layer is y up). The wire is the
    /// web's (CSS): `translate(x,y)` with y down and `rotate(a)` clockwise. A layer in a y-up
    /// space takes `dy` and the angle negated. A FLIP's delta and `shift` are in the layer's own
    /// space (old frame less new, both in the superview's coordinates), so they need no sign.
    func screenDown(_ layer: CALayer) -> Double { layer.superlayer?.isGeometryFlipped == true ? 1 : -1 }

    /// The transform of a frame: scale and rotation about the layer's middle, then the
    /// translation (`dx + mx * fx`, `dy + my * fy`). `rotate(+a)` turns clockwise on screen and
    /// `dy` moves down, as on the web, in either orientation (`screenDown`).
    /// The test build reads the signs (`m12`, `m21`, `fx`, `fy` of `expect-anim`, Spec.swift).
    private func transform(_ v: [Double], _ flip: (x: Double, y: Double)?, _ layer: CALayer) -> CATransform3D {
        let w = Double(layer.bounds.size.width), h = Double(layer.bounds.size.height)
        let ax = (0.5 - Double(layer.anchorPoint.x)) * w, ay = (0.5 - Double(layer.anchorPoint.y)) * h
        let down = screenDown(layer)
        let tx = v[1] + v[3] * (flip?.x ?? 0), ty = down * v[2] + v[4] * (flip?.y ?? 0)
        var m = CATransform3DMakeTranslation(CGFloat(-ax), CGFloat(-ay), 0)
        m = CATransform3DConcat(m, CATransform3DMakeScale(CGFloat(v[5]), CGFloat(v[6]), 1))
        m = CATransform3DConcat(m, CATransform3DMakeRotation(CGFloat(down * v[7] * Double.pi / 180), 0, 0, 1))
        m = CATransform3DConcat(m, CATransform3DMakeTranslation(CGFloat(ax + tx), CGFloat(ay + ty), 0))
        return m
    }

    /// Start a play of `n` from progress `p0` (0: a fresh play, which waits its delay; more:
    /// it goes on at once from there). True when it plays.
    @discardableResult
    private func start(_ n: Node, _ s: AnimSpec, _ side: AnimPlay.Side, p0: Double, block: UInt64, flip: (x: Double, y: Double)?) -> Bool {
        guard let view = n.view else { return false }
        if s.disclose { return disclose(n, view, s, side, p0: p0, block: block) }
        // A spring is not a FLIP timing.
        if s.spring != nil, flip != nil { return false }
        stop(n)
        view.wantsLayer = true
        guard let layer = view.layer else { return false }
        let t = now()
        let begin = p0 > 0 ? t - s.delay - p0 * s.duration : t
        let p = AnimPlay(node: n, layer: layer, spec: s, side: side, begin: begin, block: block, flip: flip)
        plays[ObjectIdentifier(n)] = p
        if s.duration <= 0 {
            // Nothing to draw: it ends at the next tick (or after this batch, for an outro).
            if side == .outro { DispatchQueue.main.async { [weak self] in self?.tickReal() } }
            return true
        }
        // The animations' begin in the layer's own time.
        let local: Double
        #if BOINK_TEST
        if fake {
            layer.speed = 0
            layer.timeOffset = t
            local = p.begin + s.delay
        } else {
            local = layer.convertTime(CACurrentMediaTime(), from: nil) - t + p.begin + s.delay
        }
        #else
        local = layer.convertTime(CACurrentMediaTime(), from: nil) - t + p.begin + s.delay
        #endif
        var frames = s.full()
        if side == .outro { frames = frames.reversed().map { (t: 1 - $0.t, v: $0.v) } }
        let keyTimes = frames.map { NSNumber(value: $0.t) }
        let timing = s.bezier.map { CAMediaTimingFunction(controlPoints: $0[0], $0[1], $0[2], $0[3]) } ?? CAMediaTimingFunction(name: .linear)
        var made: [CAPropertyAnimation] = []
        // One animation of `keyPath` through `values` (the frames'): keyframes along the curve,
        // or a spring from the first value to the last.
        func animation(_ keyPath: String, _ values: [Any]) -> CAPropertyAnimation {
            guard let sp = s.spring else {
                let a = CAKeyframeAnimation(keyPath: keyPath)
                a.values = values
                a.keyTimes = keyTimes
                a.timingFunction = timing
                a.calculationMode = .linear
                return a
            }
            let a = CASpringAnimation(keyPath: keyPath)
            a.fromValue = values.first
            a.toValue = values.last
            a.mass = CGFloat(sp[0])
            a.stiffness = CGFloat(sp[1])
            a.damping = CGFloat(sp[2])  // (spring-mutant)
            a.initialVelocity = 0
            return a
        }
        if s.spring != nil { appkitCount("springPlay") }
        if s.sets(0) {
            let base = Double(layer.opacity)
            made.append(animation("opacity", frames.map { NSNumber(value: Float($0.v[0] * base)) }))
        }
        if (1..<AnimSpec.fields.count).contains(where: { s.sets($0) }) {
            let a = animation("transform", frames.map { NSValue(caTransform3D: transform($0.v, flip, layer)) })
            // A FLIP adds to the layer's place; an intro or outro is the transform itself.
            a.isAdditive = flip != nil
            made.append(a)
        }
        for (i, a) in made.enumerated() {
            a.duration = s.duration
            a.beginTime = local
            a.fillMode = .both
            a.isRemovedOnCompletion = false
            if i == 0, !fake { a.delegate = AnimEnd(self, p) }
            let key = "boink.\(a.keyPath ?? "")"
            layer.add(a, forKey: key)
            p.keys.append(key)
        }
        if made.isEmpty, !fake {
            DispatchQueue.main.asyncAfter(deadline: .now() + (p.end - t)) { [weak self] in self?.tickReal() }
        }
        raiseLoop(n)
        return true
    }

    // MARK: Loops (K5)

    /// A CLONE made node `n` with a `data-boink-play` (Applier.swift `clone`): it starts at the
    /// batch's end.
    func made(_ n: Node) { madeLoops.append(n) }

    /// Why a loop of `s` does not play, or nil.
    private static func loopRefusal(_ s: AnimSpec) -> String? {
        if s.row != nil || s.swap != nil || s.disclose { return "only keyframes play in play:" }
        if s.spring != nil, s.passes != 1 || s.alternate { return "a spring with repeat or alternate is not played" }
        if s.duration <= 0 { return "a play of 0 ms is not played" }
        return nil
    }

    /// The batch's new loops start, after its intros (a loop's animations are on top); the loops of
    /// the nodes that went are dropped.
    private func startLoops() {
        loops = loops.filter { alive($0.value.node) }
        let todo = madeLoops
        madeLoops = []
        for n in todo where alive(n) {
            guard let text = n.attrs["data-boink-play"], let s = spec(text, n.name ?? "", "data-boink-play") else { continue }
            if let why = AnimPlayer.loopRefusal(s) {
                if loopLogged.insert(text).inserted { logLine("anim: <\(n.name ?? "")> data-boink-play: \(why), it does not play (\"\(text)\")") }
                continue
            }
            let l = AnimLoop(node: n, spec: s)
            var on = true
            on = playsNow(s)  // (play-reduce-mutant)
            if on { startLoop(l) } else if s.passes != 0 { continue }
            loops[ObjectIdentifier(n)] = l
        }
    }

    /// Reduce Motion changed: on, the loops without `always` stop, and one with an end is gone; off,
    /// an endless loop starts again at its first pass.
    func reduceChanged() {
        for (k, l) in loops {
            guard alive(l.node) else { loops.removeValue(forKey: k); continue }
            if !playsNow(l.spec) {
                stopLoop(l)
                if l.spec.passes != 0 { loops.removeValue(forKey: k) }
            } else if !l.running, l.spec.passes == 0 {
                startLoop(l)
            }
        }
    }

    /// Start loop `l` at its first pass: an additive animation for each key path its frames set.
    private func startLoop(_ l: AnimLoop) {
        stopLoop(l)
        guard let view = l.node.view else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let s = l.spec
        let t = now()
        l.layer = layer
        l.begin = t
        let local: Double
        #if BOINK_TEST
        if fake {
            layer.speed = 0
            layer.timeOffset = t
            local = t + s.delay
        } else {
            local = layer.convertTime(CACurrentMediaTime(), from: nil) + s.delay
        }
        #else
        local = layer.convertTime(CACurrentMediaTime(), from: nil) + s.delay
        #endif
        let frames = s.full()
        let base = Double(layer.opacity)
        var made: [(String, [Any])] = []
        // Additive: the opacity's change from 1 adds to the layer's, the transform is concatenated.
        if s.sets(0) { made.append(("opacity", frames.map { NSNumber(value: Float(($0.v[0] - 1) * base)) })) }
        if (1..<AnimSpec.fields.count).contains(where: { s.sets($0) }) {
            made.append(("transform", frames.map { NSValue(caTransform3D: transform($0.v, nil, layer)) }))
        }
        for (keyPath, values) in made {
            let a: CAPropertyAnimation
            if let sp = s.spring {
                let b = CASpringAnimation(keyPath: keyPath)
                b.fromValue = values.first
                b.toValue = values.last
                b.mass = CGFloat(sp[0])
                b.stiffness = CGFloat(sp[1])
                b.damping = CGFloat(sp[2])
                b.initialVelocity = 0
                a = b
            } else {
                let k = CAKeyframeAnimation(keyPath: keyPath)
                k.values = values
                k.keyTimes = frames.map { NSNumber(value: $0.t) }
                k.timingFunction = s.bezier.map { CAMediaTimingFunction(controlPoints: $0[0], $0[1], $0[2], $0[3]) } ?? CAMediaTimingFunction(name: .linear)
                k.calculationMode = .linear
                a = k
            }
            a.isAdditive = true
            a.duration = s.duration
            a.beginTime = local
            a.repeatCount = AnimTurn.repeatCount(passes: s.passes, alternate: s.alternate)
            a.autoreverses = s.alternate
            // No fill: the own state in the delay and after the last pass.
            a.fillMode = .removed
            a.isRemovedOnCompletion = true
            let key = "boink.play.\(keyPath)"
            layer.add(a, forKey: key)
            l.keys.append(key)
        }
        if !l.keys.isEmpty { appkitCount("playStart") }
    }

    private func stopLoop(_ l: AnimLoop) {
        for k in l.keys { l.layer?.removeAnimation(forKey: k) }
        l.keys = []
    }

    /// The loop of `n` goes back on top of the animations that a play added after it: a play that
    /// is not additive hides what is under it.
    private func raiseLoop(_ n: Node) {
        guard let l = loops[ObjectIdentifier(n)], let layer = l.layer else { return }
        for k in l.keys {
            guard let a = layer.animation(forKey: k) else { continue }
            layer.removeAnimation(forKey: k)
            layer.add(a, forKey: k)
        }
    }

    /// A disclosure (MAA4a) of `view`, an arranged child of a stack: it shows (`intro`) or hides
    /// in an `NSAnimationContext` group in which the stack lays out, so the neighbours move. From
    /// progress `p0` (a revive) the group takes the rest of the duration. The play ends when the
    /// group's completion runs (or on the fake clock), so an outro keeps the node until then.
    /// False when the view is not a stack's arranged child (it plays nothing).
    /// The frame of `v` as 4 Doubles (x, y, width, height), each CGFloat converted at once.
    static func frameWords(_ v: NSView) -> [Double] {
        let f = v.frame
        return [Double(f.origin.x), Double(f.origin.y), Double(f.size.width), Double(f.size.height)]
    }

    private func disclose(_ n: Node, _ view: NSView, _ s: AnimSpec, _ side: AnimPlay.Side, p0: Double, block: UInt64) -> Bool {
        guard let stack = view.superview as? NSStackView, stack.arrangedSubviews.contains(where: { $0 === view }) else { return false }
        stop(n)
        view.wantsLayer = true
        guard let layer = view.layer else { return false }
        let t = now()
        let begin = p0 > 0 ? t - s.delay - p0 * s.duration : t
        let p = AnimPlay(node: n, layer: layer, spec: s, side: side, begin: begin, block: block, flip: nil)
        plays[ObjectIdentifier(n)] = p
        let show = side == .intro
        if show, p0 == 0 {
            // The batch laid the child out shown: hidden at once, so the group opens its place.
            view.isHidden = true
            stack.layoutSubtreeIfNeeded()
        }
        appkitCount(show ? "discloseShow" : "discloseHide")
        let others = stack.arrangedSubviews.filter { $0 !== view }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = s.duration * (1 - p0)
            ctx.allowsImplicitAnimation = true
            view.isHidden = !show
            // The neighbours' frames as Doubles: an `[NSRect]` (or a CGFloat in any generic or
            // existential) needs the metadata of CoreGraphics' CGFloat, which the host does not link.
            var before: [Double] = []
            for o in others { before += AnimPlayer.frameWords(o) }
            stack.layoutSubtreeIfNeeded()  // (disclose-layout-mutant)
            // The layout in the group moved a neighbour: the stack's change animates.
            var after: [Double] = []
            for o in others { after += AnimPlayer.frameWords(o) }
            if before != after { appkitCount("discloseNeighbours") }
        }, completionHandler: fake ? nil : { [weak self] in self?.ended(p) })
        return true
    }

    /// Play `p` ended (its completion, or the fake clock).
    func ended(_ p: AnimPlay) {
        guard plays[ObjectIdentifier(p.node)] === p else { return }
        plays.removeValue(forKey: ObjectIdentifier(p.node))
        if p.side == .intro {
            for k in p.keys { p.layer.removeAnimation(forKey: k) }
            return
        }
        // The outro holds its end until the nodes go; the last one of its block gives it back.
        let waits = plays.values.contains { $0.side == .outro && $0.block == p.block }
        if !waits, leaving.contains(p.block) { host.giveBack(p.block) }
    }

    /// Real time: the plays of duration 0 (or with no animation) that are due end.
    private func tickReal() {
        let t = now()
        for p in plays.values.sorted(by: { $0.end < $1.end }) where p.end <= t { ended(p) }
    }

    #if BOINK_TEST
    /// The spec mode's clock moves to `t`: every animated layer shows time `t`, and the plays
    /// that are due end in the order of their ends.
    func advance(to t: Double) {
        fakeTime = t
        for p in plays.values { p.layer.timeOffset = t }
        for l in loops.values { l.layer?.timeOffset = t }
        CATransaction.flush()
        for p in plays.values.sorted(by: { $0.end < $1.end }) where p.end <= t + 1e-9 { ended(p) }
    }
    #endif
}

/// The `CATransition` types of a swap (MAA3), and their names in the counters `transition<Name>`.
enum SwapKind {
    case fade, push, moveIn, reveal

    var type: CATransitionType {
        switch self {
        case .fade: return .fade
        case .push: return .push
        case .moveIn: return .moveIn
        case .reveal: return .reveal
        }
    }

    var counter: String {
        switch self {
        case .fade: return "Fade"
        case .push: return "Push"
        case .moveIn: return "MoveIn"
        case .reveal: return "Reveal"
        }
    }
}

/// The edge of the container that a swap's new content comes in from.
enum SwapEdge {
    case left, right, top, bottom

    /// The same edge with top and bottom swapped.
    var yUp: SwapEdge {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        default: return self
        }
    }

    /// The `CATransition.subtype`. Its top and bottom are in the layer's space: in a layer that
    /// is not geometry-flipped (y up) the screen's top is the space's bottom.
    func subtype(flipped: Bool) -> CATransitionSubtype {
        var e = self
        if !flipped { e = e.yUp }  // (swap-edge-mutant)
        switch e {
        case .left: return .fromLeft
        case .right: return .fromRight
        case .top: return .fromTop
        case .bottom: return .fromBottom
        }
    }

    /// The name in the counters `transition<Name>` of a subtype played.
    static func counter(_ s: CATransitionSubtype) -> String {
        switch s {
        case .fromLeft: return "FromLeft"
        case .fromRight: return "FromRight"
        case .fromTop: return "FromTop"
        default: return "FromBottom"
        }
    }
}

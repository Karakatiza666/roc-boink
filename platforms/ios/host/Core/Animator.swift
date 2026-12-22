// The Core of the animation engine: the plan, the registry and the log, on a player that the host gives (docs/MOBILE_ANIMATION_DESIGN.md 3.2, 3.3, 8).
// No SwiftUI here. The player of row AN10 implements `PlayRunner` with `withAnimation`; the tests implement it with a fake clock.

/// The player. It plays the plays of the plan with the animation API of the OS and says when each one ended.
public protocol PlayRunner: AnyObject {
    /// Start `play` (design 3.2). A `play:` (layer `play`, an id below 0) runs its passes on the player's own clock and has no guard
    /// timer: the player calls `Animator.ended(id)` after its last pass, and a forever one ends only by `stop`. Other plays: set the flag of its layer in a transaction with its timing and a completion. The completion calls
    /// `Animator.ended(id)` once; a completion of a play that was stopped does nothing. The player also sets the guard timer of
    /// the play (design 3.3): `Animator.ended(id, byGuard: true)` at `endsAfterMs` plus 1 s, at most 10 s after the start.
    /// A play with `jump` set goes to its end state with no animation, and its end is not reported (the registry never waits for it).
    func start(_ play: Play)
    /// The play goes to its end now (its node went, the exit was cut, or the app is in the background). No `ended` follows.
    func stop(_ id: Int)
    /// Queue a turn on the main thread: the player calls `Animator.runTurn` for it.
    func queue(_ turn: LeftTurn)
    /// A timer in real time, after the system's duration scale (the 10 s cut of an exit).
    func after(_ ms: Double, _ fire: @escaping () -> Void)
    /// The marked items before the anchor of a FLIP (design 3.3, "Move"): the player starts the move of each one whose place changed,
    /// and calls `Plan.claimMove` first for each. Moves are not in the play log.
    func flip(_ items: [Play])
}

/// One line of the play log (docs: the plays.jsonl of tests/mobile/anim/registry.cases).
public enum LogEntry: Equatable {
    case play(Play)
    /// A play that does not animate: the end state at once.
    case snap(Play)
    /// An exit waits for an item that is not a play: the container ends it.
    case wait(Play)
    /// The exit of a block was cut.
    case cut(block: UInt64, turn: Int)
    /// The registry calls `left` for a block.
    case left(block: UInt64, turn: Int)
}

public final class Animator: RegistryHost {
    /// The exit is cut this long after its LEAVE, in real time (design 6.1).
    public static let cutMs = 10_000.0
    /// The guard timer fires this long after the expected end of a play, at most `guardMaxMs` after its start (design 3.3).
    public static let guardMs = 1_000.0
    public static let guardMaxMs = 10_000.0

    public let mirror: Mirror
    public let cache: SpecCache
    public let plan: Plan
    public let registry = Registry()
    public private(set) var entries: [LogEntry] = [] {
        didSet { if !keepsLog { entries = [] } }
    }
    /// The play log is kept (tests, the replay app). The live app keeps none: it would grow for the life of the process.
    public var keepsLog = true
    /// One line for each play that its guard timer ended (the simulator test needs 0 of them).
    public private(set) var guardLines: [String] = []
    /// The host's call of the engine: `left` of the block. It applies the batch that follows.
    public var onLeft: (UInt64) -> Void = { _ in }
    /// The number of the next batch.
    public private(set) var turn = 0
    private weak var runner: PlayRunner?
    /// A navigation container takes the end of `screen` items (NV1): `ended(id)` for each. With none, such an exit ends at once.
    public var hasContainer: Bool {
        get { plan.container }
        set { plan.container = newValue }
    }

    /// The `screen` items that wait for the container: their ids and nodes.
    private var outside: [Int: NodeKey] = [:]
    /// The longest transition of the container; a screen whose end it does not report `reserveMs` after that is ended. Nil: only the cut ends it.
    private var transitionMs: Double?

    /// A screen with no reported end is ended this long after the transition of the container (docs/MOBILE_NAVIGATION_DESIGN.md 6.4).
    public static let reserveMs = 1_000.0
    /// The transition of UIKit's navigation controller.
    public static let transitionDefaultMs = 350.0

    /// A container shows the screens: from now an exit `screen` waits for `screenEnded` (O6). Exits that wait for a former container end now.
    public func attach(transitionMs: Double = Animator.transitionDefaultMs) {
        endScreens()
        self.transitionMs = transitionMs
        hasContainer = true
    }

    /// The container goes: each screen that waits for it gets its `left` now.
    public func detach() {
        hasContainer = false
        transitionMs = nil
        endScreens()
    }

    /// O6: the container says that the transition of the leaving screen `node` ended. Again, or for another node, it does nothing.
    public func screenEnded(_ node: NodeKey) {
        for id in outside.filter({ $0.value == node }).keys.sorted() { ended(id) }
    }

    private func endScreens() {
        for id in outside.keys.sorted() { ended(id) }
    }

    public init(mirror: Mirror, runner: PlayRunner, cache: SpecCache = SpecCache()) {
        self.mirror = mirror
        self.runner = runner
        self.cache = cache
        plan = Plan(cache: cache)
        registry.host = self
    }

    /// Reduced motion. On: each `play:` without `always` stops. Off: each forever `play:` starts at its first pass.
    public var reducedMotion: Bool {
        get { plan.reducedMotion }
        set {
            if plan.reducedMotion == newValue { return }
            plan.reducedMotion = newValue
            if newValue { registry.stopPlays() } else { again(turn: turn) }
        }
    }

    // ---------------------------------------------------------------- play: (docs/KEYFRAMES_DESIGN.md 2)

    /// A `play:` of a node: `id` is its last start, 0 before the first one.
    final class Loop {
        let node: NodeKey
        let text: String
        let spec: AnimSpec
        let delayMs: Double
        var id = 0

        init(node: NodeKey, text: String, spec: AnimSpec, delayMs: Double) {
            self.node = node
            self.text = text
            self.spec = spec
            self.delayMs = delayMs
        }
    }

    /// Each forever `play:` whose node is there, running or not, in the order of their first start.
    private var loops: [Loop] = []
    private var loopIDs = 0

    private func still(_ spec: AnimSpec) -> Bool { plan.background || (plan.reducedMotion && !spec.always) }

    /// A CLONE made `made`: each `play:` starts, also at the first mount of the app. The stagger counts in one CLONE.
    /// A play over the limit of the batch does not play, also not later.
    private func plays(_ made: [PlayMark], turn t: Int) {
        var steps: [[UInt8]: Int] = [:]
        for m in made {
            let key = m.node, text = m.text
            guard let spec = cache.play(text) else { continue }
            let k = Array(text.utf8)
            let step = steps[k] ?? 0
            steps[k] = step + 1
            guard plan.claim() else { continue }
            let l = Loop(node: key, text: text, spec: spec, delayMs: spec.delayMs + Double(min(step, Plan.staggerSteps)) * spec.staggerMs)
            if spec.repeatCount == 0 { loops.append(l) }
            if !still(spec) { loop(l, turn: t) }
        }
    }

    private func loop(_ l: Loop, turn t: Int) {
        // Own ids: the ids of the other plays are the same with and without a `play:`.
        loopIDs -= 1
        l.id = loopIDs
        let p = Play(id: l.id, turn: t, node: l.node, layer: .play, dir: .up, text: l.text, spec: l.spec, delayMs: l.delayMs, jump: false, mask: 0, pose: [], external: false)
        entries.append(.play(p))
        registry.begin(p)
        runner?.start(p)
    }

    /// The app is in front again, or reduced motion is off: each forever `play:` that does not run starts at its first pass.
    /// One with an end does not come back. Outside a batch the turn is the number of the next batch.
    private func again(turn t: Int) {
        for l in loops where !registry.isRunning(l.id) && !still(l.spec) { loop(l, turn: t) }
    }

    // ---------------------------------------------------------------- RegistryHost

    public func queue(_ t: LeftTurn) { runner?.queue(t) }
    public func stop(_ id: Int) { runner?.stop(id) }

    // ---------------------------------------------------------------- batches

    /// A batch was applied to the mirror: plan and start the plays of its records in order, then queue the turns of exits that wait for nothing.
    public func applied(_ events: [Event], turn t: Int) {
        plan.begin()
        registry.begin()
        for e in events {
            switch e {
            case .removed(let key):
                plan.forget(key)
                loops.removeAll { $0.node == key }
                outside = outside.filter { $0.value != key }
                registry.removed(key)
            case .made(let keys):
                plays(keys, turn: t)
            case .leave(let block, let range):
                // A LEAVE of a block that is leaving is ignored: no new plays, the same token.
                if registry.isLeaving(block) { continue }
                let plays = start(plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving))
                var under = Set<NodeKey>()
                for k in range { if let top = mirror.live(k) { for n in mirror.subtree(top) { under.insert(n.key) } } }
                registry.leave(block, plays: plays, subtree: under)
                if let tok = registry.token(block), !registry.waiting(block).isEmpty {
                    runner?.after(Animator.cutMs) { [weak self] in self?.cut(LeftTurn(block: block, token: tok)) }
                }
            case .revive(let block, _):
                // The plan reads the plays of the block's LEAVE before the registry drops them.
                let plays = plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving)
                // The screens of the block are not waited for now.
                for p in registry.leaveStarted(block) where p.external { ended(p.id) }
                registry.revive(block)
                _ = start(plays)
            case .flip(let anchor):
                runner?.flip(plan.moves(anchor, mirror, turn: t))
            default:
                _ = start(plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving))
            }
        }
        turn = t + 1
        registry.flush()
    }

    @discardableResult
    private func start(_ plays: [Play]) -> [Play] {
        for p in plays {
            entries.append(p.jump ? .snap(p) : (p.external ? .wait(p) : .play(p)))
            registry.begin(p)
            if !p.external {
                runner?.start(p)
            } else if !p.jump {
                wait(p)
            }
        }
        return plays
    }

    private func wait(_ p: Play) {
        outside[p.id] = p.node
        guard let transitionMs else { return }
        runner?.after(transitionMs + Animator.reserveMs) { [weak self] in
            guard let self, self.outside[p.id] != nil else { return }
            self.cache.log.say("nav: the end of a screen transition was not reported")
            self.ended(p.id)
        }
    }

    private func cut(_ t: LeftTurn) {
        let waited = registry.waiting(t.block)
        guard registry.cut(t) else { return }
        for id in waited { outside[id] = nil }
        entries.append(.cut(block: t.block, turn: turn))
    }

    // ---------------------------------------------------------------- ends

    /// The play `id` ended: its completion, or its guard timer. A play that already ended or was stopped is ignored.
    public func ended(_ id: Int, byGuard: Bool = false) {
        if byGuard, registry.isRunning(id) { guardLines.append("anim: the guard timer ended play \(id)") }
        outside[id] = nil
        registry.ended(id)
    }

    /// The queued turn of a block. It calls the host's `left` only when the block is still leaving with the same token.
    public func runTurn(_ t: LeftTurn) {
        guard registry.turn(t) else { return }
        entries.append(.left(block: t.block, turn: turn))
        onLeft(t.block)
    }

    // ---------------------------------------------------------------- lifecycle

    /// The app goes to the background: each play goes to its end, each exit queues its turn. A batch that comes later plays nothing.
    public func enterBackground() {
        plan.background = true
        outside = [:]
        registry.endAll()
    }

    /// The app is in front: each forever `play:` starts at its first pass.
    public func enterForeground() {
        plan.background = false
        again(turn: turn)
    }
}

// ---------------------------------------------------------------- plays.jsonl

extension Animator {
    /// The play log as the bytes of plays.jsonl: one JSON object for each entry, the line end 0x0A (also the last).
    public var playsJSONL: String { entries.map { Animator.line($0) + "\n" }.joined() }

    static func line(_ e: LogEntry) -> String {
        switch e {
        case .play(let p):
            let delay = Int((p.delayMs + 0.5).rounded(.down))
            // A `play:` has no id: the ids of the other plays are the same with and without it.
            if p.layer == .play { return "{\"turn\":\(p.turn),\"node\":\(p.node.id),\"layer\":\"play\",\"delay\":\(delay),\"spec\":\(quote(p.text))}" }
            var s = "{\"turn\":\(p.turn),\"id\":\(p.id),\"node\":\(p.node.id),\"layer\":\"\(p.layer.rawValue)\","
            switch p.layer {
            case .pose: s += "\"dir\":\"to\",\"delay\":\(delay),\"mask\":\(p.mask),"
            default: s += "\"dir\":\"\(p.dir == .down ? "down" : "up")\",\"delay\":\(delay),"
            }
            return s + "\"spec\":\(quote(p.text))}"
        case .snap(let p):
            return "{\"turn\":\(p.turn),\"node\":\(p.node.id),\"layer\":\"\(p.layer.rawValue)\",\"snap\":\"\(p.snap.rawValue)\"}"
        case .wait(let p): return "{\"turn\":\(p.turn),\"id\":\(p.id),\"node\":\(p.node.id),\"layer\":\"exit\",\"wait\":\"outside\"}"
        case .cut(let b, let t): return "{\"turn\":\(t),\"cut\":\(b)}"
        case .left(let b, let t): return "{\"turn\":\(t),\"left\":\(b)}"
        }
    }

    /// A string as the log has it: the UTF-16 text between quotes, `\"` and `\\`, `\u` and four lower-case hex digits for each unit outside 0x20 to 0x7e.
    static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.utf16 {
            if u == 0x22 { out += "\\\"" } else if u == 0x5c { out += "\\\\" } else if u >= 0x20 && u <= 0x7e { out.unicodeScalars.append(Unicode.Scalar(UInt8(u))) } else {
                let h = String(u, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - h.count) + h
            }
        }
        return out + "\""
    }
}

// The Core of the animation engine: the plan, the registry and the log, on a player that the host gives (docs/MOBILE_ANIMATION_DESIGN.md 3.2, 3.3, 8).
// No SwiftUI here. The player of row AN10 implements `PlayRunner` with `withAnimation`; the tests implement it with a fake clock.

/// The player. It plays the plays of the plan with the animation API of the OS and says when each one ended.
public protocol PlayRunner: AnyObject {
    /// Start `play` (design 3.2): set the flag of its layer in a transaction with its timing and a completion. The completion calls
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
    public private(set) var entries: [LogEntry] = []
    /// One line for each play that its guard timer ended (the simulator test needs 0 of them).
    public private(set) var guardLines: [String] = []
    /// The host's call of the engine: `left` of the block. It applies the batch that follows.
    public var onLeft: (UInt64) -> Void = { _ in }
    /// The number of the next batch.
    public private(set) var turn = 0
    private weak var runner: PlayRunner?
    /// Items of `screen` exits that wait for a container. Until one exists they end at once, after the batch.
    private var pendingScreens: [Int] = []
    /// A navigation container takes the end of `screen` items (NV1); with none, they end at once.
    public var hasContainer = false

    public init(mirror: Mirror, runner: PlayRunner, cache: SpecCache = SpecCache()) {
        self.mirror = mirror
        self.runner = runner
        self.cache = cache
        plan = Plan(cache: cache)
        registry.host = self
    }

    public var reducedMotion: Bool {
        get { plan.reducedMotion }
        set { plan.reducedMotion = newValue }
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
                registry.removed(key)
            case .leave(let block, let range):
                // A LEAVE of a block that is leaving is ignored: no new plays, the same token.
                if registry.isLeaving(block) { continue }
                let plays = start(plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving))
                var under = Set<NodeKey>()
                for k in range { if let top = mirror.live(k) { for n in mirror.subtree(top) { under.insert(n.key) } } }
                registry.leave(block, plays: plays, subtree: under)
                // The nodes with `data-boink-out="screen"`: the container ends them. With no container they end after the batch.
                for _ in plan.screens(range, mirror, block: block, leaving: registry.isLeaving) { pendingScreens.append(registry.addExternal(block)) }
                if let tok = registry.token(block), !registry.waiting(block).isEmpty {
                    runner?.after(Animator.cutMs) { [weak self] in self?.cut(LeftTurn(block: block, token: tok)) }
                }
            case .revive(let block, _):
                // The plan reads the plays of the block's LEAVE before the registry drops them.
                let plays = plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving)
                registry.revive(block)
                _ = start(plays)
            case .flip(let anchor):
                runner?.flip(plan.moves(anchor, mirror, turn: t))
            default:
                _ = start(plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving))
            }
        }
        turn = t + 1
        let screens = pendingScreens
        pendingScreens = []
        if !hasContainer { for id in screens { registry.endExternal(id) } }
        registry.flush()
    }

    @discardableResult
    private func start(_ plays: [Play]) -> [Play] {
        for p in plays {
            entries.append(p.jump ? .snap(p) : .play(p))
            registry.begin(p)
            runner?.start(p)
        }
        return plays
    }

    private func cut(_ t: LeftTurn) {
        guard registry.cut(t) else { return }
        entries.append(.cut(block: t.block, turn: turn))
    }

    // ---------------------------------------------------------------- ends

    /// The play `id` ended: its completion, or its guard timer. A play that already ended or was stopped is ignored.
    public func ended(_ id: Int, byGuard: Bool = false) {
        if byGuard, registry.isRunning(id) { guardLines.append("anim: the guard timer ended play \(id)") }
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
        registry.endAll()
    }

    public func enterForeground() { plan.background = false }
}

// ---------------------------------------------------------------- plays.jsonl

extension Animator {
    /// The play log as the bytes of plays.jsonl: one JSON object for each entry, the line end 0x0A (also the last).
    public var playsJSONL: String { entries.map { Animator.line($0) + "\n" }.joined() }

    static func line(_ e: LogEntry) -> String {
        switch e {
        case .play(let p):
            let delay = Int((p.delayMs + 0.5).rounded(.down))
            var s = "{\"turn\":\(p.turn),\"id\":\(p.id),\"node\":\(p.node.id),\"layer\":\"\(p.layer.rawValue)\","
            switch p.layer {
            case .pose: s += "\"dir\":\"to\",\"delay\":\(delay),\"mask\":\(p.mask),"
            default: s += "\"dir\":\"\(p.dir == .down ? "down" : "up")\",\"delay\":\(delay),"
            }
            return s + "\"spec\":\(quote(p.text))}"
        case .snap(let p):
            return "{\"turn\":\(p.turn),\"node\":\(p.node.id),\"layer\":\"\(p.layer.rawValue)\",\"snap\":\"\(p.snap.rawValue)\"}"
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

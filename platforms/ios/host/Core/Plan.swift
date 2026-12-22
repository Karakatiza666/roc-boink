// The plan of the plays (docs/MOBILE_ANIMATION_DESIGN.md 6.1): which play starts for each record of a batch.
// The Kotlin twin is host/core Plan.kt. Both write the same play log for the same recordings and cases.

public enum Layer: String {
    /// `play` is the layer of `play:` (docs/KEYFRAMES_DESIGN.md): the Animator starts it, not the plan.
    case enter, exit, pose, move, play
}

public enum Direction: String {
    /// Progress to 1: an enter, a pose to its new value, a move to the new place.
    case up
    /// Progress to 0: an exit (LEAVE).
    case down
    /// The exit back to open (REVIVE) is `up` on the exit layer.
    case to
}

/// What a play does when it does not animate: the end state at once.
public enum Snap: String {
    case open, closed, pose
}

/// One play that a record starts, or its end state at once. A play never stops another play (design 6.1): the player adds it to the layer.
public struct Play: Equatable {
    /// Unique in the session, from 1; 0 for a snap, which has no end to wait for; below 0 for a `play:`, which has its own count.
    /// A play is found by its id, never by its node handle.
    public let id: Int
    public let turn: Int
    public let node: NodeKey
    public let layer: Layer
    public let dir: Direction
    /// The spec text of the directive or the pose (the log shows it).
    public let text: String
    public let spec: AnimSpec
    /// Delay of the spec plus the stagger steps, in ms.
    public let delayMs: Double
    /// No motion: reduced motion, a batch over the limit, or a background batch. The layer goes to the end state at once.
    public let jump: Bool
    /// For a pose: the fields that change (the bit i is the field i of `Field`: opacity, dx, dy, mx, my, sx, sy, rotate), and the 8 numbers of the new value.
    public let mask: Int
    public let pose: [Double]
    /// An item that is not a play: the exit waits for the container (`screen`) to end it. The player does not start it.
    public let external: Bool

    /// The end state of a play that does not animate.
    public var snap: Snap { layer == .pose ? .pose : (layer == .exit && dir == .down ? .closed : .open) }

    /// When the play ends, from its start, in ms: the delay and the duration (a spring: its settle time). A `play:` has all its passes,
    /// and a forever one has no end.
    public var endsAfterMs: Double { jump ? 0 : delayMs + (layer == .play ? spec.playLength : spec.durationMs) }
}

public final class Plan {
    /// Plays that one batch starts (design 6.1); over it, a play goes to its end state at once.
    public static let batchLimit = 256
    /// Steps of the stagger (design 6.1).
    public static let staggerSteps = 20

    public let cache: SpecCache
    public var reducedMotion = false
    /// A batch that comes in the background plays nothing.
    public var background = false

    private var nextID = 1
    private var count = 0
    /// The 8 numbers of the pose that each node has drawn (or its own state). A node that is not here has no first value yet.
    private var poses: [NodeKey: [Double]] = [:]

    public init(cache: SpecCache) { self.cache = cache }

    /// The batch starts: the count of plays begins at 0.
    public func begin() { count = 0 }

    /// A node went: its pose state goes with it.
    public func forget(_ node: NodeKey) { poses[node] = nil }

    /// A move that really starts (its place changed) takes one of the batch's plays: false when the limit is over.
    public func claimMove() -> Bool { claim() }

    /// A play that the plan does not make (a move, a `play:`) takes one of the batch's plays: false when the limit is over.
    public func claim() -> Bool {
        if count >= Plan.batchLimit { return false }
        count += 1
        return true
    }

    private func make(_ turn: Int, _ node: NodeKey, _ layer: Layer, _ dir: Direction, _ text: String, _ spec: AnimSpec, delay: Double, forceJump: Bool = false, mask: Int = 0, pose: [Double] = [], external: Bool = false) -> Play {
        // A `screen` item is not a play: the container ends it, also with reduced motion, and it takes no play of the batch.
        var jump = forceJump || background || (reducedMotion && !spec.always && !external)
        if !jump && !external {
            if count >= Plan.batchLimit { jump = true } else { count += 1 }
        }
        var id = 0
        if !jump {
            id = nextID
            nextID += 1
        }
        return Play(id: id, turn: turn, node: node, layer: layer, dir: dir, text: text, spec: spec, delayMs: delay, jump: jump, mask: mask, pose: pose, external: external)
    }

    /// The spec text of a node for a side: `in` or `out`, else the `transition:` text.
    private func text(_ n: Node, side: String) -> String? { n.attr("data-boink-\(side)") ?? n.attr("data-boink-t") }

    /// The word `screen` as the whole `data-boink-out` text is reserved for the navigation container (NV1): it never goes to the
    /// parser and has no log line. A node with it is an item that the container ends ("ended from outside").
    public static let screenWord = "screen"

    /// A container (a navigation stack) is there: a `screen` exit waits for it. With none, such an exit ends at once.
    public var container = false

    /// The marks of a record: the nodes of the range whose spec text plays, in tree order (a nil spec is a `screen` item). A node of the
    /// block's own clone plays; a node of another block plays only when its spec is `global`. `skip` says which nodes already leave with their own block.
    private func marks(_ mirror: Mirror, _ range: [NodeKey], block: UInt64, side: String, skip: (Node) -> Bool) -> [(Node, String, AnimSpec?)] {
        var out: [(Node, String, AnimSpec?)] = []
        for key in range {
            guard let top = mirror.live(key) else { continue }
            for n in mirror.subtree(top) where n.kind == Wire.element && !skip(n) {
                if side == "out", n.attr("data-boink-out") == Plan.screenWord {
                    if n.block == block { out.append((n, Plan.screenWord, nil)) }
                    continue
                }
                guard let t = text(n, side: side), case .play(let spec) = cache.directive(t) else { continue }
                if n.block == block || spec.global { out.append((n, t, spec)) }
            }
        }
        return out
    }

    /// The delay of each mark: the delay of its spec plus the stagger for each earlier mark with the same text in the record.
    private func staggered(_ marks: [(Node, String, AnimSpec?)]) -> [Double] {
        var seen: [[UInt8]: Int] = [:]
        return marks.map { (_, t, spec) in
            guard let spec else { return 0 }
            let k = Array(t.utf8)
            let i = seen[k] ?? 0
            seen[k] = i + 1
            return spec.delayMs + Double(min(i, Plan.staggerSteps)) * spec.staggerMs
        }
    }

    /// The plays of one record of an applied batch. `leaveOf` gives the plays that the LEAVE of a block started (the registry keeps
    /// them), so a REVIVE can turn them back. `leaving` says whether a block is leaving: its nodes have no second exit.
    public func plan(_ e: Event, _ mirror: Mirror, turn: Int, leaveOf: (UInt64) -> [Play], leaving: (UInt64) -> Bool) -> [Play] {
        switch e {
        case .intro(let block, let range):
            let ms = marks(mirror, range, block: block, side: "in", skip: { _ in false })
            return zip(ms, staggered(ms)).compactMap { m, d in m.2.map { make(turn, m.0.key, .enter, .up, m.1, $0, delay: d) } }
        case .leave(let block, let range):
            let ms = marks(mirror, range, block: block, side: "out", skip: { leaving($0.block) })
            return zip(ms, staggered(ms)).map { m, d in
                guard let spec = m.2 else {
                    // A `screen` item: the container ends it. With no container (or in the background) the node is closed at once.
                    return make(turn, m.0.key, .exit, .down, m.1, AnimSpec.instant, delay: 0, forceJump: !container, external: true)
                }
                return make(turn, m.0.key, .exit, .down, m.1, spec, delay: d)
            }
        case .revive(let block, _):
            // The exit plays back with the timing of its `out:` spec: no delay, no stagger. Only the plays of this block's LEAVE.
            return leaveOf(block).filter { !$0.external && mirror.live($0.node) != nil }.map { p in make(turn, p.node, .exit, .up, p.text, p.spec, delay: 0) }
        case .pose(let key, let new):
            guard let n = mirror.live(key), let p = poseplay(n, new: new, turn: turn) else { return [] }
            return [p]
        default:
            return []
        }
    }

    /// The marked items before the anchor of a FLIP: the player starts a move for each whose place changed (and claims it first).
    public func moves(_ anchor: NodeKey, _ mirror: Mirror, turn: Int) -> [Play] {
        guard let a = mirror.live(anchor), let parent = a.parent.flatMap({ mirror.node($0) }) else { return [] }
        var out: [Play] = []
        for k in mirror.kids(parent) {
            if k.id == a.id { break }
            if k.kind == Wire.element, let t = k.attr("data-boink-animate"), case .play(let spec) = cache.directive(t, moves: true) {
                out.append(Play(id: 0, turn: turn, node: k.key, layer: .move, dir: .up, text: t, spec: spec, delayMs: spec.delayMs, jump: background || (reducedMotion && !spec.always), mask: 0, pose: [], external: false))
            }
        }
        return out
    }

    /// The 8 numbers of the last frame of a pose spec.
    static func target(_ spec: AnimSpec) -> [Double] { spec.frames[spec.frames.count - 1].v }

    /// A new `pose` text (design 5.3). The first value applies with no play. A text that is taken away jumps to the own state.
    /// A field plays only when its number changes: a text with the same numbers starts nothing. A text that does not parse
    /// plays nothing (one log line) and the pose that was drawn stays.
    private func poseplay(_ n: Node, new: String?, turn: Int) -> Play? {
        let last = poses[n.key]
        guard let new, !new.isEmpty else {
            poses[n.key] = Field.own
            // An empty first value is the own state: nothing to draw. Otherwise the node jumps to its own state.
            guard let last, last != Field.own else { return nil }
            return make(turn, n.key, .pose, .to, "", AnimSpec.instant, delay: 0, forceJump: true, pose: Field.own)
        }
        guard case .play(let spec) = cache.pose(new) else { return nil }
        let to = Plan.target(spec)
        poses[n.key] = to
        guard let last else { return make(turn, n.key, .pose, .to, new, spec, delay: spec.delayMs, forceJump: true, pose: to) }
        var mask = 0
        for i in 0..<8 where to[i] != last[i] { mask |= 1 << i }
        if mask == 0 { return nil }
        return make(turn, n.key, .pose, .to, new, spec, delay: spec.delayMs, mask: mask, pose: to)
    }
}

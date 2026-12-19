// The end of an exit (docs/MOBILE_ANIMATION_DESIGN.md 6.2): tokens, wait lists, the queued turn that calls `left`.
// The Kotlin twin is host/core Anim.kt. Both are tested by the same scripted cases (tests/mobile/anim/registry.cases).

/// A turn that the host queues on its main thread: `left` of a block, if its token is still the one in the registry.
public struct LeftTurn: Equatable {
    public let block: UInt64
    public let token: Int
}

/// What the registry asks of its host.
public protocol RegistryHost: AnyObject {
    /// Queue one turn: the host calls `Registry.turn` for it later, on its main thread.
    func queue(_ t: LeftTurn)
    /// The play `id` goes to its end now (its node went, the exit was cut, or the app left the screen): the host stops it. No completion follows.
    func stop(_ id: Int)
}

public final class Registry {
    /// A running play that the registry knows.
    struct Active {
        let node: NodeKey
        let layer: Layer
        let dir: Direction
    }

    public weak var host: RegistryHost?
    private var counter = 0
    /// The token of each block that is leaving. A REVIVE takes it away.
    private var tokens: [UInt64: Int] = [:]
    /// The running plays.
    private var active: [Int: Active] = [:]
    /// The play ids that each leaving block waits for.
    private var waits: [UInt64: Set<Int>] = [:]
    /// The plays that the LEAVE of a block started, in order (a REVIVE turns these back).
    private var started: [UInt64: [Play]] = [:]
    /// Blocks whose turn is queued with this token.
    private var queued: [UInt64: Int] = [:]
    /// Inside a batch no turn is queued: the exits that have nothing to wait for queue their turn after it.
    private var holding = false

    /// Items that are not plays: something outside ends them ("ended from outside": a navigation container, NV1). Ids are negative.
    private var externalCounter = 0

    public init() {}

    /// A new item for the wait list of `block` that the registry cannot end itself. Call it after `leave`.
    public func addExternal(_ block: UInt64) -> Int {
        externalCounter -= 1
        waits[block, default: []].insert(externalCounter)
        return externalCounter
    }

    /// The outside says that item `id` ended (an id that is not waited for is ignored).
    public func endExternal(_ id: Int) {
        var hit = false
        for b in waits.keys where waits[b]!.remove(id) != nil { hit = true }
        if hit { queueReady() }
    }

    public func isLeaving(_ block: UInt64) -> Bool { tokens[block] != nil }
    public func token(_ block: UInt64) -> Int? { tokens[block] }
    public var runningCount: Int { active.count }
    public func isRunning(_ id: Int) -> Bool { active[id] != nil }
    public func leaveStarted(_ block: UInt64) -> [Play] { started[block] ?? [] }
    public func waiting(_ block: UInt64) -> [Int] { (waits[block] ?? []).sorted() }

    /// A batch is being applied.
    public func begin() { holding = true }

    /// A play starts. A play that does not animate (a snap) has no end to wait for.
    public func begin(_ p: Play) {
        if p.jump { return }
        active[p.id] = Active(node: p.node, layer: p.layer, dir: p.dir)
    }

    /// LEAVE of `block`: a new token, and the wait list. `plays` are the plays that this LEAVE started; `subtree` are the nodes
    /// of its range with everything under them (the exit plays that already run there are waited for too).
    /// A LEAVE of a block that is leaving is ignored: false.
    @discardableResult
    public func leave(_ block: UInt64, plays: [Play], subtree: Set<NodeKey>) -> Bool {
        if tokens[block] != nil { return false }
        counter += 1
        tokens[block] = counter
        queued[block] = nil
        var wait = Set(plays.filter { !$0.jump }.map { $0.id })
        for (id, a) in active where a.layer == .exit && a.dir == .down && subtree.contains(a.node) { wait.insert(id) }
        waits[block] = wait
        started[block] = plays
        queueReady()
        return true
    }

    /// REVIVE of `block`: the token goes. The block's own plays are turned back by the plan; its wait list is dropped.
    @discardableResult
    public func revive(_ block: UInt64) -> Bool {
        guard tokens[block] != nil else { return false }
        tokens[block] = nil
        waits[block] = nil
        started[block] = nil
        queued[block] = nil
        return true
    }

    /// The play `id` ended (its completion, its guard, or its node went). An id that is not running is ignored.
    public func ended(_ id: Int) {
        guard active.removeValue(forKey: id) != nil else { return }
        for b in waits.keys { waits[b]!.remove(id) }
        queueReady()
    }

    /// A node is removed: its plays end now and leave each wait list.
    public func removed(_ node: NodeKey) {
        for id in active.filter({ $0.value.node == node }).keys.sorted() {
            host?.stop(id)
            ended(id)
        }
    }

    /// The batch is applied: each exit that has nothing to wait for queues its turn.
    public func flush() {
        holding = false
        queueReady()
    }

    /// Queues the turn of each leaving block that waits for nothing, the oldest LEAVE first.
    private func queueReady() {
        if holding { return }
        for (block, tok) in tokens.sorted(by: { $0.value < $1.value }) where (waits[block]?.isEmpty ?? true) && queued[block] != tok {
            queued[block] = tok
            host?.queue(LeftTurn(block: block, token: tok))
        }
    }

    /// The queued turn. It gives true (the host calls `left`) only if the block is still leaving with the same token.
    public func turn(_ t: LeftTurn) -> Bool {
        guard tokens[t.block] == t.token else { return false }
        tokens[t.block] = nil
        waits[t.block] = nil
        started[t.block] = nil
        queued[t.block] = nil
        return true
    }

    /// The exit is cut (10 s after its LEAVE, design 6.1): the plays that it waits for end now. False when the token is old.
    @discardableResult
    public func cut(_ t: LeftTurn) -> Bool {
        guard tokens[t.block] == t.token else { return false }
        for id in (waits[t.block] ?? []).sorted() where id > 0 {
            host?.stop(id)
            active[id] = nil
        }
        for b in waits.keys { waits[b]!.subtract(waits[t.block] ?? []) }
        waits[t.block] = []
        queueReady()
        return true
    }

    /// The app goes to the background: each play goes to its end, each exit queues its turn.
    public func endAll() {
        for id in active.keys.sorted() { host?.stop(id) }
        active = [:]
        for b in waits.keys { waits[b] = [] }
        queueReady()
    }
}

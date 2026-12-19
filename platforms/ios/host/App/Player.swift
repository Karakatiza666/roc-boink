// The SwiftUI player (docs/MOBILE_ANIMATION_DESIGN.md 3.2, 3.3): it plays the plays of the Core with `withAnimation` and its completion.
// A layer holds only its end state. SwiftUI animates to it, also when plays overlap.
import Observation
import SwiftUI

/// What the template says of one layer of a node: enter, exit or pose.
final class LayerModel {
    let node: NodeKey
    let kind: Layer
    /// The frames of an enter or exit spec (a pose has none).
    let frames: [Frame]
    /// The play that started last on this layer, and all that have not ended.
    var latest = 0
    var playing = Set<Int>()

    init(node: NodeKey, kind: Layer, frames: [Frame] = []) {
        self.node = node
        self.kind = kind
        self.frames = frames
    }
}

/// The end states of the layers of a node.
struct LayerValues: Equatable {
    /// The progress of the enter and the exit: 1 is open, 0 is closed.
    var enter = 1.0, exit = 1.0
    /// The eight numbers of the pose, in the order of `Field`.
    var pose = Field.own
    /// The enter and the exit are open and nothing plays on them: they draw the own state, also when the frame at 100 % is another one (design 2).
    var enterRests = true, exitRests = true
}

/// What SwiftUI shows of one node of the mirror. It keeps its identity while the node token lives, also when its view goes and comes again.
@Observable final class NodeModel: Identifiable {
    @ObservationIgnored let key: NodeKey
    @ObservationIgnored let kind: Int
    @ObservationIgnored let tag: String
    /// The layers come from the directives of the template, so they never change: a view modifier that comes or goes would reset the view.
    @ObservationIgnored let enter: LayerModel?
    @ObservationIgnored let exit: LayerModel?
    @ObservationIgnored let pose: LayerModel?
    @ObservationIgnored let moves: Bool
    var text = ""
    var attrs: [String: String] = [:]
    var kids: [NodeModel] = []
    var leaving = false
    /// A move (FLIP): the epoch changes in the same update as the new order.
    var epoch = 0
    var moveTiming: Animation?
    /// The place among the siblings, from the last batch.
    @ObservationIgnored var index = -1
    @ObservationIgnored var shown = false
    /// The plays that wait for the first frame of the view. They start one time for the node token.
    @ObservationIgnored private var first: [() -> Void] = []

    var id: NodeKey { key }

    init(_ n: Node, cache: SpecCache) {
        key = n.key
        kind = n.kind
        tag = n.tag
        func frames(_ side: String) -> LayerModel? {
            guard let t = n.attr("data-boink-\(side)") ?? n.attr("data-boink-t"), t != Plan.screenWord, case .play(let spec) = cache.directive(t) else { return nil }
            return LayerModel(node: n.key, kind: side == "in" ? .enter : .exit, frames: spec.frames)
        }
        let element = n.kind == Wire.element
        enter = element ? frames("in") : nil
        exit = element ? frames("out") : nil
        pose = element && n.defs.contains { $0.name == "pose" } ? LayerModel(node: n.key, kind: .pose) : nil
        moves = element && n.attr("data-boink-animate") != nil
    }

    var layered: Bool { enter != nil || exit != nil || pose != nil }

    /// The end states now, also while the view is away. The view has a copy in its own `@State`, so that SwiftUI takes each change in the
    /// transaction of its play. (Modifiers that read one observable value missed changes when plays of one batch followed each other.)
    @ObservationIgnored private(set) var layers = LayerValues()
    @ObservationIgnored private var show: ((LayerValues) -> Void)?

    func set(_ change: (inout LayerValues) -> Void) {
        change(&layers)
        show?(layers)
    }

    /// Runs `play` when the view is there (SwiftUI needs the state before the play on the screen).
    func whenShown(_ play: @escaping () -> Void) {
        if shown { DispatchQueue.main.async(execute: play) } else { first.append(play) }
    }

    /// `onAppear` of the node's view. It comes again after a pop of a page: then nothing is left to start.
    func appear(_ show: @escaping (LayerValues) -> Void) {
        self.show = show
        shown = true
        let plays = first
        first = []
        for p in plays { p() }
    }
}

/// The models of one mounted tree.
final class Screen {
    let cache: SpecCache
    private(set) var nodes: [NodeKey: NodeModel] = [:]
    /// The nodes that were there and have another place among their siblings after the last batch.
    private(set) var moved = Set<NodeKey>()

    init(cache: SpecCache) { self.cache = cache }

    /// Takes the state of the mirror, with no animation. It writes only what changed.
    @discardableResult
    func sync(_ mirror: Mirror) -> NodeModel {
        moved = []
        var live: [NodeKey: NodeModel] = [:]
        func walk(_ n: Node, _ index: Int) -> NodeModel {
            let m = nodes[n.key] ?? NodeModel(n, cache: cache)
            live[n.key] = m
            if m.index >= 0, m.index != index { moved.insert(n.key) }
            m.index = index
            if n.kind != Wire.element, m.text != n.name { m.text = n.name }
            var attrs: [String: String] = [:]
            for (i, d) in n.defs.enumerated() { if let v = n.values[i] { attrs[d.name] = v } }
            if m.attrs != attrs { m.attrs = attrs }
            if m.leaving != n.leaving { m.leaving = n.leaving }
            let kids = mirror.kids(n).filter { $0.kind != Wire.anchor && $0.kind != Wire.subNode }.enumerated().map { walk($1, $0) }
            if !kids.elementsEqual(m.kids, by: ===) { m.kids = kids }
            return m
        }
        let root = walk(mirror.root, 0)
        nodes = live
        return root
    }
}

final class Player: PlayRunner {
    let screen: Screen
    weak var animator: Animator?
    /// The plays that SwiftUI still has to end.
    private var running = Set<Int>()
    /// The plays of the batch that is applied now.
    private var pending: [() -> Void] = []

    init(screen: Screen) { self.screen = screen }

    /// The native animation of a play: the CSS control points, or the mass, stiffness and damping of the wire. SwiftUI removes a spring
    /// about 0.2 s after its settle time, so a spring ends logically at that time (design 11.1, R5).
    static func animation(_ play: Play) -> Animation {
        let base: Animation
        switch play.spec.timing {
        case .bezier(let a, let b, let c, let d): base = .timingCurve(a, b, c, d, duration: play.spec.durationMs / 1000)
        case .spring(let m, let k, let c): base = .interpolatingSpring(mass: m, stiffness: k, damping: c, initialVelocity: 0).logicallyComplete(after: play.spec.durationMs / 1000)
        }
        return play.delayMs > 0 ? base.delay(play.delayMs / 1000) : base
    }

    /// A `withAnimation` makes SwiftUI take the changes before it, so the first states of all plays of a batch are set before the first play.
    func commit() {
        let plays = pending
        pending = []
        for p in plays { p() }
    }

    func start(_ play: Play) {
        let node = screen.nodes[play.node]
        let layer = play.layer == .enter ? node?.enter : (play.layer == .exit ? node?.exit : node?.pose)
        let change = {
            guard let node else { return }
            node.set {
                switch play.layer {
                case .enter: $0.enter = 1
                case .exit: $0.exit = play.dir == .down ? 0 : 1
                default: $0.pose = play.pose
                }
            }
        }
        if play.jump {
            change()
            return rest(node, layer)
        }
        running.insert(play.id)
        layer?.playing.insert(play.id)
        rest(node, layer)
        // The guard timer (design 3.3) counts from here, also for a view that never comes.
        // SwiftUI ends a play that others overlap with the last of them: such a play ends here, by its time, and it is no fault.
        layer?.latest = play.id
        after(min(play.endsAfterMs + Animator.guardMs, Animator.guardMaxMs)) { [weak self] in
            self?.ended(play.id, by: layer.map { $0.latest != play.id } ?? false ? .overlap : .guardTimer, of: node)
        }
        let run = { [weak self] in
            Trace.shared.play(play)
            withAnimation(Player.animation(play), completionCriteria: play.spec.isSpring ? .logicallyComplete : .removed, change) { self?.ended(play.id, by: .completion, of: node) }
        }
        if play.layer == .enter, let node {
            // The first frame of a new view has the closed state.
            node.set { $0.enter = 0 }
            node.whenShown(run)
        } else {
            pending.append(run)
        }
    }

    private enum End: String { case completion, overlap, guardTimer }

    private func ended(_ id: Int, by end: End, of node: NodeModel?) {
        guard running.remove(id) != nil else { return }
        Trace.shared.add("end", "\"id\":\(id),\"by\":\"\(end.rawValue)\"")
        node.map { settle($0, id) }
        animator?.ended(id, byGuard: end == .guardTimer)
    }

    /// The layer has its end state already, and the node goes or is not on the screen: only the completion must not count.
    func stop(_ id: Int) {
        guard running.remove(id) != nil else { return }
        for n in screen.nodes.values { settle(n, id) }
    }

    private func settle(_ node: NodeModel, _ id: Int) {
        for layer in [node.enter, node.exit] where layer?.playing.remove(id) != nil { rest(node, layer) }
    }

    /// Writes whether the layer rests open. It is no part of a play, so it does not animate.
    private func rest(_ node: NodeModel?, _ layer: LayerModel?) {
        guard let node, let layer, layer.kind != .pose else { return }
        let path: WritableKeyPath<LayerValues, Bool> = layer.kind == .enter ? \.enterRests : \.exitRests
        let rests = layer.playing.isEmpty && (layer.kind == .enter ? node.layers.enter : node.layers.exit) == 1
        guard node.layers[keyPath: path] != rests else { return }
        Trace.shared.add("rest", "\"node\":\(node.key.id),\"gen\":\(node.key.generation),\"layer\":\"\(layer.kind.rawValue)\",\"on\":\(rests)")
        node.set { $0[keyPath: path] = rests }
    }

    func queue(_ turn: LeftTurn) { DispatchQueue.main.async { [weak self] in self?.animator?.runTurn(turn) } }

    func after(_ ms: Double, _ fire: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + ms / 1000, execute: fire) }

    func flip(_ items: [Play]) {
        for p in items where !p.jump {
            guard let node = screen.nodes[p.node], screen.moved.contains(p.node), let animator, animator.plan.claimMove() else { continue }
            node.moveTiming = Player.animation(p)
            node.epoch += 1
            Trace.shared.add("move", "\"node\":\(p.node.id)")
        }
    }
}

extension Trace {
    /// A play starts: what the checker needs to ask the oracle.
    func play(_ p: Play) {
        let timing: String
        switch p.spec.timing {
        case .bezier(let a, let b, let c, let d): timing = "[\"bezier\",\(a),\(b),\(c),\(d)]"
        case .spring(let m, let k, let c): timing = "[\"spring\",\(m),\(k),\(c)]"
        }
        let frames = p.spec.frames.map { "[\($0.t)," + Trace.list($0.v) + "]" }.joined(separator: ",")
        add("play", "\"id\":\(p.id),\"turn\":\(p.turn),\"node\":\(p.node.id),\"gen\":\(p.node.generation),\"layer\":\"\(p.layer.rawValue)\",\"dir\":\"\(p.dir.rawValue)\","
            + "\"delay\":\(p.delayMs),\"duration\":\(p.spec.durationMs),\"timing\":\(timing),\"frames\":[\(frames)],\"pose\":\(Trace.list(p.pose))")
    }
}

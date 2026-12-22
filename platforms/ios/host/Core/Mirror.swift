// The applier: records into the logical mirror (the Kotlin twin is host/core Mirror.kt; the reference is tests/mobile/parity.py).
// The mirror is a value: a batch is applied to a copy, so a WireError leaves the published tree as it was.

/// A node's identity: a recycled handle gets a new generation, so old keys never match it.
public struct NodeKey: Hashable {
    public let id: Int
    public let generation: Int
}

public struct AttrDef {
    public let code: Int
    public let name: String
    public let value: String
}

public struct Proto {
    public let kind: Int
    public let parent: Int
    public let name: String
    public let arg: String
    public let defs: [AttrDef]
}

public struct HandlerDef {
    public let proto: Int
    public let index: Int
    public let mode: Int
    public let event: String
}

public struct Template {
    public let id: Int
    public let protos: [Proto]
    public let handlers: [HandlerDef]
}

/// The numbers of the last LAZY record of a `list`.
public struct LazyRecord: Equatable {
    public var block: UInt64
    public var slot: Int
    public var len: Int
    public var start = 0, end = 0, pin = 0, shift = 0, range = 0, initial = 0, overscan = 0, stripe = 0
}

public struct Node {
    public let id: Int
    public let generation: Int
    /// The 64-bit block handle of the node's CLONE (Wire.noBlock for the root).
    public let block: UInt64
    public let tmpl: Int
    public let base: Int
    public let kind: Int
    /// The tag of an element, the text of a text node, the kind of a subscription.
    public internal(set) var name: String
    public let defs: [AttrDef]
    /// One value per definition: nil is absent, "" is present and empty (BOOL presence).
    public internal(set) var values: [String?]
    public internal(set) var parent: Int?
    public internal(set) var kids: [Int] = []
    public internal(set) var lazy: LazyRecord?
    /// A leaving block's node: it stays on screen for its exit and takes no input.
    public internal(set) var leaving = false

    public var key: NodeKey { NodeKey(id: id, generation: generation) }
    public var tag: String { kind == Wire.element ? name : "" }

    init(id: Int, generation: Int, block: UInt64, tmpl: Int, base: Int, kind: Int, name: String, defs: [AttrDef]) {
        self.id = id
        self.generation = generation
        self.block = block
        self.tmpl = tmpl
        self.base = base
        self.kind = kind
        self.name = name
        self.defs = defs
        self.values = defs.map { $0.code == Wire.staticAttr ? $0.value : nil }
    }

    /// The value of attribute `attr` (the last set definition of that name), or nil.
    public func attr(_ attr: String) -> String? {
        var out: String?
        for i in defs.indices where defs[i].name == attr && values[i] != nil { out = values[i] }
        return out
    }

    /// The decoded value of `attr` (Props), or nil when absent.
    public func prop(_ attr: String) -> Prop? { self.attr(attr).flatMap { try? Props.decode(tag: tag, attr: attr, $0) } }
}

/// What a batch asks of the host after it is published, in record order.
/// A node with a `play:` and the text of its `data-boink-play`.
public struct PlayMark: Equatable {
    public let node: NodeKey
    public let text: String
}

public enum Event: Equatable {
    /// INTRO: the nodes of the range, and the block (the block of the node at `d`, design 6.1).
    case intro(block: UInt64, range: [NodeKey])
    /// A CLONE made these nodes, which have a `play:`, in tree order. The text is in the event: a REMOVE in the same batch can take the node.
    case made([PlayMark])
    case leave(block: UInt64, range: [NodeKey])
    case revive(block: UInt64, range: [NodeKey])
    case flip(NodeKey)
    /// A node went (REMOVE), children first.
    case removed(NodeKey)
    /// The attribute `pose` of a node got a new wire text (nil: taken away).
    case pose(NodeKey, new: String?)
    /// A live value (PROP) the engine wrote.
    case prop(NodeKey, String)
    /// A timer: id, delay in ms; a negative delay cancels.
    case timer(Int, Int64)
}

public final class Mirror {
    struct Tables {
        var tmpls: [Int: Template] = [:]
        var nodes: [Int: Node] = [:]
        var generations = 0
        var subs: [SubKey: (String, String)] = [:]
        var timers: [Int: UInt64] = [:]
        var leaving: [UInt64] = []
    }

    struct SubKey: Hashable {
        let block: UInt64
        let index: Int
    }

    var t: Tables

    public init() {
        t = Tables()
        t.nodes[0] = Node(id: 0, generation: 0, block: Wire.noBlock, tmpl: Wire.none, base: 0, kind: Wire.element, name: "window", defs: [])
    }

    public var root: Node { t.nodes[0]! }
    public func node(_ h: Int) -> Node? { t.nodes[h] }
    public func template(_ id: Int) -> Template? { t.tmpls[id] }
    public var leavingBlocks: [UInt64] { t.leaving }
    public var timers: [Int: UInt64] { t.timers }

    /// The node of `key` when it is still mounted with that generation.
    public func live(_ key: NodeKey) -> Node? {
        guard let n = t.nodes[key.id], n.generation == key.generation else { return nil }
        return n
    }

    /// The children of `n`, in order.
    public func kids(_ n: Node) -> [Node] { n.kids.compactMap { t.nodes[$0] } }

    /// `n` and everything under it, parents first.
    public func subtree(_ n: Node) -> [Node] {
        var out = [n]
        for k in kids(n) { out += subtree(k) }
        return out
    }

    /// Applies every record of `batch`. A WireError leaves the published tree as it was.
    public func apply(_ batch: Batch, turn: Int) throws -> [Event] {
        var work = t
        var out: [Event] = []
        try Mirror.records(&work, batch, turn, &out)
        t = work
        return out
    }

    // ---------------------------------------------------------------- records

    private static func node(_ s: Tables, _ h: Int, _ where_: String) throws -> Node {
        guard let n = s.nodes[h] else { throw WireError("\(where_): no node \(h)") }
        return n
    }

    private static func records(_ s: inout Tables, _ batch: Batch, _ turn: Int, _ out: inout [Event]) throws {
        var k = 0
        let n = batch.count
        while k < n {
            let at = "turn \(turn) record \(k)"
            let code = batch.word(k, 0)
            let a = batch.word(k, 1), b = batch.word(k, 2), c = batch.word(k, 3), d = batch.word(k, 4)
            let blk = batch.block(k)
            let s1 = try batch.str(k, 5)
            let s2 = try batch.str(k, 7)
            try need(batch.word(k, 9) == 0, "\(at): pad \(batch.word(k, 9))")
            try need(blk == 0 || Wire.blockCodes.contains(code), "\(at): record code \(code) with a block handle")
            k += 1
            switch code {
            case Wire.template:
                var protos: [Proto] = []
                for p in 0..<b {
                    try need(k < n && batch.word(k, 0) == Wire.proto, "\(at): TEMPLATE \(a): PROTO \(p) expected")
                    let kind = batch.word(k, 1)
                    let parent = batch.word(k, 2)
                    let ndefs = batch.word(k, 3)
                    try need(kind >= Wire.element && kind <= Wire.subNode, "\(at): proto kind \(kind)")
                    try need(parent == Wire.none || (parent >= 0 && parent < p), "\(at): proto \(p) parent \(parent)")
                    let name = try batch.str(k, 5)
                    let arg = try batch.str(k, 7)
                    if kind == Wire.element { try need(Wire.tag.contains(name), "\(at): tag \"\(name)\" is not a mobile tag") }
                    k += 1
                    var defs: [AttrDef] = []
                    for i in 0..<ndefs {
                        try need(k < n && batch.word(k, 0) == Wire.attrdef && batch.word(k, 2) == i, "\(at): ATTRDEF \(i) of proto \(p) expected")
                        let ac = batch.word(k, 1)
                        try need(ac >= Wire.staticAttr && ac < Wire.holeStyle, "\(at): ATTRDEF code \(ac)")
                        let an = try batch.str(k, 5)
                        let av = try batch.str(k, 7)
                        if ac == Wire.staticAttr { try valid(name, an, av, at) }
                        defs.append(AttrDef(code: ac, name: an, value: av))
                        k += 1
                    }
                    protos.append(Proto(kind: kind, parent: parent, name: name, arg: arg, defs: defs))
                }
                var handlers: [HandlerDef] = []
                for i in 0..<c {
                    try need(k < n && batch.word(k, 0) == Wire.handler, "\(at): HANDLER \(i) expected")
                    let p = batch.word(k, 1)
                    try need(p < protos.count && protos[p].kind == Wire.element, "\(at): HANDLER on proto \(p), not an element")
                    let ev = try batch.str(k, 5)
                    try need(Wire.event.contains(ev), "\(at): HANDLER event \"\(ev)\" is not a mobile event")
                    handlers.append(HandlerDef(proto: p, index: batch.word(k, 2), mode: batch.word(k, 3), event: ev))
                    k += 1
                }
                for i in 0..<d {
                    try need(k < n && batch.word(k, 0) == Wire.slot, "\(at): SLOT \(i) expected")
                    let p = batch.word(k, 1)
                    try need(p < protos.count && protos[p].kind == Wire.anchor, "\(at): SLOT on proto \(p), not an anchor")
                    try need(Wire.slotKinds.contains(batch.word(k, 2)), "\(at): SLOT kind \(batch.word(k, 2))")
                    k += 1
                }
                // The engine gives a freed template's index to a new template: it may be defined again once no node of the old one is left.
                try need(!s.nodes.values.contains { $0.tmpl == a }, "\(at): TEMPLATE \(a) again while its nodes live")
                s.tmpls[a] = Template(id: a, protos: protos, handlers: handlers)
            case Wire.clone:
                guard let tm = s.tmpls[a] else { throw WireError("\(at): CLONE of template \(a) before its TEMPLATE") }
                try need(blk != Wire.noBlock && d == 0, "\(at): CLONE with no block")
                var made: [PlayMark] = []
                for (p, pr) in tm.protos.enumerated() {
                    let h = b + p
                    try need(h != Wire.none && s.nodes[h] == nil, "\(at): node \(h) is in use")
                    s.generations += 1
                    s.nodes[h] = Node(id: h, generation: s.generations, block: blk, tmpl: a, base: b, kind: pr.kind, name: pr.name, defs: pr.defs)
                    if let t = s.nodes[h]!.attr("data-boink-play") { made.append(PlayMark(node: s.nodes[h]!.key, text: t)) }
                    if pr.parent == Wire.none {
                        try insert(&s, h, c, at)
                    } else {
                        s.nodes[h]!.parent = b + pr.parent
                        s.nodes[b + pr.parent]!.kids.append(h)
                    }
                }
                if !made.isEmpty { out.append(.made(made)) }
            case Wire.text:
                let nd = try node(s, a, at)
                try need(nd.kind == Wire.textNode || nd.kind == Wire.holeText, "\(at): TEXT on node \(a), not a text node")
                if nd.name != s2 { s.nodes[a]!.name = s2 }
            case Wire.attr, Wire.prop, Wire.bool:
                let nd = try node(s, a, at)
                try need(b < nd.defs.count && nd.defs[b].name == s1, "\(at): node \(a) has no attribute \(b) \"\(s1)\"")
                let v: String?
                if code == Wire.bool {
                    try need(c == 0 || c == 1, "\(at): BOOL \(c)")
                    v = c == 1 ? "" : nil
                } else {
                    try valid(nd.tag, s1, s2, at)
                    v = s2
                }
                if nd.values[b] != v {
                    s.nodes[a]!.values[b] = v
                    if s1 == "pose" && code != Wire.prop { out.append(.pose(nd.key, new: v)) }
                }
                if code == Wire.prop { out.append(.prop(nd.key, s1)) }
            case Wire.style:
                throw WireError("\(at): STYLE, and the V1 schema has no style groups")
            case Wire.sub:
                _ = try node(s, a, at)
                s.subs[SubKey(block: blk, index: c)] = (s1, s2)
            case Wire.unsub:
                s.subs[SubKey(block: blk, index: c)] = nil
            case Wire.move, Wire.remove:
                guard let p = try node(s, a, at).parent else { throw WireError("\(at): node \(a) has no parent") }
                let kids = s.nodes[p]!.kids
                guard let i = kids.firstIndex(of: a), let j = kids.firstIndex(of: b), j >= i else { throw WireError("\(at): \(a)..\(b) is not a sibling range") }
                let range = Array(kids[i...j])
                s.nodes[p]!.kids.removeSubrange(i...j)
                for h in range {
                    if code == Wire.move { try insert(&s, h, c, at) } else { drop(&s, h, &out) }
                }
            case Wire.intro:
                let first = try node(s, a, at)
                let range = try siblings(s, first, try node(s, b, at))
                // The block is the block of the node at `d`, the base handle of the block (design 6.1), not of the first node.
                out.append(.intro(block: s.nodes[d]?.block ?? first.block, range: range.map { $0.key }))
            case Wire.flip:
                out.append(.flip(try node(s, a, at).key))
            case Wire.leave:
                let first = try node(s, b, at)
                let range = try siblings(s, first, try node(s, c, at))
                for r in range { s.nodes[r.id]!.leaving = true }
                s.leaving.append(blk)
                out.append(.leave(block: blk, range: range.map { $0.key }))
            case Wire.revive:
                guard let at0 = s.leaving.firstIndex(of: blk) else { throw WireError("\(at): REVIVE of block \(blk), which is not leaving") }
                s.leaving.remove(at: at0)
                let range = try siblings(s, try node(s, a, at), try node(s, b, at))
                for r in range { s.nodes[r.id]!.leaving = false }
                out.append(.revive(block: blk, range: range.map { $0.key }))
            case Wire.lazy:
                // block=block, b=slot, c=anchor (its parent is the list), d=len; s1="START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE".
                guard let list = try node(s, c, at).parent else { throw WireError("\(at): LAZY anchor \(c) has no parent") }
                let words = s1.split(separator: " ", omittingEmptySubsequences: false)
                try need(words.count == 8 && words.allSatisfy { isInteger($0) }, "\(at): LAZY numbers \"\(s1)\"")
                let v = words.map { Int($0)! }
                try need(v[0] >= 0 && v[0] <= v[1], "\(at): LAZY range \(v[0]) \(v[1])")
                s.nodes[list]!.lazy = LazyRecord(block: blk, slot: b, len: d, start: v[0], end: v[1], pin: v[2], shift: v[3], range: v[4], initial: v[5], overscan: v[6], stripe: v[7])
            case Wire.timer:
                let ms = UInt64(b) | UInt64(c) << 32
                s.timers[a] = ms
                out.append(.timer(a, Int64(bitPattern: ms)))
            case Wire.timerCancel:
                s.timers[a] = nil
                out.append(.timer(a, -1))
            default:
                throw WireError("\(at): record code \(code)" + (code >= Wire.proto && code <= Wire.slot ? " outside a TEMPLATE" : " is not a record"))
            }
        }
    }

    private static func isInteger(_ w: Substring) -> Bool {
        let u = Array(w.utf8)
        let digits = u.first == UInt8(ascii: "-") ? u.dropFirst() : u[...]
        return !digits.isEmpty && digits.allSatisfy { $0 >= 48 && $0 <= 57 } && Int(w) != nil
    }

    private static func valid(_ tag: String, _ attr: String, _ value: String, _ at: String) throws {
        do {
            _ = try Props.decode(tag: tag, attr: attr, value)
        } catch let e as WireError {
            throw WireError("\(at): <\(tag) \(attr)=\"\(value)\">: \(e.message)")
        }
    }

    /// The siblings from `first` to `last`, in order (a range of one parent).
    private static func siblings(_ s: Tables, _ first: Node, _ last: Node) throws -> [Node] {
        guard let p = first.parent, let kids = s.nodes[p]?.kids else { return [first] }
        guard let i = kids.firstIndex(of: first.id), let j = kids.firstIndex(of: last.id), j >= i else { return [first] }
        return kids[i...j].compactMap { s.nodes[$0] }
    }

    private static func insert(_ s: inout Tables, _ h: Int, _ before: Int, _ at: String) throws {
        let p: Int
        let pos: Int
        if before == Wire.none {
            p = 0
            pos = s.nodes[0]!.kids.count
        } else {
            guard let q = try node(s, before, at).parent else { throw WireError("\(at): node \(before) has no parent") }
            p = q
            pos = s.nodes[p]!.kids.firstIndex(of: before)!
        }
        s.nodes[h]!.parent = p
        s.nodes[p]!.kids.insert(h, at: pos)
    }

    static func drop(_ s: inout Tables, _ h: Int, _ out: inout [Event]) {
        guard let n = s.nodes[h] else { return }
        for k in n.kids { drop(&s, k, &out) }
        s.nodes[h] = nil
        out.append(.removed(n.key))
    }

    // ---------------------------------------------------------------- what the host does when it calls the engine

    /// A one-shot timer fired: it is no longer pending (the host calls this before it calls the engine).
    public func timerFired(_ id: Int) { t.timers[id] = nil }

    /// `left` of `block` gave 1: the block is gone from the leaving list.
    public func blockLeft(_ block: UInt64) {
        if let i = t.leaving.firstIndex(of: block) { t.leaving.remove(at: i) }
    }

    // ---------------------------------------------------------------- subscriptions

    /// The `app-state` media subscriptions, in the order of their blocks.
    func appStateSubs() -> [SubKey] {
        t.subs.filter { $0.value.0 == "media" && $0.value.1.hasPrefix("app-state\n") }.keys.sorted { ($0.block, $0.index) < ($1.block, $1.index) }
    }
    /// Whether `block` has subscription `index` (a SUB record that no UNSUB took away).
    public func hasSub(_ block: UInt64, _ index: Int) -> Bool { t.subs[SubKey(block: block, index: index)] != nil }

    /// The text of the subscription of `block` of kind `kind` with the lowest index, or nil (`<boink:title>`).
    public func subText(_ block: UInt64, kind: String) -> String? {
        t.subs.filter { $0.key.block == block && $0.value.0 == kind }.min { $0.key.index < $1.key.index }?.value.1
    }

    // ---------------------------------------------------------------- routing

    /// The handler of `event` on `node` itself: (block, index), or nil.
    public func handler(_ node: Node, _ event: String) -> (block: UInt64, index: Int)? {
        guard let tm = t.tmpls[node.tmpl] else { return nil }
        let proto = node.id - node.base
        return tm.handlers.first { $0.proto == proto && $0.event == event }.map { (node.block, $0.index) }
    }

    // ---------------------------------------------------------------- dumps

    /// The state.jsonl line of turn `turn` (tests/mobile/parity.py `Mirror.state`).
    public func state(_ turn: Int) -> String {
        func u(_ x: Int) -> J { .int(Int64(x)) }
        func num(_ x: UInt64) -> J { .uint(x) }
        var listeners: [J] = []
        for (h, n) in t.nodes {
            guard let tm = t.tmpls[n.tmpl] else { continue }
            for x in tm.handlers where n.base + x.proto == h { listeners.append(.arr([num(n.block), u(x.index), .str(x.event), u(h)])) }
        }
        var m: [(String, J)] = []
        let lazies: [J] = t.nodes.values.compactMap { $0.lazy }.map { z in
            .arr([num(z.block), u(z.slot), u(z.len), u(z.start), u(z.end), u(z.pin), u(z.shift), u(z.range), u(z.initial), u(z.overscan), u(z.stripe)])
        }
        if !lazies.isEmpty { m.append(("lazy", .arr(lazies.sorted(by: J.less)))) }
        m.append(("leaving", .arr(t.leaving.map(num))))
        m.append(("listeners", .arr(listeners.sorted(by: J.less))))
        m.append(("subs", .arr(t.subs.map { J.arr([num($0.key.block), u($0.key.index), .str($0.value.0), .str($0.value.1)]) }.sorted(by: J.less))))
        m.append(("timers", .arr(t.timers.map { J.arr([u($0.key), num($0.value)]) }.sorted(by: J.less))))
        m.append(("tree", tree(0)))
        m.append(("turn", u(turn)))
        return J.write(.obj(m))
    }

    private func tree(_ h: Int) -> J {
        let n = t.nodes[h]!
        var attrs: [String: J] = [:]
        for (i, d) in n.defs.enumerated() { if let v = n.values[i] { attrs[d.name] = d.code == Wire.holeBool ? .bool(true) : .str(v) } }
        return .arr([.int(Int64(n.id)), .uint(n.block), .int(Int64(n.kind)), .str(n.name), .obj(attrs.map { ($0.key, $0.value) }), .arr(n.kids.map(tree))])
    }
}

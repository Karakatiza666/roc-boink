// The applier of the macOS host (step M2 of the macOS parity plan, section 2.1): the
// records of one batch (boink_engine.h) applied in order to the node mirror (`Node`,
// Host.swift) and the AppKit views (Views.swift), then the views of the batch's new
// nodes made at its end (C1).
//
// Records: TEMPLATE (with its PROTO, ATTRDEF, HANDLER and SLOT records), CLONE, TEXT,
// ATTR, PROP, BOOL, SUB, UNSUB, MOVE, REMOVE, LAZY, TIMER, TIMER_CANCEL, and the animation records
// INTRO, LEAVE, REVIVE and FLIP, which go to the player (Anim.swift, step M16). STYLE never
// comes (the macOS schema has no style groups) and is fatal. A `data-boink-*` attribute is
// an animation spec: the mirror keeps it for the player, no view gets it.
//
// Element names: a PROTO's tag is the schema's (`vstack`, `button`); the mirror holds
// upstream's `ui-` name (`ui-vstack`, `ui-button`), which the taken view files
// (Views.swift, Lists.swift, Frames.swift, Hover.swift, Assets.swift) match on. The
// prefix is added once per PROTO record (`Host.elementName`), so those files stay as
// upstream has them.
//
// Events (C5): a node's listeners are the HANDLER records of its proto, and its `block`
// is the block handle of its CLONE: `Host.dispatch` sends an AppKit event to
// `boink_engine_dispatch(block, handler)`.
//
// Lists (C2): a row of a `list` is a CLONE before an anchor inside the list. Its nodes
// hold the values written to them, and the table makes its views when it first shows
// the row (`realize`, Lists.swift).

import AppKit
import BoinkEngine

/// No handle, no index (`BOINK_NONE`).
let noHandle = UInt32.max
/// No block: `BOINK_NONE` as a 64-bit block handle (index `BOINK_NONE`, generation 0). A block
/// handle is 64 bits (boink_engine.h): keep it whole, the low word alone is a stale handle.
let noBlock = UInt64(UInt32.max)

/// A subscription source: the block and the index of its SUB record.
struct SourceKey: Hashable, Comparable {
    let block: UInt64
    let index: UInt32
    static func < (l: SourceKey, r: SourceKey) -> Bool { (l.block, l.index) < (r.block, r.index) }
}

/// One ATTRDEF record: an attribute of a proto.
struct AttrDef {
    /// `BOINK_ATTR_*`.
    let code: UInt32
    let name: String
    /// The static value (`BOINK_ATTR_STATIC`).
    let value: String
}

/// One PROTO record with its ATTRDEF records and the HANDLER records on it.
struct Proto {
    /// `BOINK_PROTO_*`.
    let kind: UInt32
    /// The parent proto, or `noHandle` at the top level.
    let parent: UInt32
    /// An element's `ui-` name, a static text, or a subscription's kind.
    let name: String
    let defs: [AttrDef]
    var listeners: [String: Listener] = [:]
    /// The static attributes (`BOINK_ATTR_STATIC`) by name, made once per TEMPLATE: each
    /// CLONE of the proto shares the dictionary until it writes a value.
    let statics: [String: String]

    init(kind: UInt32, parent: UInt32, name: String, defs: [AttrDef]) {
        self.kind = kind
        self.parent = parent
        self.name = name
        self.defs = defs
        var statics: [String: String] = [:]
        for d in defs where d.code == UInt32(BOINK_ATTR_STATIC) { statics[d.name] = d.value }
        self.statics = statics
    }
}

/// One TEMPLATE record: its protos. Its SLOT records are checked, and the slots' anchors
/// are nodes with no view.
struct Template {
    var protos: [Proto]
}

extension Host {
    /// The mirror's name of the schema's element `tag` (upstream's `ui-` names).
    static func elementName(_ tag: String) -> String { "ui-" + tag }
    /// The names the applier compares with for each node or record, made once.
    static let hoverName = elementName("hover")

    /// Milliseconds since the Unix epoch, as `boink_engine_timer` and `every` take them.
    static func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

    // MARK: The batch

    /// Apply every record of the op buffer in order, make the new nodes' views (C1),
    /// clear the buffer, report the convention check, then lay out.
    func apply(layout: Bool = true) {
        let applied = timed ? Bench.now() : 0
        var count = 0
        var size = 0
        let ops = boink_engine_ops(&count)
        let arena = boink_engine_arena(&size)
        let typing = editingSearches()  // Toolbar.swift
        applying = true
        #if BOINK_TEST
        watchedSearches = typing.map { $0.1 }
        #endif
        if count > 0, let ops {
            let records = UnsafeBufferPointer(start: ops, count: count)
            let strings = UnsafeBufferPointer(start: arena, count: arena == nil ? 0 : size)
            var k = 0
            #if BOINK_TEST
            if Probe.splitting, let probe {
                // BOINK_SPLIT (test builds): the apply time by record code, and the batch end.
                while k < records.count {
                    let t0 = Bench.now(), code = records[k].code
                    k = record(records, k, strings)
                    probe.split[code, default: 0] += Bench.now() - t0
                }
                let t0 = Bench.now()
                finishBatch()
                probe.split[UInt32.max, default: 0] += Bench.now() - t0
            } else {
                while k < records.count { k = record(records, k, strings) }
                finishBatch()
            }
            #else
            while k < records.count { k = record(records, k, strings) }
            finishBatch()
            #endif
        }
        // A surface's shader status, once per batch; its `shader` event is queued (Drawing.swift).
        settleSurfaces()
        applying = false
        boink_engine_ops_clear()
        defer {
            // The batch's plays start after its layout; a leaving block with nothing to
            // play is given back now (its REMOVE is a turn of its own).
            if layout { for block in anim.finish() { giveBack(block) } }
        }
        var reportLength = 0
        if let report = boink_engine_check_report(&reportLength), reportLength > 0 {
            var text = String(decoding: UnsafeBufferPointer(start: report, count: reportLength), as: UTF8.self)
            if text.hasSuffix("\n") { text.removeLast() }
            logLine("check: \(text)")
        }
        let laidOut = timed ? Bench.now() : 0
        #if BOINK_TEST
        noteSearchFocus("the end of the batch")
        #endif
        if layout { sync() }
        #if BOINK_TEST
        noteSearchFocus("the layout")
        #endif
        if layout && menusDirty { syncMenuBar() }
        #if BOINK_TEST
        noteSearchFocus("the menu bar")
        watchedSearches = []
        #endif
        keepSearchFocus(typing)
        let done = timed ? Bench.now() : 0
        #if BOINK_TEST
        probe?.apply += laidOut - applied
        probe?.layout += done - laidOut
        #endif
        lastApply = laidOut - applied
        lastLayout = done - laidOut
        lastRecords = count
    }

    /// Count a record for the step mode's transcript (test builds only).
    private func counted(_ op: boink_op) {
        #if BOINK_TEST
        if Probe.counting { probe?.count(op.code) }
        #endif
    }

    /// Apply the record at `k`; returns the index of the next one.
    private func record(_ ops: UnsafeBufferPointer<boink_op>, _ k: Int, _ strings: UnsafeBufferPointer<UInt8>) -> Int {
        let op = ops[k]
        counted(op)
        func s1() -> String { Host.string(strings, op.s1_off, op.s1_len) }
        func s2() -> String { Host.string(strings, op.s2_off, op.s2_len) }
        switch op.code {
        case UInt32(BOINK_OP_TEMPLATE):
            return template(ops, k, strings)
        case UInt32(BOINK_OP_CLONE):
            clone(op)
        case UInt32(BOINK_OP_TEXT):
            let n = node(op.a)
            guard case .text = n.kind else { fatal("TEXT names node \(op.a), which is not a text node") }
            let value = s2()
            if n.text != value {
                n.text = value
                markText(n)
            }
        case UInt32(BOINK_OP_ATTR), UInt32(BOINK_OP_PROP):
            write(node(op.a), op.b, s1(), s2())
        case UInt32(BOINK_OP_BOOL):
            write(node(op.a), op.b, s1(), op.c != 0 ? "" : nil)
        case UInt32(BOINK_OP_STYLE):
            fatal("a STYLE record: the macOS schema has no style groups")
        case UInt32(BOINK_OP_SUB):
            subscribe(op.block, op.c, s1(), s2())
        case UInt32(BOINK_OP_UNSUB):
            if let i = titles.firstIndex(where: { $0.key == Host.sourceKey(op.block, op.c) }) {
                titles[i].alive = false
                titleGone = i
                #if BOINK_TEST
                fakeClock?.subs -= 1
                #endif
                break
            }
            if regions.removeValue(forKey: Host.sourceKey(op.block, op.c)) != nil {
                #if BOINK_TEST
                fakeClock?.subs -= 1
                #endif
                break
            }
            if removeFileSub(Host.sourceKey(op.block, op.c)) {
                #if BOINK_TEST
                fakeClock?.subs -= 1
                #endif
                break
            }
            if let i = clickSubs.firstIndex(of: Host.sourceKey(op.block, op.c)) {
                clickSubs.remove(at: i)
                #if BOINK_TEST
                fakeClock?.subs -= 1
                #endif
                break
            }
            if let i = reopenSubs.firstIndex(of: Host.sourceKey(op.block, op.c)) {
                reopenSubs.remove(at: i)
                #if BOINK_TEST
                fakeClock?.subs -= 1
                #endif
                break
            }
            if media.removeValue(forKey: Host.sourceKey(op.block, op.c)) != nil || storageSubs.removeValue(forKey: Host.sourceKey(op.block, op.c)) != nil {
                #if BOINK_TEST
                fakeClock?.subs -= 1
                #endif
                break
            }
            #if BOINK_TEST
            if let clock = fakeClock {
                clock.subs -= 1
                clock.removeEvery(op.block, op.c)
                break
            }
            #endif
            sources.removeValue(forKey: Host.sourceKey(op.block, op.c))?.invalidate()
        case UInt32(BOINK_OP_MOVE):
            move(op.a, op.b, before: op.c)
        case UInt32(BOINK_OP_REMOVE):
            remove(op.a, op.b)
        case UInt32(BOINK_OP_INTRO):
            anim.intro(siblings(op.a, op.b), base: op.d)
        case UInt32(BOINK_OP_LEAVE):
            let going = siblings(op.b, op.c)
            for n in going { n.leaving = true }
            anim.leave(going, block: op.block)
        case UInt32(BOINK_OP_REVIVE):
            let back = siblings(op.a, op.b)
            for n in back { n.leaving = false }
            anim.revive(back, block: op.block)
        case UInt32(BOINK_OP_FLIP):
            anim.flip(before: node(op.a))
        case UInt32(BOINK_OP_LAZY):
            lazyRecord(op, s1())
        case UInt32(BOINK_OP_TIMER):
            startTimer(op.a, UInt64(op.b) | UInt64(op.c) << 32)
        case UInt32(BOINK_OP_TIMER_CANCEL):
            cancelTimer(op.a)
        case UInt32(BOINK_OP_PROTO), UInt32(BOINK_OP_ATTRDEF), UInt32(BOINK_OP_HANDLER), UInt32(BOINK_OP_SLOT):
            fatal("record \(op.code) outside a TEMPLATE")
        default:
            fatal("record \(op.code) is not one this host knows")
        }
        return k + 1
    }

    // MARK: Templates

    /// A TEMPLATE record at `k` and the PROTO (each with its ATTRDEF records), HANDLER
    /// and SLOT records after it; returns the index after the last.
    private func template(_ ops: UnsafeBufferPointer<boink_op>, _ k0: Int, _ strings: UnsafeBufferPointer<UInt8>) -> Int {
        let head = ops[k0]
        var k = k0 + 1
        func next(_ code: UInt32) -> boink_op {
            guard k < ops.count, ops[k].code == code else { fatal("TEMPLATE \(head.a): record \(code) expected at \(k)") }
            let op = ops[k]
            k += 1
            counted(op)
            return op
        }
        var protos: [Proto] = []
        protos.reserveCapacity(Int(head.b))
        for _ in 0..<Int(head.b) {
            let p = next(UInt32(BOINK_OP_PROTO))
            var defs: [AttrDef] = []
            for i in 0..<Int(p.c) {
                let d = next(UInt32(BOINK_OP_ATTRDEF))
                if d.b != UInt32(i) { fatal("TEMPLATE \(head.a): ATTRDEF \(d.b) out of order") }
                defs.append(AttrDef(code: d.a, name: Host.string(strings, d.s1_off, d.s1_len), value: Host.string(strings, d.s2_off, d.s2_len)))
            }
            let text = Host.string(strings, p.s1_off, p.s1_len)
            if p.b != noHandle, Int(p.b) >= protos.count { fatal("TEMPLATE \(head.a): proto \(protos.count) has parent \(p.b), which is not before it") }
            protos.append(Proto(kind: p.a, parent: p.b, name: p.a == UInt32(BOINK_PROTO_ELEMENT) ? Host.elementName(text) : text, defs: defs))
        }
        for _ in 0..<Int(head.c) {
            let h = next(UInt32(BOINK_OP_HANDLER))
            guard Int(h.a) < protos.count else { fatal("TEMPLATE \(head.a): a HANDLER on proto \(h.a) of \(protos.count)") }
            let event = Host.string(strings, h.s1_off, h.s1_len)
            protos[Int(h.a)].listeners[event] = Listener(handler: h.b, mode: h.c)
            // Pointer events (Pointer.swift): the monitor does nothing until a handler of one is mounted
            // (a button's own `click` needs no monitor), and a samples reader turns the coalescing off.
            if event != "click" || protos[Int(h.a)].name != Host.elementName("button") {
                if ["click", "auxclick", "contextmenu", "pointerdown", "pointerup", "pointermove", "pointercancel", "wheel"].contains(event) { pointers.used = true }
            }
            if h.c & 256 != 0 { NSEvent.isMouseCoalescingEnabled = false }
        }
        for _ in 0..<Int(head.d) {
            let slot = next(UInt32(BOINK_OP_SLOT))
            switch slot.b {
            case UInt32(BOINK_SLOT_EACH), UInt32(BOINK_SLOT_SHOW), UInt32(BOINK_SLOT_SWITCH), UInt32(BOINK_SLOT_EACH_SEL), UInt32(BOINK_SLOT_EACH_DEPS), UInt32(BOINK_SLOT_GATE), UInt32(BOINK_SLOT_LAZY), UInt32(BOINK_SLOT_DERIVE), UInt32(BOINK_SLOT_AWAIT):
                break
            default:
                fatal("TEMPLATE \(head.a): slot kind \(slot.b) is not one this host knows")
            }
            guard Int(slot.a) < protos.count else { fatal("TEMPLATE \(head.a): the slot's anchor \(slot.a) is not a proto of it") }
        }
        anim.parseStatics(protos)
        templates[head.a] = Template(protos: protos)
        return k
    }

    // MARK: Lazy lists

    /// LAZY: the lazy each of a `list` was refreshed (boink_engine.h). The list is the anchor's
    /// parent; its table has `len` rows, and the rows it mounts are places `start ..< end` and
    /// the pinned one. `text` is "START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE".
    private func lazyRecord(_ op: boink_op, _ text: String) {
        let numbers = text.split(separator: " ").compactMap { Int64($0) }
        guard numbers.count == 8 else { fatal("LAZY: \(text) is not eight numbers") }
        guard let list = node(op.c).parent else { fatal("LAZY: the anchor \(op.c) has no parent") }
        guard list.name == Host.elementName("list") || list.name == Host.tilesName else { fatal("LAZY: the each is not the only child of a list or tiles (it is in \(list.name ?? "a text"))") }
        func place(_ n: Int64) -> Int? { n == Int64(noHandle) ? nil : Int(n) }
        list.lazyEach = LazyList(
            block: op.block, slot: op.b, len: Int(op.d), start: Int(numbers[0]), end: Int(numbers[1]),
            pin: place(numbers[2]), shift: Int(numbers[3]), range: place(numbers[4]).map { UInt32($0) },
            initial: Int(numbers[5]), overscan: Int(numbers[6]), stripe: Int(numbers[7]))
        markChildren(list)
    }

    // MARK: Structure

    /// An element that takes files stops the app at its mount when the app has grants without
    /// `Grant.files`. `element` is the schema's name.
    func requireFilesGrant(_ element: String) {
        let refused = Array(element.utf8).withUnsafeBufferPointer { boink_engine_element_refused($0.baseAddress, $0.count) }
        if refused != 0 { fatal("<\(element)> needs Grant.files in the grants of the app") }
    }

    /// CLONE: the nodes `base ..< base + n` of the template's protos, with their static
    /// attributes and listeners; the top-level ones go before node `before` (or last in
    /// the root). No view yet (C1: `finishBatch`).
    private func clone(_ op: boink_op) {
        guard let t = templates[op.a] else { fatal("CLONE of template \(op.a) before its TEMPLATE") }
        if op.block == noBlock { fatal("C5: the CLONE at \(op.b) has no block handle") }
        var made: [Node] = []
        made.reserveCapacity(t.protos.count)
        for (i, p) in t.protos.enumerated() {
            let h = op.b + UInt32(i)
            if nodes[h] != nil { fatal("CLONE: node \(h) is in use") }
            let n: Node
            switch p.kind {
            case UInt32(BOINK_PROTO_ELEMENT):
                requireFilesGrant(String(p.name.dropFirst(3)))
                n = Node(.element(p.name))
                n.defs = p.defs
                n.attrs = p.statics
                n.listeners = p.listeners
                if n.attrs["data-boink-play"] != nil { anim.made(n) }
            case UInt32(BOINK_PROTO_TEXT), UInt32(BOINK_PROTO_HOLE_TEXT):
                n = Node(.text)
                n.text = p.name
            default:
                // An anchor (a slot, a derive or an await) or a subscription: no view.
                n = Node(.comment)
            }
            if n.name == Host.menuBarName { menusDirty = true }
            if n.name == Host.popoverName { addPopover(n) }
            if n.name == Host.toolbarName { addToolbar(n) }
            if n.name == Host.statusItemName { addStatusItem(n) }
            if n.name == Host.dockTileName { dockTile.add(n) }
            if n.name == Host.panesName { addPanes(n) }
            // The windows of one template element (one `{#each}`) share a tab group (Windows.swift).
            if n.name == Host.windowName { n.tabGroup = "boink-window-\(op.a)-\(i)" }
            n.id = h
            n.block = op.block
            nodes[h] = n
            made.append(n)
            #if BOINK_TEST
            if Probe.counting { probe?.add(n) }
            #endif
            if p.parent == noHandle {
                let before: Node? = op.c == noHandle ? nil : node(op.c)
                let into: Node
                if let before {
                    guard let bp = before.parent else { fatal("CLONE before node \(op.c), which has no parent") }
                    into = bp
                } else {
                    into = root
                }
                into.insert(n, before: before)
                (into.view as? ListBox)?.inserted(n, in: into)
                anim.swapped(into, insert: true)
                markChildren(into)
                fresh.append(n)
            } else {
                made[Int(p.parent)].append(n)
            }
        }
    }

    /// The sibling range `first ... last`: their parent and their indexes in it.
    private func siblingRange(_ first: UInt32, _ last: UInt32) -> (parent: Node, range: ClosedRange<Int>) {
        let a = node(first), b = node(last)
        guard let parent = a.parent, b.parent === parent,
              let i = parent.index(of: a),
              let j = a === b ? i : parent.index(of: b), i <= j
        else { fatal("nodes \(first) ... \(last) are not a sibling range") }
        return (parent, i...j)
    }

    /// The sibling range `first ... last`, in order.
    private func siblings(_ first: UInt32, _ last: UInt32) -> [Node] {
        let (parent, range) = siblingRange(first, last)
        return Array(parent.children[range])
    }

    /// MOVE: the range `first ... last` goes before node `before` (last in the root
    /// for none), one node at a time, so a list's table moves each row.
    private func move(_ first: UInt32, _ last: UInt32, before: UInt32) {
        let to: Node? = before == noHandle ? nil : node(before)
        let into: Node
        if let to {
            guard let p = to.parent else { fatal("MOVE before node \(before), which has no parent") }
            into = p
        } else {
            into = root
        }
        for n in siblings(first, last) {
            let from = n.parent
            into.insert(n, before: to)
            if let from, from !== into {
                (from.view as? ListBox)?.removed(n)
                markChildren(from)
                (into.view as? ListBox)?.inserted(n, in: into)
            } else {
                (into.view as? ListBox)?.moved(n, in: into)
            }
        }
        markChildren(into)
    }

    /// REMOVE: the range `first ... last` and every node under it, out of their parent
    /// in one step.
    private func remove(_ first: UInt32, _ last: UInt32) {
        let (parent, range) = siblingRange(first, last)
        let gone = Array(parent.children[range])
        // Before anything goes: the editor still has the text.
        keepLostTexts(under: gone)
        if let list = parent.view as? ListBox { for n in gone { list.removed(n) } }
        parent.removeChildren(range)
        for n in gone { forget(n) }
        anim.swapped(parent, insert: false)
        markChildren(parent)
    }

    // MARK: Values

    /// ATTR, PROP or BOOL: attribute `index` of node `n`. An equal value is skipped
    /// (C6); a node with no view keeps the value for when it gets one (C1, C2). A live
    /// value is written to its control only when it differs from the control's own
    /// (`applyAttr`, Views.swift).
    private func write(_ n: Node, _ index: UInt32, _ name: String, _ value: String?) {
        guard Int(index) < n.defs.count else { fatal("node \(n.id ?? noHandle) has no attribute \(index) (\(name))") }
        if n.attrs[name] == value { return }
        menusTouched(n)
        if n.view == nil || AnimPlayer.isSpec(name) {
            if let value { n.attrs[name] = value } else { n.attrs.removeValue(forKey: name) }
            columnTouched(n)  // Tables.swift: a column has no view; its list's header follows it
            rowSelectedTouched(n, name)  // Tables.swift: a row's views come when the table shows it
            return
        }
        setAttr(n, name, value)
    }

    /// The batch's end (C1): the views of the nodes its CLONE records made, with every
    /// value the batch wrote to them. A list's rows are left to the table, which makes a
    /// row's views when it first shows it (`realize`); so is a part inside a row that has
    /// no views yet. A part inside a block made in the same batch was made with it.
    private func finishBatch() {
        if titleGone != nil || titles.contains(where: { !$0.alive }) {
            titleGone = nil
            titles.removeAll { !$0.alive }
            showTitle(titles.last?.text ?? titleBase)
        }
        let tops = fresh
        fresh = []
        for top in tops {
            guard let id = top.id, nodes[id] === top, let parent = top.parent else { continue }
            mountModals(top)
            // A `hover` has no view: its child's stands in its place (Hover.swift). The implicit
            // `app` element holds windows as the root does (Windows.swift). Nor has a
            // `form-row`: its cells are its grid's (Layouts.swift).
            var owner = parent
            while owner.name == Host.hoverName || owner.name == Host.formRowName, let up = owner.parent { owner = up }
            // A new button or text of a dialog changes its alert.
            if owner.name == Host.dialogName { markChildren(parent); continue }
            if owner !== root && owner.name != Host.appName {
                guard let view = owner.view, !(view is ListBox || view is OutlineBox || view is TilesBox) else { continue }
            }
            build(top)
            markChildren(parent)
        }
        #if BOINK_TEST
        noteSearchFocus("the records and views")
        #endif
        syncWindows()
        #if BOINK_TEST
        noteSearchFocus("the windows")
        #endif
        syncPanes()
        #if BOINK_TEST
        noteSearchFocus("the panes")
        #endif
        syncToolbars()
        syncStatusItems()
        dockTile.sync()
        showEdited()
        presentLostTexts()
    }

    /// Make the views of `n` and the nodes under it that have none, each with its
    /// attributes in their ATTRDEF order. A list's rows are the table's (`realize`).
    func build(_ n: Node) {
        if Host.isMenuElement(n) || Host.isDialogPart(n) || Host.isToolbarPart(n) || n.name == Host.dockTileName { return }
        if n.view == nil, n.name != nil {
            makeView(n)
            relayout = true
            for d in n.defs where !AnimPlayer.isSpec(d.name) { if let value = n.attrs[d.name] { applyAttr(n, d.name, value) } }
            markChildren(n)
            // The table loads its rows from the node tree at the batch's end.
            (n.view as? ListBox)?.cleared()
        }
        // A list's or an outline's rows are the table's, tiles are the collection's (Tiles.swift),
        // and a menu button's items are its menu's.
        if n.view is ListBox || n.view is OutlineBox || n.view is TilesBox || n.name == Host.menuButtonName { return }
        for child in n.children { build(child) }
    }

    /// The outro of leaving block `block` ended (or it had none): `boink_engine_left`, one
    /// turn; its REMOVE takes the nodes. 0 (it revived or went with a block around it): nothing.
    func giveBack(_ block: UInt64) {
        anim.gone(block)
        turn(.timer) { boink_engine_left(block) }
    }

    // MARK: Timers and subscriptions

    /// TIMER: `boink_engine_timer(id, now)` after `ms`; a new timer with the id of a
    /// running one replaces it.
    private func startTimer(_ id: UInt32, _ ms: UInt64) {
        #if BOINK_TEST
        if let clock = fakeClock { clock.add(id, ms); return }
        #endif
        timers.removeValue(forKey: id)?.invalidate()
        let timer = Timer(timeInterval: Double(ms) / 1000, repeats: false) { [weak self] _ in self?.timerDue(id) }
        RunLoop.main.add(timer, forMode: .common)
        timers[id] = timer
    }

    private func cancelTimer(_ id: UInt32) {
        #if BOINK_TEST
        if let clock = fakeClock { clock.cancel(id); return }
        #endif
        timers.removeValue(forKey: id)?.invalidate()
    }

    /// A one-shot timer is due: one turn.
    func timerDue(_ id: UInt32) {
        timers.removeValue(forKey: id)
        if halted { return }
        turn(.timer) { boink_engine_timer(id, Host.nowMs()) }
        drain()
    }

    static func sourceKey(_ block: UInt64, _ index: UInt32) -> SourceKey { SourceKey(block: block, index: index) }

    /// SUB: start the host source of subscription `index` of `block`. `every` (the
    /// argument in ms) fires with the time in ms since the Unix epoch. In the step mode
    /// an `every` source runs on the fake clock, on `advance` (the Linux test host's rule).
    private func subscribe(_ block: UInt64, _ index: UInt32, _ kind: String, _ arg: String) {
        if kind == "media" {
            // `FEATURE\nVALUE...`: the schema checks the feature (prefers-color-scheme, or one of the
            // accessibility features of Host.mediaWord).
            let feature = String(arg.split(separator: "\n", maxSplits: 1).first ?? "")
            guard ["prefers-color-scheme", "prefers-reduced-motion", "prefers-contrast", "prefers-reduced-transparency", "inverted-colors"].contains(feature) else {
                fatal("media: the feature of \(arg) is not one this host knows")
            }
            media[Host.sourceKey(block, index)] = Host.MediaSub(feature: feature, told: "")
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == RegionFormats.subKind {
            regions[Host.sourceKey(block, index)] = ""
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "port" || kind == "range" {
            // The router's `boink.nav` (RT6): the engine adapter delivers its events after the
            // handler that sent the command (engine/nav.zig); the host has no source to start.
            // A lazy each's range handler (WN) is the same: the list fires it itself, with the
            // index its LAZY record gives (Lists.swift `report`).
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "paste" || kind == "open" {
            addFileSub(kind, Host.sourceKey(block, index))
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "notification" {
            // `<boink:notification>`: `drain` gives it the kept clicks (Notify.swift).
            clickSubs.append(Host.sourceKey(block, index))
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "window" {
            // `<boink:window event="reopen">`, the only event (the schema checks): App.swift
            // fires it (`reopen`).
            reopenSubs.append(Host.sourceKey(block, index))
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "title" {
            // `<boink:title>`: the window shows the last mounted title; with none, the title it had.
            if titles.isEmpty { titleBase = window.title }
            let entry = (key: Host.sourceKey(block, index), text: arg, alive: true)
            if let i = titleGone { titles[i] = entry } else { titles.append(entry) }
            titleGone = nil
            showTitle(titles.last { $0.alive }?.text ?? titleBase)
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "leave" {
            // `<boink:leave>` (RT11): the engine counts the mounted guards (engine/nav.zig); the
            // main window's edited dot (`showEdited`) and its close and Quit read the count
            // (Windows.swift). The host keeps no source for it.
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        if kind == "storage" {
            storageSubs[Host.sourceKey(block, index)] = arg
            #if BOINK_TEST
            fakeClock?.subs += 1
            #endif
            return
        }
        #if BOINK_TEST
        if let clock = fakeClock {
            // As the release path below: a kind this host does not run is a failure, not a
            // subscription that never fires (task nodes make no SUB record: the engine
            // adapter starts them).
            guard kind == "every" else { fatal("subscription \(kind) is not one this host knows") }
            clock.subs += 1
            if let ms = Int64(arg), ms > 0 { clock.addEvery(block, index, ms) }
            return
        }
        #endif
        let key = Host.sourceKey(block, index)
        switch kind {
        case "every":
            guard let ms = UInt32(arg), ms > 0 else { fatal("every: the period \(arg) is not a whole number of ms above 0") }
            let timer = Timer(timeInterval: Double(ms) / 1000, repeats: true) { [weak self] _ in self?.fire(block, index) }
            RunLoop.main.add(timer, forMode: .common)
            sources.removeValue(forKey: key)?.invalidate()
            sources[key] = timer
        default:
            fatal("subscription \(kind) is not one this host knows")
        }
    }

    /// A subscription source fires: one turn.
    func fire(_ block: UInt64, _ index: UInt32) {
        if halted || applying { return }
        let data = Array(String(Host.nowMs()).utf8)
        turn(.timer) { data.withUnsafeBufferPointer { boink_engine_fire(block, index, $0.baseAddress, $0.count) } }
        drain()
    }
}

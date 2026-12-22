// The host rules of the native stack with no container (docs/MOBILE_NAVIGATION_DESIGN.md 2.2: O1, O5, O7; D2): which screens are
// live, whose a gesture is and which events are dropped; and the dialog (GP4: A1 to A3): which one shows, where a Back goes, which
// events it drops. The end of a screen's exit (O6) is in Animator.swift. No UIKit here: the
// container drives it. The Kotlin twin is host/core Nav.kt; both run tests/mobile/nav/stack.cases.

public enum Screens {
    public static let stackTag = "stack"
    public static let screenTag = "screen"
    public static let tabsTag = "tabs"
    public static let tabTag = "tab"
    public static let selectedAttr = "selected"

    /// O1: the `screen` children of the `stack` that do not leave, in order: what the container shows, and nothing else.
    public static func live(_ m: Mirror) -> [Node] { stack(m, m.root).map { live(m, $0) } ?? [] }

    private static func live(_ m: Mirror, _ stack: Node) -> [Node] { m.kids(stack).filter { $0.tag == screenTag && !$0.leaving } }

    // The first stack of the tree that does not leave; with tabs (T1), the stack of the selected tab.
    private static func stack(_ m: Mirror, _ n: Node) -> Node? {
        if n.leaving { return nil }
        if n.tag == stackTag { return n }
        if n.tag == tabsTag { return selectedTab(m, n).flatMap { t in m.kids(t).first { $0.tag == stackTag && !$0.leaving } } }
        for k in m.kids(n) { if let s = stack(m, k) { return s } }
        return nil
    }

    private static func tabsNode(_ m: Mirror, _ n: Node) -> Node? {
        if n.leaving { return nil }
        if n.tag == tabsTag { return n }
        for k in m.kids(n) { if let t = tabsNode(m, k) { return t } }
        return nil
    }

    private static func selectedTab(_ m: Mirror, _ tabs: Node) -> Node? {
        m.kids(tabs).first { $0.tag == tabTag && $0.attr(selectedAttr) != nil }
    }

    /// NV11: the `tab` children of the `tabs` of the tree, in order; empty with no tabs.
    public static func tabs(_ m: Mirror) -> [Node] { tabsNode(m, m.root).map { m.kids($0).filter { $0.tag == tabTag } } ?? [] }

    /// NV11 (T1): the index of the selected tab (the attribute `selected`), or -1 with no tabs or none selected.
    public static func selected(_ m: Mirror) -> Int { tabs(m).firstIndex { $0.attr(selectedAttr) != nil } ?? -1 }

    /// O7: `node` is in a screen that is covered or leaves; the host drops its events.
    public static func blocked(_ m: Mirror, _ node: Node) -> Bool {
        var next: Node? = node
        while let n = next {
            if n.leaving { return true }
            let up = n.parent.flatMap { m.node($0) }
            if n.tag == screenTag, let s = up, s.tag == stackTag, live(m, s).last?.key != n.key { return true }
            // T2: a node in a tab that is not selected (its stack is not shown).
            if n.tag == tabTag, up?.tag == tabsTag, n.attr(selectedAttr) == nil { return true }
            next = up
        }
        return false
    }

    public static let dialogTag = "dialog"

    /// GP4 (A1): the `dialog` that shows: the last one of the tree that is not in a leaving block, a covered screen or a tab that is
    /// not selected (O7); nil with none. One dialog shows at a time, over all screens, sheets and covers.
    public static func dialog(_ m: Mirror) -> Node? { lastDialog(m, m.root) }

    private static func lastDialog(_ m: Mirror, _ n: Node) -> Node? {
        for k in m.kids(n).reversed() { if let d = lastDialog(m, k) { return d } }
        return n.tag == dialogTag && !blocked(m, n) ? n : nil
    }

    /// GP4 (A2): where a Back goes first (the Back of a bar, a swipe, the Back menu, the close of a sheet): the dialog that shows, as
    /// its `close`. Nil: no dialog shows, and the Back goes to the stack rules and the router (O5, M2, the guards).
    public static func backToDialog(_ m: Mirror) -> NodeKey? { dialog(m)?.key }

    /// GP4 (A3): O7, and while a dialog shows, each node that is not in it: the dialog is modal. The host drops its events.
    public static func dropped(_ m: Mirror, _ node: Node) -> Bool {
        if blocked(m, node) { return true }
        guard let d = dialog(m) else { return false }
        var next: Node? = node
        while let n = next {
            if n.key == d.key { return false }
            next = n.parent.flatMap { m.node($0) }
        }
        return true
    }

    /// O5: a Back gesture (or a press of the bar's Back) starts: the screen that it belongs to, or nil with nothing under the top.
    public static func gestureStart(_ m: Mirror) -> NodeKey? {
        let s = live(m)
        return s.count > 1 ? s.last?.key : nil
    }

    /// O5: the gesture that started on `screen` completed: true when the host must send the Back; false when another screen is on top now.
    public static func gestureEnd(_ m: Mirror, _ screen: NodeKey?) -> Bool { screen != nil && live(m).last?.key == screen }

    public static let presentAttr = "present"
    public static let push = "push"
    public static let modals = ["sheet", "half-sheet", "cover"]

    /// NV8: how the screen `n` opens: `push`, `sheet`, `half-sheet` or `cover` (attribute `present`; M5: the container reads it at the mount).
    public static func present(_ n: Node) -> String {
        if let p = n.attr(presentAttr), modals.contains(p) { return p }
        return push
    }

    /// M1: the live screens cut before each screen that opens as a sheet or a cover, except the first one. The first group is the
    /// stack; each next group is one sheet or cover, with its own stack.
    public static func groups(_ m: Mirror) -> [[Node]] { cut(live(m), present) }

    /// M1 on any list of screens: a new group starts at the first screen and at each screen whose `present` is not a push.
    public static func cut<T>(_ screens: [T], _ present: (T) -> String) -> [[T]] {
        var out: [[T]] = []
        for (i, s) in screens.enumerated() {
            if i == 0 || present(s) != push { out.append([]) }
            out[out.count - 1].append(s)
        }
        return out
    }

    /// M2, M3: the close of the modal `screen` (a drag down, the close of the host) goes back this many entries: from the screen to the
    /// top. 0 when the screen is not live (it left already), is the first one or is a push.
    public static func closeCount(_ m: Mirror, _ screen: NodeKey) -> Int {
        let s = live(m)
        guard let i = s.firstIndex(where: { $0.key == screen }), i > 0, present(s[i]) != push else { return 0 }
        return s.count - i
    }

    /// The text of the last mounted `<boink:title>` of the screen `n` (not in a nested `stack` or `list`), or "".
    public static func title(_ m: Mirror, _ n: Node) -> String {
        var out = ""
        func walk(_ p: Node) {
            for k in m.kids(p) {
                if k.kind == Wire.subNode, k.name == "title", !k.leaving, let t = m.subText(k.block, kind: "title") { out = t }
                if k.tag != stackTag && k.tag != "list" { walk(k) }
            }
        }
        walk(n)
        return out
    }

    /// The first `bar` of the screen `n` that does not leave (not in a nested `stack` or `list`), or nil.
    public static func bar(_ m: Mirror, _ n: Node) -> Node? {
        for k in m.kids(n) {
            if k.tag == "bar", !k.leaving { return k }
            if k.tag != stackTag && k.tag != "list", let b = bar(m, k) { return b }
        }
        return nil
    }

    /// D2: the live screens and the `entries` of the history must be the same number; the text of the log line when they are not.
    public static func disagreement(_ m: Mirror, entries: Int) -> String? {
        guard let s = stack(m, m.root) else { return nil }
        let n = live(m, s).count
        return n == entries ? nil : "stack: \(n) live screens, \(entries) history entries"
    }
}

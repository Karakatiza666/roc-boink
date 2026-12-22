// The host rules of the native stack with no container (docs/MOBILE_NAVIGATION_DESIGN.md 2.2: O1, O5, O7; D2): which screens are
// live, whose a gesture is and which events are dropped. The end of a screen's exit (O6) is in Animator.swift. No UIKit here: the
// container drives it. The Kotlin twin is host/core Nav.kt; both run tests/mobile/nav/stack.cases.

public enum Screens {
    public static let stackTag = "stack"
    public static let screenTag = "screen"

    /// O1: the `screen` children of the `stack` that do not leave, in order: what the container shows, and nothing else.
    public static func live(_ m: Mirror) -> [Node] { stack(m, m.root).map { live(m, $0) } ?? [] }

    private static func live(_ m: Mirror, _ stack: Node) -> [Node] { m.kids(stack).filter { $0.tag == screenTag && !$0.leaving } }

    // The first stack of the tree that does not leave (tabs, with a stack each, are a later row).
    private static func stack(_ m: Mirror, _ n: Node) -> Node? {
        if n.leaving { return nil }
        if n.tag == stackTag { return n }
        for k in m.kids(n) { if let s = stack(m, k) { return s } }
        return nil
    }

    /// O7: `node` is in a screen that is covered or leaves; the host drops its events.
    public static func blocked(_ m: Mirror, _ node: Node) -> Bool {
        var next: Node? = node
        while let n = next {
            if n.leaving { return true }
            let up = n.parent.flatMap { m.node($0) }
            if n.tag == screenTag, let s = up, s.tag == stackTag, live(m, s).last?.key != n.key { return true }
            next = up
        }
        return false
    }

    /// O5: a Back gesture (or a press of the bar's Back) starts: the screen that it belongs to, or nil with nothing under the top.
    public static func gestureStart(_ m: Mirror) -> NodeKey? {
        let s = live(m)
        return s.count > 1 ? s.last?.key : nil
    }

    /// O5: the gesture that started on `screen` completed: true when the host must send the Back; false when another screen is on top now.
    public static func gestureEnd(_ m: Mirror, _ screen: NodeKey?) -> Bool { screen != nil && live(m).last?.key == screen }

    /// D2: the live screens and the `entries` of the history must be the same number; the text of the log line when they are not.
    public static func disagreement(_ m: Mirror, entries: Int) -> String? {
        guard let s = stack(m, m.root) else { return nil }
        let n = live(m, s).count
        return n == entries ? nil : "stack: \(n) live screens, \(entries) history entries"
    }
}

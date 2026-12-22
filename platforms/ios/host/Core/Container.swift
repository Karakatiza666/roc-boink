// The rules of the UIKit container of the native stack (Render/Navigation.swift, docs/MOBILE_NAVIGATION_DESIGN.md 3.3, 4.6, 6.4) that
// need no UIKit: the kind of a change of the shown screens, the screens whose end the container reports, and when a screen has a bar.

/// A change of the screens of one group (the stack, or the stack of a sheet or a cover) from `old` to `new`.
public enum StackMove: Equatable {
    case none
    /// The first screens that the container shows: no transition.
    case first
    /// New screens on top: the push transition.
    case push
    /// Screens went from the top: the pop transition.
    case pop
    /// The same number of screens and a new top one (`Router.replace!`): no transition (6.4).
    case replace
    /// Any other change (a reset, a link): one change with the transition of the new top.
    case reset

    public static func of<K: Equatable>(_ old: [K], _ new: [K]) -> StackMove {
        if old == new { return .none }
        if old.isEmpty { return .first }
        if new.count > old.count, Array(new.prefix(old.count)) == old { return .push }
        if new.count < old.count, Array(old.prefix(new.count)) == new { return .pop }
        if new.count == old.count, let top = old.last, !new.contains(top), new.dropLast() == old.dropLast() { return .replace }
        return .reset
    }

    /// The container animates the change.
    public var animated: Bool { self == .push || self == .pop || self == .reset }
}

public enum Container {
    /// O6: the screens that the container showed and that are not in `wanted` now: after the transition, `screenEnded` for each, in
    /// the order of `shown`. A screen that is still wanted (in any group) does not end.
    public static func ended<K: Hashable>(shown: [K], wanted: [K]) -> [K] {
        let keep = Set(wanted)
        return shown.filter { !keep.contains($0) }
    }

    /// The bar of a screen (4.6, NV6): never with `hidden`; a cover's first screen always has it (its close is the way out); else
    /// only with a title, bar buttons or a screen under it in its group (the Back).
    public static func barShown(hidden: Bool, title: String, buttons: Int, index: Int, present: String) -> Bool {
        if hidden { return false }
        if index == 0 && present == "cover" { return true }
        return !title.isEmpty || buttons > 0 || index > 0
    }

    /// The first screen of a sheet or a cover has a close (an X) in place of the Back.
    public static func closes(index: Int, present: String) -> Bool { index == 0 && present != Screens.push }

    /// The long-press menu of the Back button pops to the screen at `index` of a group of `count` screens: this many entries back.
    /// 0 when the target is the top or is not in the group.
    public static func menuCount(index: Int, count: Int) -> Int { index >= 0 && index < count ? count - 1 - index : 0 }
}

// The rules of the UIKit container (Core/Container.swift), the cut of the screens into groups and the scheme URLs (Core/DeepLink.swift).
import Foundation

func navTests() {
    test("container: the kind of a change of the shown screens") {
        same(StackMove.of([Int](), []), .none, "nothing")
        same(StackMove.of([1, 2], [1, 2]), .none, "no change")
        same(StackMove.of([], [1]), .first, "the first screen")
        same(StackMove.of([1], [1, 2]), .push, "a push")
        same(StackMove.of([1], [1, 2, 3]), .push, "a push of two")
        same(StackMove.of([1, 2, 3], [1, 2]), .pop, "a pop")
        same(StackMove.of([1, 2, 3], [1]), .pop, "a pop of two")
        same(StackMove.of([1, 2], [1, 3]), .replace, "a replace")
        same(StackMove.of([1], [3]), .replace, "a replace of the first screen")
        same(StackMove.of([1, 2], [3, 2]), .reset, "a new screen under the top")
        same(StackMove.of([1, 2], [1, 3, 4]), .reset, "a replace and a push")
        same(StackMove.of([1, 2, 3], [1, 4]), .reset, "a reset to fewer screens")
        same(StackMove.of([1, 2], [2, 1]), .reset, "a new order")
        check(StackMove.push.animated && StackMove.pop.animated && StackMove.reset.animated, "push, pop and reset animate")
        check(!StackMove.replace.animated && !StackMove.first.animated && !StackMove.none.animated, "replace and the first screens do not animate")
    }

    test("container: the screens that end after a transition") {
        same(Container.ended(shown: [1, 2, 3], wanted: [1]), [2, 3], "a pop of two, in order")
        same(Container.ended(shown: [1, 2], wanted: [1, 2, 3]), [Int](), "a push ends nothing")
        same(Container.ended(shown: [1, 2], wanted: [2, 1]), [Int](), "a screen in another group is still wanted")
        same(Container.ended(shown: [1, 2], wanted: []), [1, 2], "all go")
    }

    test("container: the bar of a screen") {
        check(!Container.barShown(hidden: false, title: "", buttons: 0, index: 0, present: "push"), "a first screen with nothing has no bar")
        check(Container.barShown(hidden: false, title: "Home", buttons: 0, index: 0, present: "push"), "a title gives a bar")
        check(Container.barShown(hidden: false, title: "", buttons: 1, index: 0, present: "push"), "a bar button gives a bar")
        check(Container.barShown(hidden: false, title: "", buttons: 0, index: 1, present: "push"), "a screen with one under it has the Back")
        check(Container.barShown(hidden: false, title: "", buttons: 0, index: 0, present: "cover"), "a cover always has its bar")
        check(!Container.barShown(hidden: false, title: "", buttons: 0, index: 0, present: "sheet"), "a sheet with nothing has no bar")
        check(!Container.barShown(hidden: true, title: "Home", buttons: 2, index: 1, present: "push"), "hidden")
        check(!Container.barShown(hidden: true, title: "", buttons: 0, index: 0, present: "cover"), "hidden on a cover")
        check(Container.closes(index: 0, present: "sheet") && Container.closes(index: 0, present: "half-sheet") && Container.closes(index: 0, present: "cover"), "the first screen of a modal closes")
        check(!Container.closes(index: 1, present: "sheet") && !Container.closes(index: 0, present: "push"), "a push and a screen in a sheet have the Back")
        same(Container.menuCount(index: 0, count: 4), 3, "the menu to the first screen")
        same(Container.menuCount(index: 2, count: 4), 1, "the menu to the screen under the top")
        same(Container.menuCount(index: 3, count: 4), 0, "the top")
        same(Container.menuCount(index: -1, count: 4), 0, "not in the group")
        same(Container.menuCount(index: 4, count: 4), 0, "past the group")
    }

    test("container: the cut into groups on any list (M1)") {
        let cut = { (p: [String]) in Screens.cut(Array(p.enumerated()), { $0.element }).map { $0.map(\.offset) } }
        same(cut([]), [[Int]](), "no screen")
        same(cut(["sheet"]), [[0]], "the first screen is the stack, whatever its present")
        same(cut(["push", "push", "sheet", "push", "cover", "half-sheet"]), [[0, 1], [2, 3], [4], [5]], "a group at each modal")
    }

    test("deep link: the vectors of tests/deeplink/cases.tsv") {
        var count = 0
        for line in readText("tests/deeplink/cases.tsv").split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            // The last tab ends the input; a tab may be in the input.
            guard let tab = line.lastIndex(of: "\t") else { check(false, "no tab in \(line)"); continue }
            let input = line[line.startIndex..<tab].replacingOccurrences(of: "\\n", with: "\n")
            same(DeepLink.route(input) ?? "-", String(line[line.index(after: tab)...]), "route(\(input.debugDescription))")
            count += 1
        }
        check(count >= 25, "only \(count) vectors")
        check(DeepLink.route("") == nil, "the empty URL")
        check(DeepLink.route("notes://posts/" + String(repeating: "a", count: DeepLink.maxBytes)) == nil, "over 2048 bytes")
        let prefix = "notes://p/"
        same(DeepLink.route(prefix + String(repeating: "a", count: DeepLink.maxBytes - prefix.utf8.count)), "/p/" + String(repeating: "a", count: DeepLink.maxBytes - prefix.utf8.count), "2048 bytes")
        same(DeepLink.shown("a\u{1}b"), "a?b", "a control character in a log line")
    }
}

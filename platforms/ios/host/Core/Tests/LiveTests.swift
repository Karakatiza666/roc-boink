// The parts of the Core that the live app (host/Live, host/Render) reads: the title and the bar of a screen, the subscriptions, the play log.

extension Mirror {
    /// A node of `kind` (a subscription node, a text) with a name, for a test.
    func makeKindForTest(_ id: Int, kind: Int, name: String, block: UInt64, parent: Int) {
        t.generations += 1
        var n = Node(id: id, generation: t.generations, block: block, tmpl: Wire.none, base: id, kind: kind, name: name, defs: [])
        n.parent = parent
        t.nodes[id] = n
        t.nodes[parent]!.kids.append(id)
    }

    func subForTest(_ block: UInt64, _ index: Int, _ kind: String, _ text: String?) {
        t.subs[SubKey(block: block, index: index)] = text.map { (kind, $0) }
    }
}

private final class NoRunner: PlayRunner {
    func start(_ play: Play) {}
    func stop(_ id: Int) {}
    func queue(_ turn: LeftTurn) {}
    func after(_ ms: Double, _ fire: @escaping () -> Void) {}
    func flip(_ items: [Play]) {}
}

func liveTests() {
    test("live: the title and the bar of a screen") {
        let m = Mirror()
        m.makeForTest(1, block: 1, parent: 0, attrs: [], tag: "stack")
        m.makeForTest(2, block: 2, parent: 1, attrs: [], tag: "screen")
        m.makeForTest(3, block: 2, parent: 2, attrs: [], tag: "column")
        m.makeKindForTest(4, kind: Wire.subNode, name: "title", block: 3, parent: 3)
        m.subForTest(3, 1, "nav", "x")
        m.subForTest(3, 2, "title", "Notes")
        m.makeForTest(5, block: 2, parent: 3, attrs: [], tag: "bar")
        // A nested stack has its own title and bar.
        m.makeForTest(6, block: 2, parent: 2, attrs: [], tag: "stack")
        m.makeForTest(7, block: 4, parent: 6, attrs: [], tag: "bar")
        m.makeKindForTest(8, kind: Wire.subNode, name: "title", block: 5, parent: 6)
        m.subForTest(5, 0, "title", "Inner")
        same(Screens.title(m, m.node(2)!), "Notes", "title of the screen")
        same(Screens.bar(m, m.node(2)!)?.id, 5, "bar of the screen")
        same(m.subText(3, kind: "title"), "Notes", "subText")
        same(m.subText(3, kind: "port"), nil, "subText of no kind")
        check(m.hasSub(3, 1) && !m.hasSub(3, 3), "hasSub")
        m.subForTest(3, 2, "title", nil)
        same(Screens.title(m, m.node(2)!), "", "no title after the UNSUB")
        m.setLeaving([m.node(5)!.key], true)
        same(Screens.bar(m, m.node(2)!)?.id, nil, "a leaving bar is not the bar")
    }
    test("live: the phone commands") {
        same(PhoneCommand(url: "boink:share:a:b\nc"), .share("a:b\nc"), "share keeps the whole text")
        same(PhoneCommand(url: "boink:copy:"), .copy(""), "copy of an empty text")
        for (word, kind) in [("tap", PhoneCommand.Haptic.tap), ("success", .success), ("warning", .warning), ("error", .error)] {
            same(PhoneCommand(url: "boink:haptic:\(word)"), .haptic(kind), word)
        }
        for url in ["boink:haptic:buzz", "boink:share", "boink:quit:x", "https://example.com", "share:x"] {
            same(PhoneCommand(url: url), nil, url)
        }
        same(PhoneCommand.copy("secret").log, "phone: copy, 6 chars", "the log has no text")
        same(PhoneCommand.haptic(.tap).log, "phone: haptic tap", "the log of a haptic")
    }
    test("live: the app-state subscriptions") {
        let m = Mirror()
        m.subForTest(3, 1, "media", "app-state\nactive\nbackground")
        m.subForTest(3, 2, "media", "prefers-color-scheme\ndark\nlight")
        m.subForTest(2, 0, "title", "app-state\n")
        var state = AppStateSubs()
        func due(_ background: Bool) -> [String] { state.due(m, background: background).map { "\($0.block).\($0.sub)" } }
        same(due(false), ["3.1"], "told at mount")
        same(due(false), [], "not told twice")
        same(due(true), ["3.1"], "told the background")
        m.subForTest(2, 4, "media", "app-state\nactive\nbackground")
        same(due(true), ["2.4"], "a new one is told the state now")
        same(due(false), ["2.4", "3.1"], "both told, in order")
        m.subForTest(3, 1, "media", nil)
        same(due(false), [], "a gone one")
        m.subForTest(3, 1, "media", "app-state\nactive\nbackground")
        same(due(false), ["3.1"], "mounted again, told again")
    }
    test("live: the play log") {
        let m = Mirror()
        m.makeForTest(1, block: 1, parent: 0, attrs: [("data-boink-out", "fade")], tag: "column")
        let runner = NoRunner()
        for keeps in [true, false] {
            let a = Animator(mirror: m, runner: runner)
            a.keepsLog = keeps
            a.applied([.leave(block: 1, range: [m.node(1)!.key])], turn: 0)
            a.runTurn(LeftTurn(block: 1, token: 1))
            check(a.entries.isEmpty != keeps, "keepsLog \(keeps): \(a.entries.count) entries")
        }
    }
}

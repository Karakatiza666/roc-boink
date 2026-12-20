import XCTest

/// Each question of design section 7.3 as a test. A failed assertion is the answer "no".
class Cases: XCTestCase {
    class var arm: String { "" }
    override class var defaultTestSuite: XCTestSuite {
        self == Cases.self ? XCTestSuite(name: "Cases") : super.defaultTestSuite
    }

    let env = ProcessInfo.processInfo.environment
    var dir: String { env["PROBE_DIR"] ?? NSTemporaryDirectory() }
    var mutant: String { env["PROBE_MUTANT"] ?? "" }
    var pass: String { env["PROBE_PASS"] ?? "main" }
    var ios: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }
    var runtime: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }
    var app = XCUIApplication()
    var logPath = ""
    var runs = 0

    override func setUp() { continueAfterFailure = true }

    // MARK: helpers

    func launch(_ start: Int, _ more: [String: String] = [:]) {
        runs += 1
        let test = name.split(separator: " ").last.map { String($0.dropLast()) } ?? "test"
        logPath = "\(dir)/\(runtime)-\(type(of: self).arm)-\(pass)-\(test)-\(runs).log"
        app = XCUIApplication()
        app.launchEnvironment = ["PROBE_LOG": logPath, "PROBE_START": "\(start)", "PROBE_ARM": type(of: self).arm, "PROBE_MUTANT": mutant]
            .merging(more) { $1 }
        app.launch()
        XCTAssertTrue(app.buttons["c-state"].waitForExistence(timeout: 20))
        pause(0.5)
    }

    func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    func lines() -> [String] {
        ((try? String(contentsOfFile: logPath, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Runs one action, waits for the end, asks the app for its state, and gives the new log lines.
    @discardableResult func during(_ wait: Double = 1.6, _ action: () -> Void) -> [String] {
        let n = lines().count
        action()
        pause(wait)
        app.buttons["c-state"].tap()
        pause(0.2)
        return Array(lines().dropFirst(n))
    }

    func tap(_ command: String) { app.buttons["c-" + command].tap() }

    func drag(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, speed: CGFloat = 350, hold: Double = 0.4) {
        let w = app.windows.firstMatch
        let a = w.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0)).withOffset(CGVector(dx: 1, dy: 0))
        let b = w.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1))
        a.press(forDuration: 0.05, thenDragTo: b, withVelocity: XCUIGestureVelocity(rawValue: speed), thenHoldForDuration: hold)
    }
    /// A cancelled swipe is short and slow, and the finger rests before it lifts.
    func edge(complete: Bool = true) {
        if complete || mutant.contains("long") { drag(0, 0.45, 0.85, 0.45) } else { drag(0, 0.45, 0.22, 0.45, speed: 120, hold: 0.8) }
    }
    func content(complete: Bool = true) {
        if complete || mutant.contains("long") { drag(0.3, 0.45, 0.97, 0.45) } else { drag(0.3, 0.45, 0.52, 0.45, speed: 120, hold: 0.8) }
    }

    func has(_ l: [String], _ s: String) -> Int { l.filter { $0.contains(s) }.count }
    func at(_ l: [String], _ s: String) -> Int? { l.firstIndex { $0.contains(s) } }
    func time(_ l: [String], _ s: String) -> Int { at(l, s).flatMap { Int(l[$0].prefix(7)) } ?? -1 }

    /// The owner and the container have the same number of screens, and the top one is on the screen.
    func agrees(_ l: [String], top: Int) -> Bool {
        guard let s = l.last(where: { $0.contains(" state entries=") }) else { return false }
        let count = s.components(separatedBy: "count=").last?.split(separator: " ").first
        let uikit = s.components(separatedBy: "uikit=").last?.split(separator: " ").first
        let seen = app.staticTexts["body-\(top)"]
        return count != nil && count == uikit && seen.exists && seen.isHittable
    }
    func entries(_ l: [String]) -> String {
        l.last { $0.contains(" state entries=") }?.components(separatedBy: "entries=").last?.split(separator: " ").first.map(String.init) ?? "?"
    }

    func write(_ id: String, _ answer: String, _ text: String) {
        let row = [runtime, type(of: self).arm, pass, id, answer, text].joined(separator: "\t") + "\n"
        let path = dir + "/verdicts.tsv"
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        let f = FileHandle(forWritingAtPath: path)
        f?.seekToEndOfFile()
        f?.write(Data(row.utf8))
        try? f?.close()
    }
    func verdict(_ id: String, _ yes: Bool, _ l: [String]) {
        write(id, yes ? "yes" : "no", short(l))
        XCTAssertTrue(yes, "\(id): no")
        if !yes { shot(id) }
    }
    func note(_ id: String, _ l: [String]) { write(id, "note", short(l)) }
    func short(_ l: [String]) -> String {
        l.filter { !$0.contains("found recognizer") && !$0.contains("command state") }
            .map { String($0.drop { $0 == "0" }) }
            .filter { !$0.contains("touch down x=") || true }.joined(separator: " | ")
    }
    func shot(_ id: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = id
        a.lifetime = .keepAlways
        add(a)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(runtime)-\(type(of: self).arm)-\(pass)-\(id).png"))
    }

    /// The last sign that a screen is gone: "left" in the UIKit form, onDisappear in the SwiftUI form.
    func goneOnce(_ l: [String], _ id: Int) -> Bool {
        let word = type(of: self).arm == "uikit" ? "left id=\(id)" : "onDisappear id=\(id)"
        guard has(l, word) == 1, let i = at(l, word) else { return false }
        // The end of the transition is known to one frame, so 20 ms are allowed.
        let end = max(time(l, "T done"), 0)
        return time([l[i]], word) >= end - 20
    }

    // MARK: P1, P4

    func swipeCase(_ name: String, _ swipe: (Bool) -> Void) {
        launch(2)
        let c = during { swipe(false) }
        let began = has(c, "T start interactive=true") == 1
        verdict("P1.\(name).cancel", began && has(c, " set old") == 0 && has(c, "gesture pops") == 0 && entries(c) == "[1,2]" && agrees(c, top: 2), c)
        verdict("P4.\(name).cancel", has(c, "Disappear id=2") == 0 && has(c, "left id") == 0, c)
        launch(2)
        let d = during { swipe(true) }
        let word = type(of: self).arm == "uikit" ? "gesture pops" : " set old"
        verdict("P1.\(name).complete", has(d, word) == 1 && time(d, word) >= time(d, "touch up") && entries(d) == "[1]" && agrees(d, top: 1), d)
        verdict("P4.\(name).complete", goneOnce(d, 2), d)
    }
    func testP1Edge() { swipeCase("edge") { edge(complete: $0) } }
    func testP1Content() {
        guard ios >= 26 else {
            launch(2)
            note("P1.content", during { content() })
            return
        }
        swipeCase("content") { content(complete: $0) }
    }

    func testP4Buttons() {
        launch(4)
        let b = during { app.navigationBars.buttons.element(boundBy: 0).tap() }
        verdict("P4.back", goneOnce(b, 4) && entries(b) == "[1,2,3]" && agrees(b, top: 3), b)
        let p = during { tap("pop") }
        verdict("P4.code", goneOnce(p, 3) && agrees(p, top: 2), p)
        tap("push"); pause(1.2)
        let q = during { tap("pop2") }
        verdict("P4.pop2", goneOnce(q, 5) && has(q, "T start") == 1 && agrees(q, top: 1), q)
        note("P4.pop2.middle", q.filter { $0.contains("id=2") })
    }

    // MARK: P3

    func testP3Held() {
        launch(2)
        tap("hold"); pause(0.6)
        shot("held")
        let e = during { edge() }
        verdict("P3.edge", has(e, "T start") == 0 && has(e, " set old") == 0 && agrees(e, top: 2) && entries(e) == "[1,2]", e)
        let c = during { content() }
        verdict("P3.content", has(c, "T start") == 0 && has(c, " set old") == 0 && agrees(c, top: 2) && entries(c) == "[1,2]", c)
        let o = during {
            let own = app.buttons["own-back"]
            (own.exists ? own : app.navigationBars.buttons.element(boundBy: 0)).tap()
        }
        verdict("P3.button", has(o, "ask id=2") == 1 && has(o, "T start") == 0 && agrees(o, top: 2) && entries(o) == "[1,2]", o)
        tap("free"); pause(0.6)
        let f = during { edge() }
        verdict("P3.free", entries(f) == "[1]" && agrees(f, top: 1), f)
    }
    /// The state of the view lives on, so it is the same view.
    func keeps(_ id: String, _ l: [String], _ screen: Int) {
        verdict(id + ".keeps", has(l, "state freed id=\(screen)") == 0 && has(l, "state made id=\(screen)") == 0, l.filter { $0.contains("state made") || $0.contains("state freed") })
    }
    /// The guard turns on while the finger is down.
    func testP3HeldDuringGesture() { late("P3.late", [:]) }
    func testP3HeldDuringGestureCareful() { if type(of: self).arm == "swiftui" { late("P3.late.careful", ["PROBE_CAREFUL": "1"]) } }
    func late(_ id: String, _ more: [String: String]) {
        launch(2, ["PROBE_SCRIPT": "began:100:hold"].merging(more) { $1 })
        let l = during(2.2) { edge() }
        verdict(id, has(l, "ask id=2") == 1 && entries(l) == "[1,2]" && agrees(l, top: 2), l)
        keeps(id, l, 2)
        let m = during { edge() }
        verdict(id + ".next", entries(m) == "[1,2]" && has(m, "T start") == 0 && agrees(m, top: 2), m)
    }

    // MARK: P2

    func testP2Refuse() {
        for policy in type(of: self).arm == "uikit" ? ["refuse"] : ["refuse", "refuseTick"] {
            launch(2, ["PROBE_POLICY": policy])
            let l = during(2.2) { edge() }
            verdict("P2.\(policy).edge", has(l, "refused") == 1 && entries(l) == "[1,2]" && agrees(l, top: 2), l)
            shot("P2.\(policy).edge")
            keeps("P2.\(policy).edge", l, 2)
            let b = during(2.2) { if app.navigationBars.buttons.count > 0 { app.navigationBars.buttons.element(boundBy: 0).tap() } }
            verdict("P2.\(policy).back", has(b, "refused") == 1 && entries(b) == "[1,2]" && agrees(b, top: 2), b)
        }
    }
    func testP2Delay() {
        for ms in ["150", "900"] {
            launch(2, ["PROBE_POLICY": "delay:" + ms])
            let l = during(2.6) { edge() }
            verdict("P2.delay\(ms)", entries(l) == "[1]" && agrees(l, top: 1), l)
        }
    }

    // MARK: P5

    func testP5State() {
        launch(1)
        app.buttons["count-1"].tap(); app.buttons["count-1"].tap()
        let field = app.textFields["field-1"]
        field.tap()
        field.typeText("abc")
        let before = app.keyboards.count
        let a = during { tap("push") }
        let covered = app.keyboards.count
        note("P5.focus.push", a)
        let b = during { tap("pop") }
        note("P5.focus.pop", b + ["keyboards before=\(before) covered=\(covered) after=\(app.keyboards.count)"])
        verdict("P5.state", app.buttons["count-1"].label == "Count 2" && (field.value as? String) == "abc" && has(a + b, "state made id=1") == 0, b)
        launch(1)
        drag(0.5, 0.6, 0.5, 0.25); pause(1.0)
        let row = (2 ..< 60).first { app.staticTexts["row-1-\($0)"].isHittable } ?? 0
        let y = app.staticTexts["row-1-\(row)"].frame.minY
        tap("push"); pause(1.2)
        let c = during { tap("pop") }
        let z = app.staticTexts["row-1-\(row)"].exists ? app.staticTexts["row-1-\(row)"].frame.minY : -1
        verdict("P5.scroll", row > 0 && abs(y - z) < 1, c + ["row \(row) y before=\(y) after=\(z)"])
    }

    // MARK: P6

    func testP6During() {
        // name, start, script, swipe completes, entries at the end, top
        let cases: [(String, Int, String, Bool, String, Int)] = [
            ("push.complete", 2, "began:150:push", true, "[1,2,3]", 3),
            ("push.cancel", 2, "began:150:push", false, "[1,2,3]", 3),
            ("pop.complete", 3, "began:150:pop", true, "[1,2]", 2),
            ("pop.cancel", 3, "began:150:pop", false, "[1,2]", 2),
            ("repl.complete", 2, "began:150:repl", true, "[1,3]", 3),
            ("pushAfterSet", 2, "set:50:push", true, "[1,3]", 3),
        ]
        for (id, start, script, complete, want, top) in cases {
            for careful in type(of: self).arm == "swiftui" && top == 3 && script.hasPrefix("began") ? ["0", "1"] : ["0"] {
                launch(start, ["PROBE_SCRIPT": script, "PROBE_CAREFUL": careful])
                let l = during(2.6) { edge(complete: complete) }
                verdict("P6." + id + (careful == "1" ? ".careful" : ""), entries(l) == want && agrees(l, top: top), l)
            }
        }
    }
    func testP6Code() {
        for (id, script, command, want, top) in [
            ("pushDuringPop", "moving:100:push", "pop", "[1,3]", 3),
            ("popDuringPush", "moving:100:pop", "push", "[1,2]", 2),
            ("pushDuringPush", "moving:100:push", "push", "[1,2,3,4]", 4),
        ] {
            launch(2, ["PROBE_SCRIPT": script])
            let l = during(2.6) { tap(command) }
            verdict("P6." + id, entries(l) == want && agrees(l, top: top), l)
        }
    }

    // MARK: P7

    func testP7NoAnimation() {
        launch(1)
        func none(_ l: [String]) -> Bool { has(l, "animated=true") == 0 }
        let a = during { tap("pushNA") }
        verdict("P7.push", none(a) && agrees(a, top: 2), a)
        let r = during { tap("replNA") }
        verdict("P7.replace", none(r) && agrees(r, top: 3), r)
        let b = during { tap("popNA") }
        verdict("P7.pop", none(b) && goneOnce(b, 3) && agrees(b, top: 1), b)
        note("P7.animatedReplace", during { tap("repl") })
    }

    // MARK: the menu of the Back button

    /// Opens the menu: the finger goes away from the menu before it lifts, else it takes the item below it.
    func openMenu() -> XCUIElement {
        app.navigationBars.buttons.element(boundBy: 0).press(forDuration: 1.0, thenDragTo: app.buttons["c-state"])
        let item = app.buttons["Root"].firstMatch
        _ = item.waitForExistence(timeout: 4)
        pause(0.5)
        return item
    }
    func testMenu() {
        launch(3)
        let item = openMenu()
        shot("menu")
        write("M.opens", item.exists ? "yes" : "no", lines().suffix(6).joined(separator: " | "))
        let l = during { if item.exists { item.tap() } }
        verdict("M.pop3", entries(l) == "[]" && has(l, "T start") == 1 && goneOnce(l, 3) && agrees(l, top: 0), l)
        note("M.middle", l.filter { $0.contains("id=") })

        launch(3)
        tap("hold1"); pause(0.5)
        let item2 = openMenu()
        guard item2.exists else { write("M.heldBelow", "invalid", "the menu did not open"); XCTFail("M.heldBelow: invalid"); return }
        let g = during(2.6) { item2.tap() }
        verdict("M.heldBelow", has(g, "ask id=1") == 1 && entries(g) == "[1]" && agrees(g, top: 1), g)
        shot("M.heldBelow")
    }

    // MARK: zoom

    /// For each gesture: free, then held, each from a new start and after a real zoom push.
    func testZoom() {
        guard ios >= 18 else { return }
        func start(_ hold: Bool) {
            launch(1, ["PROBE_ZOOM": "1"])
            tap("push"); pause(1.5)
            if hold { tap("hold"); pause(0.6) }
        }
        start(false)
        let c = during { edge(complete: false) }
        verdict("Z.cancel", has(c, "T start interactive=true") == 1 && has(c, " set old") == 0 && has(c, "gesture pops") == 0 && entries(c) == "[1,2]" && agrees(c, top: 2), c)
        for (id, swipe) in [("edge", { self.edge() }), ("content", { self.content() }), ("down", { self.drag(0.5, 0.2, 0.5, 0.75) })] {
            start(false)
            let f = during(2.0) { swipe() }
            // Without a pop here, the "yes" of the held case proves nothing.
            write("Z.free." + id, entries(f) == "[1]" && agrees(f, top: 1) ? "pops" : "stays", short(f))
            start(true)
            let l = during(2.0) { swipe() }
            verdict("Z.held." + id, has(l, "T start") == 0 && has(l, " set old") == 0 && entries(l) == "[1,2]" && agrees(l, top: 2), l)
        }
    }

    // MARK: Reduce Motion, set by the script before the launch

    func testReduceMotion() {
        launch(2)
        note("R.launch", lines().filter { $0.contains("launch") })
        note("R.push", during { tap("push") })
        let p = during { tap("pop") }
        verdict("R.pop", goneOnce(p, 3) && agrees(p, top: 2), p)
        let e = during { edge() }
        verdict("R.edge", goneOnce(e, 2) && agrees(e, top: 1), e)
    }
}

final class SwiftUIProbe: Cases { override class var arm: String { "swiftui" } }
final class UIKitProbe: Cases { override class var arm: String { "uikit" } }

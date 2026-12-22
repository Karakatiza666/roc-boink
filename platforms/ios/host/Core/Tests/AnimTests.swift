// The parse through the shared Zig entry, `sample`, the caches and the log, against tests/mobile/anim/vectors.json.
import Foundation

private func close(_ got: Double, _ want: Double, _ tol: Double = 2e-5) -> Bool { abs(got - want) <= tol * max(1, abs(want)) }

func animTests() {
    // The places of a `play:` (docs/KEYFRAMES_DESIGN.md 2); nil is the own state. Same rows as AnimCasesTest.passesOfAPlay of the Kotlin core.
    test("anim: the passes of a play") {
        func places(_ text: String, _ delay: Double, _ ms: [Double]) -> [Int?] {
            guard case .play(let s) = Anim.parse("keyframes \(text) frames=0%25{opacity:0}") else { return [] }
            return ms.map { s.pass($0, delay: delay).map { Int(($0 * 1000).rounded()) } }
        }
        // The delay is once. A pass ends where the next one begins.
        same(places("duration=100 repeat=forever", 50, [0, 49, 50, 100, 150, 200]), [nil, nil, 0, 500, 0, 500], "forever with a delay")
        // A pass back counts one: two passes end where they began, and then the own state.
        same(places("duration=100 repeat=2 alternate=1", 0, [25, 125, 175, 199, 200]), [250, 750, 250, 10, nil], "two passes, alternate")
        same(places("duration=100 repeat=forever alternate=1", 0, [25, 125, 225, 1000125]), [250, 750, 250, 750], "forever, alternate")
        same(places("duration=100", 0, [0, 99, 100]), [0, 990, nil], "one pass")
        same(places("duration=100 repeat=3", 0, [200, 300]), [0, nil], "three passes")
        // No drift after a day.
        same(places("duration=800 repeat=forever", 0, [86400200]), [250], "a day")
    }

    let vectors = (try? J.parse(readText("tests/mobile/anim/vectors.json")))?.array ?? []
    check(vectors.count > 70, "vectors: \(vectors.count)")

    test("anim: each vector gives its floats, its reason or nothing through boink_anim_parse") {
        var played = 0
        for v in vectors where v["track"] == nil {
            let name = v["name"]!.string!
            let text = v["spec"]!.string!
            let os: AnimOS = v["os"]?.string == "ios" ? .ios : .android
            switch Anim.parse(text, os: os) {
            case .none: check(v["none"] != nil, "\(name): it has no part for this OS")
            case .bad(_, let why): same(why, v["bad"]?.string ?? "(it plays)", name)
            case .play(let s):
                played += 1
                guard let want = v["floats"]?.array else { check(false, "\(name): it plays"); continue }
                same(s.flags, Int(want[0].number!), "\(name): flags")
                same(s.durationMs, want[1].number!, "\(name): duration")
                same(s.delayMs, want[2].number!, "\(name): delay")
                same(s.staggerMs, want[3].number!, "\(name): stagger")
                same(s.frames.count, Int(want[9].number!), "\(name): frames")
                for (k, f) in s.frames.enumerated() {
                    check(close(f.t, want[10 + 9 * k].number!), "\(name): frame \(k) t")
                    for p in 0..<8 { check(close(f.v[p], want[11 + 9 * k + p].number!, 1e-6), "\(name): frame \(k) field \(p)") }
                }
            }
        }
        check(played > 50, "played: \(played)")
    }

    // `sample` twin: the frame cases of vectors.json, through the oracle curves.
    test("anim: sample gives the values of each vector at its times") {
        var rows = 0
        for v in vectors where v["at"] != nil && v["track"] == nil {
            let name = v["name"]!.string!
            guard case .play(let s) = Anim.parse(v["spec"]!.string!, os: v["os"]?.string == "ios" ? .ios : .android) else { continue }
            let out = v["side"]?.string == "out"
            for row in v["at"]!.array {
                let ms = row.array[0].number!
                let got = Oracle.valuesAt(s, out: out, ms)
                for (k, w) in row.array[1].array.enumerated() {
                    rows += 1
                    check(close(got[k], w.number!, 2e-4), "\(name) at \(ms) ms field \(k): got \(got[k]), want \(w.number!)")
                }
            }
        }
        check(rows > 500, "values compared: \(rows)")
    }

    test("anim: the track blend of the oracle gives the track vectors") {
        var n = 0
        for v in vectors {
            guard let t = v["track"] else { continue }
            let base = t["base"]!.number!
            for row in v["at"]!.array {
                let ms = row.array[0].number!
                var value = base
                for p in t["plays"]!.array {
                    let begin = p["begin"]!.number!
                    if ms < begin { continue }
                    let e = p["easing"]!.array
                    let timing: Timing
                    switch e[0].string! {
                    case "spring": timing = .spring(e[1].number!, e[2].number!, e[3].number!)
                    case "bezier": timing = .bezier(e[1].number!, e[2].number!, e[3].number!, e[4].number!)
                    default: timing = .bezier(0, 0, 1, 1)
                    }
                    value += (p["to"]!.number! - value) * Oracle.progress(timing, duration: p["duration"]!.number!, ms - begin - p["delay"]!.number!)
                }
                n += 1
                check(close(value, row.array[1].number!, 2e-5), "\(v["name"]!.string!) at \(ms): got \(value), want \(row.array[1].number!)")
            }
        }
        check(n > 30, "track rows: \(n)")
    }

    test("anim: sample interpolates between the right neighbours") {
        let f = [Frame(t: 0, v: [0, 0, 0, 0, 0, 1, 1, 0]), Frame(t: 0.25, v: [1, 10, 0, 0, 0, 1, 1, 0]), Frame(t: 0.5, v: [1, 10, 0, 0, 0, 1, 1, 0]), Frame(t: 1, v: [0, 50, 0, 0, 0, 1, 1, 90])]
        same(Anim.sample(f, prop: 0, pos: 0.125), 0.5, "first segment")
        same(Anim.sample(f, prop: 1, pos: 0.25), 10, "at a frame")
        same(Anim.sample(f, prop: 1, pos: 0.4), 10, "flat segment")
        same(Anim.sample(f, prop: 1, pos: 0.75), 30, "last segment")
        same(Anim.sample(f, prop: 7, pos: 1), 90, "end")
        same(Anim.sample(f, prop: 1, pos: 1.5), 90, "past the end the last segment goes on")
        same(Anim.sample(f, prop: 1, pos: -0.25), -10, "before the start the first segment goes on")
        same(Anim.sample([], prop: 0, pos: 0.5), 1, "no frames: the own state")
    }

    test("anim: the cache holds 256 texts, then it is emptied; a pose is never cached") {
        let c = SpecCache()
        let text = { (k: Int) in "keyframes duration=\(100 + k) delay=0 easing=linear frames=0%25{opacity:0}" }
        for k in 0..<256 { _ = c.directive(text(k)) }
        same(c.count, 256, "full cache")
        same(c.parses, 256, "parses")
        _ = c.directive(text(3))
        same(c.parses, 256, "an answer from the cache")
        _ = c.directive(text(300))
        same(c.count, 1, "emptied, then the new text")
        same(c.parses, 257, "parses after the reset")
        let pose = "pose duration=300 delay=0 easing=linear frames=100%25{opacity:0.5}"
        _ = c.pose(pose)
        _ = c.pose(pose)
        same(c.parses, 259, "a pose is parsed at each change")
        same(c.count, 1, "a pose is not in the cache")
    }

    test("anim: the log has one line for each text, at most 64 texts, 80 bytes shown, bytes outside ASCII as ?") {
        var seen: [String] = []
        let log = ReasonLog { seen.append($0) }
        let c = SpecCache(log: log)
        _ = c.directive("nonsense")
        _ = c.directive("nonsense")
        same(log.lines.count, 1, "a repeated text")
        same(log.lines[0], "anim: an unknown kind (keyframes, pose, os): nonsense", "line")
        _ = c.directive(String(repeating: "x", count: 200))
        same(log.lines[1].utf8.count, "anim: an unknown kind (keyframes, pose, os): ".utf8.count + 80, "80 bytes")
        _ = c.directive("caf\u{e9}\u{1}x")
        check(log.lines[2].hasSuffix(": caf???x"), "bytes outside ASCII: \(log.lines[2])")
        for k in 0..<100 { _ = c.directive("bad\(k)") }
        same(log.lines.count, ReasonLog.maxTexts, "the set of texts is full")
        same(seen.count, ReasonLog.maxTexts, "the sink")
        _ = c.directive("os android=keyframes%20frames=0%2525{opacity:0}")
        same(log.lines.count, ReasonLog.maxTexts, "a spec for the other OS is no log line")
    }

    test("anim: no part for this OS is no play and no log") {
        let log = ReasonLog()
        let c = SpecCache(os: .ios, log: log)
        same(c.directive("os android=keyframes%20frames=0%2525{opacity:0}"), .none, "result")
        same(log.lines.count, 0, "log")
    }
}

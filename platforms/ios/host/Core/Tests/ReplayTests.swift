// The recordings of tests/mobile/parity: the Swift mirror must give the state.jsonl of the Python reference, turn by turn.
import Foundation

/// The names of the recordings whose manifest lists the target `ios`.
func iosCases() -> [String] {
    let dir = "tests/mobile/parity"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
    return names.filter { name in
        guard let m = try? J.parse(readText("\(dir)/\(name)/manifest.json")) else { return false }
        return m["targets"]?.array.contains { $0.string == "ios" } ?? false
    }
}

struct Recording {
    let name: String
    let turns: [CorpusTurn]
    let states: [String]
    let dir: String
    init(_ name: String, dir: String = "tests/mobile/parity") throws {
        self.name = name
        self.dir = dir
        turns = try readTurns(readBytes("\(dir)/\(name)/turns.bin"))
        let path = "\(dir)/\(name)/state.jsonl"
        states = FileManager.default.fileExists(atPath: path) ? lines(readText(path)) : []
    }

    func batch(_ t: Int) throws -> Batch { try Batch(records: turns[t].records, arena: turns[t].arena) }
}

func replayTests() {
    let cases = iosCases()
    check(cases.count >= 6, "recordings that name ios: \(cases)")
    for name in cases {
        test("replay: \(name) gives state.jsonl") {
            let rec = try Recording(name)
            same(rec.turns.count, rec.states.count, "turns and state lines")
            let mirror = Mirror()
            var done = 0
            func upto(_ t: Int) throws {
                while done < t {
                    _ = try mirror.apply(try rec.batch(done), turn: done)
                    let got = mirror.state(done)
                    if Array(got.utf8) != Array(rec.states[done].utf8) {
                        check(false, "\(name) turn \(done) differs\n  swift: \(got)\n  want:  \(rec.states[done])")
                        done = Int.max / 2
                        return
                    }
                    done += 1
                }
            }
            // The engine calls of intents.txt change the mirror's tables before the turn they make.
            for line in lines(readText("tests/mobile/parity/\(name)/intents.txt")) {
                let w = intentWords(line)
                try upto(Int(w[0])!)
                if w[1] == "timer" { mirror.timerFired(Int(w[2])!) }
                if w[1] == "left", w.last == "1" { mirror.blockLeft(UInt64(w[2])!) }
            }
            try upto(rec.turns.count)
            same(done, rec.turns.count, "turns replayed")
        }
    }

    test("replay: a recycled handle gets a new generation") {
        let rec = try Recording("fade")
        let mirror = Mirror()
        var seen: [Int] = []
        for t in rec.turns.indices {
            _ = try mirror.apply(try rec.batch(t), turn: t)
            if let n = mirror.node(17), !seen.contains(n.generation) { seen.append(n.generation) }
        }
        check(seen.count >= 2, "generations of node 17: \(seen)")
    }

    test("replay: a wrong batch leaves the published tree as it was") {
        let rec = try Recording("counter")
        let mirror = Mirror()
        _ = try mirror.apply(try rec.batch(0), turn: 0)
        let before = mirror.state(0)
        // A record with an unknown code, after a valid TEXT-free prefix of the next turn.
        var bad = rec.turns[1].records
        bad.append(contentsOf: [UInt8](repeating: 0, count: Wire.recordSize))
        bad[bad.count - Wire.recordSize] = 99
        do {
            _ = try mirror.apply(try Batch(records: bad, arena: rec.turns[1].arena), turn: 1)
            check(false, "a record code 99 is accepted")
        } catch is WireError {}
        same(mirror.state(0), before, "state after a failed batch")
    }

    test("replay: a string that is not UTF-8 and a bad pad are wire errors") {
        let rec = try Recording("counter")
        let mirror = Mirror()
        var arena = rec.turns[0].arena
        if !arena.isEmpty { arena[0] = 0xFF }
        var failed = false
        do { _ = try mirror.apply(try Batch(records: rec.turns[0].records, arena: arena), turn: 0) } catch is WireError { failed = true }
        check(failed, "bad UTF-8 arena")
        var recs = rec.turns[0].records
        recs[36] = 1
        failed = false
        do { _ = try Mirror().apply(try Batch(records: recs, arena: rec.turns[0].arena), turn: 0) } catch is WireError { failed = true }
        check(failed, "pad word")
    }
}

/// Bare words and quoted values of an intent line (quotes kept).
func intentWords(_ line: String) -> [String] {
    let b = Array(line.utf8)
    var out: [String] = []
    var i = 0
    while i < b.count {
        if b[i] == 32 {
            i += 1
        } else if b[i] == 34 {
            var j = i + 1
            while b[j] != 34 { j += b[j] == 92 ? 2 : 1 }
            out.append(String(decoding: b[i...j], as: UTF8.self))
            i = j + 1
        } else {
            var j = i
            while j < b.count, b[j] != 32 { j += 1 }
            out.append(String(decoding: b[i..<j], as: UTF8.self))
            i = j
        }
    }
    return out
}


/// The lines `TURN MS` of a gaps file: the time before a recorded batch where the recording wants plays to overlap. Every other gap is 600 ms (design 9).
func gaps(_ path: String) -> [Int: Double] {
    guard FileManager.default.fileExists(atPath: path) else { return [:] }
    var out: [Int: Double] = [:]
    for w in lines(readText(path)).map(intentWords) where w.count == 2 { if let t = Int(w[0]), let ms = Double(w[1]) { out[t] = ms } }
    return out
}

func playTests() {
    for name in iosCases() {
        test("plays: \(name) gives plays.jsonl") {
            let s = try Session(name)
            s.run(gaps: gaps("tests/ios/\(name).gaps"))
            same(s.failure, nil, "\(name) session")
            same(s.next, s.rec.turns.count, "\(name): turns applied")
            same(s.runner.running.count, 0, "\(name): plays still running at the end")
            same(s.animator.guardLines.count, 0, "\(name): guard lines")
            same(s.animator.registry.runningCount, 0, "\(name): plays in the registry at the end")
            let path = "tests/mobile/parity/\(name)/plays.jsonl"
            if FileManager.default.fileExists(atPath: path) {
                let want = readText(path)
                check(Array(s.animator.playsJSONL.utf8) == Array(want.utf8), "\(name): plays.jsonl differs\n  swift:\n\(s.animator.playsJSONL)  file:\n\(want)")
            } else if name == "fade" || name == "motion" {
                if ProcessInfo.processInfo.environment["IOS_CORE_UPDATE"] != nil {
                    try s.animator.playsJSONL.write(toFile: path, atomically: true, encoding: .utf8)
                } else {
                    check(false, "no \(path)")
                }
            }
        }
    }

    // The synthetic recordings of the simulator (tests/ios/cases.py), here on the fake clock.
    let made = ".tmp/ios-core/cases"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: made)) ?? []).sorted()
    check(names.count >= 14, "the cases of tests/ios/cases.py: \(names)")
    for name in names {
        // With reduced motion an exit ends at once, so a recording of a revival is not possible.
        for reduced in name.hasPrefix("revive") || ["toggle", "own_rest"].contains(name) ? [false] : [false, true] {
            test("ios case: \(name)\(reduced ? " with reduced motion" : "") plays to its end") {
                let s = try Session(name, dir: made, reducedMotion: reduced)
                s.run(gaps: gaps("\(made)/\(name)/gaps"))
                same(s.failure, nil, "\(name) session")
                same(s.next, s.rec.turns.count, "\(name): turns applied")
                same(s.animator.guardLines.count, 0, "\(name): guard lines")
                same(s.animator.cache.log.lines, [], "\(name): log lines")
                same(s.animator.registry.runningCount, 0, "\(name): plays in the registry at the end")
                let plays = s.runner.started.filter { !$0.jump }.count
                check(reduced ? plays == (name == "reduced" ? 2 : 0) : plays > 0 || name == "move", "\(name): \(plays) plays")
                if name == "loop" {
                    // Two `play:`: the one with an end ends by itself, the forever one stops at the REMOVE of its node.
                    same(s.runner.started.filter { $0.layer == .play }.count, reduced ? 0 : 2, "loop: plays of play:")
                    same(s.runner.stopped.filter { $0 < 0 }, reduced ? [] : [-2], "loop: stopped plays of play:")
                    same(s.runner.running.count, 0, "loop: plays still running at the end")
                }
            }
        }
    }

    test("plays: no turn is queued inside a batch") {
        let m = Mirror()
        let r = FakeRunner()
        let a = Animator(mirror: m, runner: r, cache: SpecCache(os: .ios))
        r.animator = a
        m.makeForTest(1, block: 5, parent: 0, attrs: [])
        m.makeForTest(2, block: 6, parent: 0, attrs: [("data-boink-in", "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}")])
        a.applied([.leave(block: 5, range: m.siblingRange(1, 1)), .intro(block: 6, range: m.siblingRange(2, 2))], turn: 0)
        same(r.queuedAtStart, [0], "turns queued when the intro started")
        same(r.turns.count, 1, "the turn of the exit that waits for nothing is queued after the batch")
    }

    test("plays: a batch with several LEAVE records and several pages gives each block its turn, the oldest first") {
        let m = Mirror()
        let r = FakeRunner()
        let a = Animator(mirror: m, runner: r, cache: SpecCache(os: .ios))
        r.animator = a
        let out = "keyframes duration=200 delay=0 easing=linear frames=100%25{opacity:0}"
        for b in 1...3 {
            m.makeForTest(b * 10, block: UInt64(b), parent: 0, attrs: [("data-boink-out", b == 2 ? "screen" : out)])
        }
        a.applied((1...3).map { .leave(block: UInt64($0), range: m.siblingRange($0 * 10, $0 * 10)) }, turn: 0)
        // The `screen` exit ends at once (no container), the other two wait for their plays.
        same(r.turns.map { $0.block }, [2], "turns after the batch")
        for id in r.running.keys.sorted() { r.running[id] = nil; a.ended(id) }
        same(r.turns.map { $0.block }, [2, 1, 3], "turns after the plays")
        same(a.cache.log.lines.count, 0, "`screen` is no log line")
    }

    test("plays: the guard timer ends a play whose completion is lost, once, with one line, and the exit is given back") {
        let m = Mirror()
        let r = FakeRunner()
        let a = Animator(mirror: m, runner: r, cache: SpecCache(os: .ios))
        r.animator = a
        var lefts: [UInt64] = []
        a.onLeft = { lefts.append($0) }
        m.makeForTest(1, block: 5, parent: 0, attrs: [("data-boink-out", "keyframes duration=200 delay=0 easing=linear frames=100%25{opacity:0}")])
        r.lost = [1]
        a.applied([.leave(block: 5, range: m.siblingRange(1, 1))], turn: 0)
        r.advance(1199)
        r.drain()
        same(lefts, [], "left before the guard")
        r.advance(2)
        r.drain()
        same(lefts, [5], "left after the guard")
        same(a.guardLines.count, 1, "guard lines")
        a.ended(1, byGuard: true)
        same(a.guardLines.count, 1, "a play that ended has no second guard line")
    }
}

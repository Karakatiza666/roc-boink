// Plays a recording through the mirror and the animator on the fake runner, as the replay app does (design 9).
import Foundation

final class Session {
    let rec: Recording
    let mirror = Mirror()
    let runner = FakeRunner()
    let animator: Animator
    var next = 0
    /// Every applied turn's events, for the tests.
    var events: [[Event]] = []
    var failure: String?

    init(_ name: String, dir: String = "tests/mobile/parity", reducedMotion: Bool = false) throws {
        rec = try Recording(name, dir: dir)
        animator = Animator(mirror: mirror, runner: runner)
        runner.animator = animator
        animator.reducedMotion = reducedMotion
        animator.onLeft = { [unowned self] block in
            // The engine's `left` gives the next recorded batch.
            self.mirror.blockLeft(block)
            self.applyNext()
        }
    }

    /// Applies the next recorded batch and hands its records to the animator.
    func applyNext() {
        guard next < rec.turns.count else {
            failure = "no recorded turn \(next)"
            return
        }
        do {
            let ev = try mirror.apply(try rec.batch(next), turn: next)
            events.append(ev)
            animator.applied(ev, turn: next)
        } catch { failure = "turn \(next): \(error)" }
        next += 1
    }

    /// Runs the intents of the recording. `gaps` maps a turn to the time before its batch (default 600 ms).
    func run(gaps: [Int: Double] = [:]) {
        for line in lines(readText("\(rec.dir)/\(rec.name)/intents.txt")) {
            let w = intentWords(line)
            guard let t = Int(w[0]), w[1] != "step" else { continue }
            // A turn of the host's own (a system Back, a restore: NV4) has no intent line: apply it first.
            while next < t, failure == nil {
                runner.advance(gaps[next] ?? 600)
                runner.drain()
                applyNext()
            }
            if t != next { failure = "intents.txt: \(line): next turn is \(next)"; return }
            switch w[1] {
            case "left" where w.last == "1":
                // The registry gives the turn of its own, when the plays of the block ended.
                let block = UInt64(w[2])!
                if !waitForLeft(block) { failure = "no left of block \(block) in 3 s"; return }
            case "left":
                // `left late`: the registry must give no turn for a revived block.
                let lefts = { self.animator.entries.filter { if case .left = $0 { return true } else { return false } }.count }
                let before = lefts()
                runner.advance(3000)
                runner.drain()
                if lefts() != before { failure = "a left of the registry after a REVIVE (\(line))"; return }
                applyNext()
            default:
                runner.advance(gaps[t] ?? 600)
                runner.drain()
                if w[1] == "timer" { mirror.timerFired(Int(w[2])!) }
                applyNext()
            }
            if failure != nil { return }
        }
        runner.advance(3000)
        runner.drain()
    }

    private func waitForLeft(_ block: UInt64) -> Bool {
        var waited = 0.0
        let before = next
        while next == before, waited < 3000 {
            runner.advance(10)
            waited += 10
            runner.drain()
        }
        return next > before
    }
}

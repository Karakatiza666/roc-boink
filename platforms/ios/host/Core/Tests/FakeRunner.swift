// A fake player for the tests: a virtual clock, plays that end by themselves at their end time (or not), the guard timer, timers and a queue of turns.
import Foundation

final class FakeRunner: PlayRunner {
    struct Running {
        let play: Play
        let endsAt: Double
    }

    var now = 0.0
    var running: [Int: Running] = [:]
    var started: [Play] = []
    /// How many turns were queued when each play started (a turn must not be queued inside a batch).
    var queuedAtStart: [Int] = []
    var stopped: [Int] = []
    var turns: [LeftTurn] = []
    var flips: [[Play]] = []
    var timers: [(at: Double, seq: Int, fire: () -> Void)] = []
    private var seq = 0
    /// A play ends at its end time, as a completion does. The registry cases end plays by hand.
    var autoEnd = true
    /// The player sets the guard timer of each play (design 3.3).
    var guards = true
    /// Plays whose completion never comes (the guard timer must end them).
    var lost = Set<Int>()
    weak var animator: Animator?

    func start(_ play: Play) {
        started.append(play)
        queuedAtStart.append(turns.count)
        if play.jump { return }
        running[play.id] = Running(play: play, endsAt: now + play.endsAfterMs)
        // A `play:` has no guard timer: a forever one has no end.
        if guards && play.layer != .play {
            let id = play.id
            after(min(play.endsAfterMs + Animator.guardMs, Animator.guardMaxMs)) { [weak self] in self?.animator?.ended(id, byGuard: true) }
        }
    }

    func stop(_ id: Int) {
        stopped.append(id)
        running[id] = nil
    }

    func queue(_ turn: LeftTurn) { turns.append(turn) }

    func flip(_ items: [Play]) { flips.append(items) }

    func after(_ ms: Double, _ fire: @escaping () -> Void) {
        seq += 1
        timers.append((now + ms, seq, fire))
    }

    /// Moves the clock by `ms`: plays end and timers fire in time order. Queued turns are not run (see `drain`).
    func advance(_ ms: Double) {
        let end = now + ms
        while true {
            let nextPlay = autoEnd ? running.values.filter { !lost.contains($0.play.id) }.min { ($0.endsAt, $0.play.id) < ($1.endsAt, $1.play.id) } : nil
            let nextTimer = timers.min { ($0.at, $0.seq) < ($1.at, $1.seq) }
            let tp = nextPlay?.endsAt ?? .infinity
            let tt = nextTimer?.at ?? .infinity
            if min(tp, tt) > end { break }
            if tp <= tt, let p = nextPlay {
                now = max(now, p.endsAt)
                running[p.play.id] = nil
                animator?.ended(p.play.id)
            } else if let t = nextTimer {
                now = max(now, t.at)
                timers.removeAll { $0.seq == t.seq }
                t.fire()
            }
        }
        now = end
    }

    /// Runs the queued turns, in order (a turn may queue more).
    func drain() {
        while !turns.isEmpty {
            let t = turns.removeFirst()
            animator?.runTurn(t)
        }
    }
}

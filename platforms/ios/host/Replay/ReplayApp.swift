// The replay app (docs/MOBILE_ANIMATION_DESIGN.md 9): it plays recorded op streams of Boink apps with SwiftUI. There is no engine and no Roc in it.
// Arguments: --cases A,B (names of folders in cases/ of the bundle: turns.bin, intents.txt, and if there: state.jsonl, gaps),
// --motion system|reduced|full (default system). It writes Documents/trace/CASE.jsonl and CASE.plays.jsonl, prints DONE, and ends.
import SwiftUI
import UIKit

@main struct ReplayApp: App {
    @Environment(\.scenePhase) private var phase
    private let replay = Replay.shared

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .topLeading) {
                Color.white.ignoresSafeArea()
                if let page = replay.page { ScreenView(node: page) }
            }
            .environment(\.colorScheme, .light)
            .task { await replay.run() }
        }
        .onChange(of: phase) { _, now in
            if now == .background { replay.animator?.enterBackground() } else { replay.animator?.enterForeground() }
        }
    }
}

struct ReplayError: Error, CustomStringConvertible {
    let description: String
}

@MainActor @Observable final class Replay {
    static let shared = Replay()
    /// The node that the screen shows: the root of the tree, or a page of it.
    private(set) var page: NodeModel?
    @ObservationIgnored private(set) var animator: Animator?
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var started = false

    private static func argument(_ name: String) -> String? {
        let a = CommandLine.arguments
        return a.firstIndex(of: name).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
    }

    private static var reducedMotion: Bool {
        switch argument("--motion") {
        case "reduced": return true
        case "full": return false
        default: return UIAccessibility.isReduceMotionEnabled
        }
    }

    func run() async {
        if started { return }
        started = true
        let out = URL.documentsDirectory.appending(path: "trace")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // The first frames of a process are slow.
        await pause(1500)
        for name in (Replay.argument("--cases") ?? "fade").split(separator: ",").map(String.init) {
            print("CASE \(name)")
            fflush(stdout)
            var failure: String?
            do { try await play(name) } catch { failure = "\(error)" }
            let a = animator
            for line in a?.guardLines ?? [] { Trace.shared.add("guard", "\"line\":\"\(line)\"") }
            for line in a?.cache.log.lines ?? [] { print("LOG \(line)") }
            Trace.shared.add("done", "\"reduced\":\(Replay.reducedMotion),\"os\":\"\(UIDevice.current.systemVersion)\",\"failure\":" + (failure.map { J.write(.str($0)) } ?? "null"))
            print("CASE \(name) " + (failure ?? "played"))
            do {
                try Trace.shared.take().write(to: out.appending(path: "\(name).jsonl"), atomically: true, encoding: .utf8)
                try (a?.playsJSONL ?? "").write(to: out.appending(path: "\(name).plays.jsonl"), atomically: true, encoding: .utf8)
            } catch { print("CASE \(name) not written: \(error)") }
            page = nil
            animator = nil
            session = nil
            await pause(300)
        }
        print("DONE")
        fflush(stdout)
        exit(0)
    }

    private func pause(_ ms: Double) async { try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000)) }

    private func play(_ name: String) async throws {
        guard let dir = Bundle.main.resourceURL?.appending(path: "cases/\(name)"), let data = try? Data(contentsOf: dir.appending(path: "turns.bin")) else {
            throw ReplayError(description: "no recording \(name)")
        }
        func text(_ file: String) -> String? { try? String(contentsOf: dir.appending(path: file), encoding: .utf8) }
        let gaps = Gaps(text("gaps") ?? "")
        let s = Session(turns: try readTurns([UInt8](data)), states: text("state.jsonl")?.split(separator: "\n").map(String.init))
        session = s
        animator = s.animator
        s.animator.reducedMotion = Replay.reducedMotion
        s.onPage = { [weak self] root in if self?.page !== root, !gaps.remounted { self?.page = root } }
        let eyes = Task { [gaps] in
            let natives = Natives()
            while gaps.pixels || gaps.natives, !Task.isCancelled {
                if gaps.pixels { Pixels.log() }
                if gaps.natives { natives.log() }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
        defer { eyes.cancel() }
        for line in (text("intents.txt") ?? "").split(separator: "\n").map(String.init) {
            let w = line.split(separator: " ").map(String.init)
            guard w.count >= 2, let t = Int(w[0]), w[1] != "step" else { continue }
            // A turn of the host's own (a system Back, a tab tap: NV4, NV11) has no intent line: apply it first, as the Core test does.
            while s.next < t, s.failure == nil {
                print("CASE \(name) host turn \(s.next)")
                await pause(gaps.ms[s.next] ?? 600)
                s.applyNext()
            }
            if let f = s.failure { throw ReplayError(description: f) }
            if t != s.next { throw ReplayError(description: "\(line): the next turn is \(s.next)") }
            if gaps.remount == t {
                // The page goes and comes again, as in a navigation stack, and it is a node under the root.
                await pause(600)
                gaps.remounted = true
                let inner = page?.kids.first
                page = nil
                await pause(300)
                page = inner
                await pause(300)
            }
            switch w[1] {
            case "left" where w.last == "1":
                guard let block = UInt64(w[2]) else { throw ReplayError(description: line) }
                s.expected = block
                var waited = 0
                while s.next == t, s.failure == nil, waited < 3000 {
                    await pause(5)
                    waited += 5
                }
                if s.next == t { throw ReplayError(description: s.failure ?? "no left of block \(block) in 3 s") }
            case "left":
                // The registry must give no turn for the revived block.
                await pause(gaps.ms[t] ?? 1500)
                if s.failure == nil { s.applyNext() }
            default:
                await pause(gaps.ms[t] ?? 600)
                if w[1] == "timer", let id = Int(w[2]) { s.mirror.timerFired(id) }
                if s.failure == nil { s.applyNext() }
            }
            if let f = s.failure { throw ReplayError(description: f) }
        }
        if s.next != s.turns.count { throw ReplayError(description: "\(s.next) of \(s.turns.count) turns are applied") }
        // The last plays end.
        await pause(700)
        var waited = 0
        while s.animator.registry.runningCount > 0, waited < 11_000 {
            await pause(50)
            waited += 50
        }
        if s.animator.registry.runningCount > 0 { throw ReplayError(description: "plays that never end") }
    }
}

/// The file `gaps` of a case: `TURN MS` is the time before the batch of a turn (default 600 ms); `TURN remount` takes the view of the
/// screen away and gives it back before the turn; `pixels` logs what is drawn;
/// `natives` logs the UIKit views of `progress`.
final class Gaps {
    var ms: [Int: Double] = [:]
    var remount: Int?
    var remounted = false
    var pixels = false
    var natives = false

    init(_ text: String) {
        for line in text.split(separator: "\n") {
            let w = line.split(separator: " ")
            if w.first == "pixels" { pixels = true }
            if w.first == "natives" { natives = true }
            guard w.count == 2, let t = Int(w[0]) else { continue }
            if w[1] == "remount" { remount = t } else if let m = Double(w[1]) { ms[t] = m }
        }
    }
}

/// One recording on the mirror, the models and the animator.
@MainActor final class Session {
    let turns: [CorpusTurn]
    let states: [String]?
    let mirror = Mirror()
    let screen: Screen
    let player: Player
    let animator: Animator
    var onPage: (NodeModel) -> Void = { _ in }
    private(set) var next = 0
    private(set) var failure: String?
    /// The block whose `left` the recording has next.
    var expected: UInt64?

    init(turns: [CorpusTurn], states: [String]?) {
        self.turns = turns
        self.states = states
        let cache = SpecCache(os: .ios)
        screen = Screen(cache: cache)
        player = Player(screen: screen)
        animator = Animator(mirror: mirror, runner: player, cache: cache)
        player.animator = animator
        animator.onLeft = { [unowned self] block in
            MainActor.assumeIsolated {
                Trace.shared.add("left", "\"block\":\(block)")
                guard self.expected == block else {
                    self.failure = "left of block \(block), which the recording does not have here"
                    return
                }
                self.expected = nil
                self.mirror.blockLeft(block)
                self.applyNext()
            }
        }
    }

    /// Applies the next recorded batch: the mirror, then the models with no animation, then the plays.
    func applyNext() {
        guard next < turns.count else {
            failure = "no recorded turn \(next)"
            return
        }
        do {
            let events = try mirror.apply(try Batch(records: turns[next].records, arena: turns[next].arena), turn: next)
            if let states, next < states.count, mirror.state(next) != states[next] {
                failure = "turn \(next): the mirror is not the line of state.jsonl"
                return
            }
            Trace.shared.add("batch", "\"turn\":\(next)")
            onPage(screen.sync(mirror))
            for case .leave(let block, _) in events { Trace.shared.add("leave", "\"turn\":\(next),\"block\":\(block)") }
            for case .removed(let k) in events { Trace.shared.add("gone", "\"node\":\(k.id),\"gen\":\(k.generation)") }
            for case .revive(let block, _) in events { Trace.shared.add("revive", "\"turn\":\(next),\"block\":\(block)") }
            animator.applied(events, turn: next)
            player.commit()
        } catch {
            failure = "turn \(next): \(error)"
            return
        }
        next += 1
    }
}

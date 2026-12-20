import Observation
import SwiftUI

struct Entry: Hashable {
    let id: Int
    let parent: Int
    static let root = Entry(id: 0, parent: -1)
    var title: String { id == 0 ? "Root" : "Screen \(id)" }
}

/// The owner of the stack: it stands for the mirror that Boink writes. The container never edits it.
@Observable final class Owner {
    private(set) var entries: [Entry] = []
    private(set) var held: Set<Int> = []
    /// Changes when a pop was refused, for the policy that asks SwiftUI to read the path again.
    private(set) var tick = 0

    @ObservationIgnored private var made = 0
    @ObservationIgnored private var script: [(on: String, ms: Int, command: String)] = []
    @ObservationIgnored let policy = Log.env["PROBE_POLICY"] ?? "accept"
    @ObservationIgnored private let mutants = (Log.env["PROBE_MUTANT"] ?? "").split(separator: ",").map(String.init)
    /// The best that a SwiftUI host can do: each refusal makes SwiftUI read the path again, and a gesture
    /// counts only for the screen that was on top at its start. The start is read from UIKit.
    @ObservationIgnored let careful = Log.env["PROBE_CAREFUL"] == "1"
    @ObservationIgnored var gestureTop: Int?
    @ObservationIgnored let zoom = Log.env["PROBE_ZOOM"] == "1"

    init() {
        for _ in 0 ..< (Int(Log.env["PROBE_START"] ?? "0") ?? 0) { entries.append(make()) }
        script = (Log.env["PROBE_SCRIPT"] ?? "").split(separator: ";").compactMap {
            let p = $0.split(separator: ":").map(String.init)
            return p.count == 3 ? (p[0], Int(p[1]) ?? 0, p[2]) : nil
        }
        Watch.shared.owner = self
        Log.add("launch ios=\(UIDevice.current.systemVersion) policy=\(policy) mutants=\(mutants) zoom=\(zoom) reduceMotion=\(UIAccessibility.isReduceMotionEnabled) crossFade=\(UIAccessibility.prefersCrossFadeTransitions) entries=\(ids(entries))")
    }

    func ids(_ e: [Entry]) -> String { "[" + e.map { String($0.id) }.joined(separator: ",") + "]" }
    func mutant(_ name: String) -> Bool { mutants.contains(name) }
    func isHeld(_ e: Entry) -> Bool { !mutant("accept") && held.contains(e.id) }

    private func make() -> Entry {
        made += 1
        return Entry(id: made, parent: entries.last?.id ?? 0)
    }

    private func write(_ new: [Entry], _ why: String) {
        Log.add("owner \(ids(entries)) -> \(ids(new)) (\(why))")
        entries = new
        Watch.shared.kick()
    }

    /// The path setter of SwiftUI.
    func set(_ new: [Entry]) {
        Log.add("set old=\(ids(entries)) new=\(ids(new))")
        guard new != entries else { return }
        Watch.shared.kick()
        if careful, let top = gestureTop, top != entries.last?.id {
            Log.add("ignored, the gesture was of id=\(top)")
            tick += 1
            trigger("set")
            return
        }
        userPop(to: new)
        trigger("set")
    }

    /// The user wants to go back to `new`. A held screen stops the pop at that screen.
    func userPop(to new: [Entry]) {
        guard new.count < entries.count, !mutant("accept") else { write(new, "accept"); return }
        if let i = entries.lastIndex(where: { held.contains($0.id) }), i >= new.count {
            Log.add("ask id=\(entries[i].id)")
            if i + 1 < entries.count { write(Array(entries[...i]), "up to the held screen") } else if careful { tick += 1 }
            return
        }
        let parts = policy.split(separator: ":").map(String.init)
        switch parts[0] {
        case "refuse": Log.add("refused")
        case "refuseTick": Log.add("refused, tick"); tick += 1
        case "refuseLater":
            Log.add("refused, tick in the next turn")
            DispatchQueue.main.async { self.tick += 1 }
        case "delay":
            Log.add("delayed")
            let count = new.count
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(parts[1]) ?? 0)) {
                self.write(Array(self.entries.prefix(count)), "accept late")
            }
        default: write(new, "accept")
        }
    }

    func gestureBegan() {
        gestureTop = entries.last?.id
        trigger("began")
    }

    func ownBack(_ e: Entry) {
        Log.add("own back id=\(e.id)")
        userPop(to: Array(entries.dropLast()))
    }

    func trigger(_ name: String) {
        let now = script.filter { $0.on == name }
        script.removeAll { $0.on == name }
        for s in now {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(s.ms)) { self.run(s.command) }
        }
    }

    func run(_ command: String) {
        Log.add("command \(command)")
        var quiet = Transaction()
        quiet.disablesAnimations = !mutant("animate")
        switch command {
        case "push": write(entries + [make()], command)
        case "push2": let a = make(); let b = make(); write(entries + [a, Entry(id: b.id, parent: a.id)], command)
        case "pop": write(Array(entries.dropLast()), command)
        case "pop2": write(Array(entries.dropLast(2)), command)
        case "repl": write(entries.dropLast() + [make()], command)
        case "pushNA": withTransaction(quiet) { write(entries + [make()], command) }
        case "popNA": withTransaction(quiet) { write(Array(entries.dropLast()), command) }
        case "replNA": withTransaction(quiet) { write(entries.dropLast() + [make()], command) }
        case "hold": if let e = entries.last { held.insert(e.id) }
        case "hold1": if let e = entries.first { held.insert(e.id) }
        case "free": held = []
        case "state":
            Log.add("state entries=\(ids(entries)) count=\(entries.count + 1) uikit=\(Watch.shared.nav?.viewControllers.count ?? -1) [\(Watch.shared.stack)]")
        default: Log.add("unknown command")
        }
    }
}

// The animation specs of the mobile hosts (docs/MOBILE_ANIMATION_DESIGN.md 6.3, 7.3, 8): the parse through the shared Zig
// entry boink_anim_parse (no second parser), the caches, the log of specs that do not play, and `sample`.

/// The own state of a node: the value of a field that a frame does not set.
public enum Field: Int {
    case opacity = 0, dx, dy, mx, my, sx, sy, rotate

    public static let own: [Double] = [1, 0, 0, 0, 0, 1, 1, 0]
}

/// One frame of a spec: position t (0 to 1) and the eight fields of `Field`.
public struct Frame: Equatable, Sendable {
    public var t: Double
    public var v: [Double]
}

public enum Timing: Equatable, Sendable {
    /// The cubic Bezier x1, y1, x2, y2 (linear is 0, 0, 1, 1).
    case bezier(Double, Double, Double, Double)
    /// Mass, stiffness, damping.
    case spring(Double, Double, Double)
}

/// The result of `boink_anim_parse` (header of hostlib/anim/boink_anim.h, section 7.3 of the design).
public struct AnimSpec: Equatable, Sendable {
    public static let flagAlways = 1, flagGlobal = 2, flagSpring = 4, flagPose = 8, flagAlternate = 16

    public var flags: Int
    /// A spring: its settle time.
    public var durationMs: Double
    public var delayMs: Double
    public var staggerMs: Double
    /// 0 is forever.
    public var repeatCount: Int
    public var timing: Timing
    public var frames: [Frame]

    public var always: Bool { flags & AnimSpec.flagAlways != 0 }
    public var global: Bool { flags & AnimSpec.flagGlobal != 0 }
    public var isSpring: Bool { flags & AnimSpec.flagSpring != 0 }
    public var isPose: Bool { flags & AnimSpec.flagPose != 0 }
    public var alternate: Bool { flags & AnimSpec.flagAlternate != 0 }
    /// A frame has a shift (`mx`, `my`): the FLIP delta of `animate:flip`. No other layer draws it.
    public var shifted: Bool { frames.contains { $0.v[3] != 0 || $0.v[4] != 0 } }

    /// Ms of all passes of a `play:`, without the delay: infinity for forever. A pass back counts as one pass.
    public var playLength: Double { repeatCount == 0 ? .infinity : durationMs * Double(repeatCount) }

    /// The place in the frames, 0 to 1 before the easing, `ms` after the start of a `play:` (docs/KEYFRAMES_DESIGN.md 2). Nil is the
    /// own state: in the delay, which is once before the first pass, and after the last pass. With `alternate` each second pass goes back.
    public func pass(_ ms: Double, delay: Double) -> Double? {
        let t = ms - delay
        if t < 0 || t >= playLength || durationMs <= 0 { return nil }
        let n = (t / durationMs).rounded(.down)
        let x = t / durationMs - n
        return alternate && n.truncatingRemainder(dividingBy: 2) == 1 ? 1 - x : x
    }

    /// A spec with no time and the own state: the text of a pose that is taken away.
    public static let instant = AnimSpec(flags: AnimSpec.flagPose, durationMs: 0, delayMs: 0, staggerMs: 0, repeatCount: 1, timing: .bezier(0, 0, 1, 1),
                                         frames: [Frame(t: 0, v: Field.own), Frame(t: 1, v: Field.own)])

    init(flags: Int, durationMs: Double, delayMs: Double, staggerMs: Double, repeatCount: Int, timing: Timing, frames: [Frame]) {
        self.flags = flags
        self.durationMs = durationMs
        self.delayMs = delayMs
        self.staggerMs = staggerMs
        self.repeatCount = repeatCount
        self.timing = timing
        self.frames = frames
    }

    /// The floats of `boink_anim_parse`: 10 and 9 for each frame.
    init?(floats f: [Float]) {
        guard f.count >= 10 else { return nil }
        let n = Int(f[9])
        guard n >= 2, f.count == 10 + 9 * n else { return nil }
        flags = Int(f[0])
        durationMs = Double(f[1])
        delayMs = Double(f[2])
        staggerMs = Double(f[3])
        repeatCount = Int(f[4])
        timing = flags & AnimSpec.flagSpring != 0 ? .spring(Double(f[5]), Double(f[6]), Double(f[7])) : .bezier(Double(f[5]), Double(f[6]), Double(f[7]), Double(f[8]))
        frames = (0..<n).map { k in Frame(t: Double(f[10 + 9 * k]), v: (1...8).map { Double(f[10 + 9 * k + $0]) }) }
    }
}

/// What a spec text gives for one OS.
public enum Parsed: Equatable {
    case play(AnimSpec)
    /// The spec has no part for this OS: the author's choice, no log.
    case none
    /// The spec does not play: the reason code and its fixed text.
    case bad(code: Int32, reason: String)
}

public enum AnimOS: UInt32 {
    case android = 0
    case ios = 1
}

public enum Anim {
    /// 10 + 9 * 66: a `cap` that holds every spec.
    public static let cap = 604

    /// The parse of `text`, with no cache.
    public static func parse(_ text: String, os: AnimOS = .ios) -> Parsed {
        var out = [Float](repeating: 0, count: cap)
        let bytes = Array(text.utf8)
        let r = bytes.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in boink_anim_parse(p.baseAddress, p.count, os.rawValue, o.baseAddress, UInt32(cap)) }
        }
        if r == 0 { return .none }
        if r < 0 { return .bad(code: r, reason: String(cString: boink_anim_reason(r))) }
        guard let spec = AnimSpec(floats: Array(out[0..<Int(r)])) else { return .bad(code: -30, reason: String(cString: boink_anim_reason(-30))) }
        return .play(spec)
    }

    /// The value of field `prop` (a `Field` raw value) at position `pos` of `frames`. The frames at 0 and 1 are always there
    /// (the parser adds them); past an end, the end segment is extrapolated. Linear between frames.
    public static func sample(_ frames: [Frame], prop: Int, pos: Double) -> Double {
        let n = frames.count
        if n < 2 { return frames.first?.v[prop] ?? Field.own[prop] }
        var k = 0
        while k + 2 < n && frames[k + 1].t <= pos { k += 1 }
        let a = frames[k], b = frames[k + 1]
        if b.t <= a.t { return pos < a.t ? a.v[prop] : b.v[prop] }
        return a.v[prop] + (b.v[prop] - a.v[prop]) * (pos - a.t) / (b.t - a.t)
    }

    /// Every field at position `pos`.
    public static func sampleAll(_ frames: [Frame], pos: Double) -> [Double] { (0..<8).map { sample(frames, prop: $0, pos: pos) } }
}

/// The log of specs that do not play (design 6.3, hole 3): one line for each text, from a set of at most 64 texts.
/// The text is shown as its first 80 bytes, each byte outside printable ASCII as `?`.
public final class ReasonLog {
    public static let maxTexts = 64
    public static let shown = 80

    public private(set) var lines: [String] = []
    private var seen = Set<[UInt8]>()
    private let sink: (String) -> Void

    public init(_ sink: @escaping (String) -> Void = { _ in }) { self.sink = sink }

    /// A line that is not about a text: each call logs it.
    public func say(_ line: String) {
        lines.append(line)
        sink(line)
    }

    /// Logs `reason` for `text` once. A text over the 64th is not logged.
    public func note(_ text: String, _ reason: String) {
        let key = Array(text.utf8)
        guard !seen.contains(key), seen.count < ReasonLog.maxTexts else { return }
        seen.insert(key)
        let shown = key.prefix(ReasonLog.shown).map { $0 >= 0x20 && $0 < 0x7f ? Character(Unicode.Scalar($0)) : "?" }
        let line = "anim: " + reason + ": " + String(shown)
        lines.append(line)
        sink(line)
    }
}

/// The parse of directive texts with the cache of design 6.3, hole 2: at most 256 entries, then the cache is emptied.
/// A `pose` text is parsed at each change and not cached. A text that does not play is logged once (`ReasonLog`).
public final class SpecCache {
    public static let limit = 256

    public let os: AnimOS
    public let log: ReasonLog
    private var entries: [[UInt8]: Parsed] = [:]
    /// The count of parses that the cache did not answer (tests read it).
    public private(set) var parses = 0

    public init(os: AnimOS = .ios, log: ReasonLog = ReasonLog()) {
        self.os = os
        self.log = log
    }

    public var count: Int { entries.count }

    /// The spec of a directive text (`in:`, `out:`, `transition:`, `animate:`, `play:`), cached.
    /// `moves`: the text is for `animate:`, where a shift is the move. `loops`: the text is for `play:`, which has passes.
    public func directive(_ text: String, moves: Bool = false, loops: Bool = false) -> Parsed { check(text, get(text, cache: true), moves, loops) }

    /// The spec of a `pose` text, not cached.
    public func pose(_ text: String) -> Parsed { check(text, get(text, cache: false), false, false) }

    /// The spec of a `play:` text, or nil with one log line when it has no passes (docs/KEYFRAMES_DESIGN.md 2).
    public func play(_ text: String) -> AnimSpec? {
        guard case .play(let s) = directive(text, loops: true) else { return nil }
        if s.durationMs <= 0 {
            log.note(text, "a play of 0 ms is not played")
        } else if s.isSpring && (s.repeatCount != 1 || s.alternate) {
            log.note(text, "a spring with repeat or alternate is not played")
        } else {
            return s
        }
        return nil
    }

    /// What the layer of the text does not play gives one log line (also for a cached text): passes are for `play:` (design 7.2: the
    /// spec plays once), a shift is the move of `animate:`.
    private func check(_ text: String, _ p: Parsed, _ moves: Bool, _ loops: Bool) -> Parsed {
        guard case .play(let s) = p else { return p }
        if !loops && (s.repeatCount != 1 || s.alternate) { log.note(text, "repeat and alternate are not played here") }
        if !moves && s.shifted { log.note(text, "a shift (mx, my) is only for animate:flip and is not played here") }
        return p
    }

    private func get(_ text: String, cache: Bool) -> Parsed {
        let key = Array(text.utf8)
        if cache, let p = entries[key] { return p }
        parses += 1
        let p = Anim.parse(text, os: os)
        if case .bad(_, let why) = p { log.note(text, why) }
        if cache {
            if entries.count >= SpecCache.limit { entries.removeAll() }
            entries[key] = p
        }
        return p
    }
}

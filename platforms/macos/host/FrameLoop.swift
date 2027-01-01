// The display link of the frame loop (`main.game`, core Frame; docs/design/gpu-game-design.md
// 4.8). The engine owns the loop (platforms/macos/engine/frame_loop.zig); this side runs one
// `boink_engine_frame_vsync` turn at each refresh while the engine says the loop runs, and
// tells it when the window is occluded or minimized. An arrival turn needs nothing here: it
// runs inside `boink_engine_work_done` (Workers.swift), on the main queue.

import AppKit
import BoinkEngine
import QuartzCore

/// The time of an arrival turn, on the clock of the display link's vsync turns.
@_cdecl("boink_host_frame_now")
public func boinkHostFrameNow() -> UInt64 {
    #if BOINK_TEST
    // A step run's `frame MS`, and 1 ms after it.
    if let now = FrameDriver.stepNow { return now + 1_000_000 }
    #endif
    return FrameDriver.nanoseconds(CACurrentMediaTime())
}

final class FrameDriver: NSObject {
    private weak var host: Host?
    private var link: CADisplayLink?
    private var watching = false
    private var visible = true
    #if BOINK_TEST
    /// The time of the last `frame` step; nil when the display link gives the time.
    static var stepNow: UInt64?
    /// The refreshes of the display link so far, and whether a `frame-link` step runs.
    private var refreshes = 0
    /// Of each of them: when its turn started, and how long the turn held the main thread, in seconds.
    private var turns: [(at: Double, took: Double)] = []
    private var forced = false
    #endif

    init(_ host: Host) {
        self.host = host
        super.init()
    }

    static func nanoseconds(_ seconds: Double) -> UInt64 { UInt64(max(0, seconds) * 1_000_000_000) }

    /// After each turn: start or stop the link as the engine says.
    func sync() {
        guard let host, !host.stopped else { return }
        let state = boink_engine_frame_state()
        if state & 1 == 0 { stop(); return }
        watch(host.window)
        host.devices.begin()
        var on = state & 2 != 0
        #if BOINK_TEST
        // A step run drives the loop with its `frame` steps, so that its transcript is stable.
        if driven && !forced { on = false }
        #else
        if driven { on = false }
        #endif
        if on, link == nil, let view = host.window.contentView {
            let link = view.displayLink(target: self, selector: #selector(fire(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if !on {
            stopLink()
        }
    }

    func stop() {
        stopLink()
        if watching { NotificationCenter.default.removeObserver(self) }
        watching = false
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    /// A window that is covered or minimized runs no turn; the next turn after it has a long gap.
    private func watch(_ window: NSWindow) {
        if watching { return }
        watching = true
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window)
        }
    }

    @objc private func windowChanged(_ note: Notification) {
        guard let window = host?.window else { return }
        let now = window.occlusionState.contains(.visible) && !window.isMiniaturized
        // A step run sets this with `frame-visible`.
        if driven || now == visible { return }
        visible = now
        boink_engine_frame_visible(now ? 1 : 0)
        sync()
    }

    @objc private func fire(_ link: CADisplayLink) {
        guard let host, !host.stopped, !halted, !host.applying, host.engineDepth == 0 else { return }
        #if BOINK_TEST
        refreshes += 1
        let began = CACurrentMediaTime()
        defer { turns.append((began, CACurrentMediaTime() - began)) }
        #endif
        host.devices.refresh()
        let now = FrameDriver.nanoseconds(CACurrentMediaTime())
        let present = FrameDriver.nanoseconds(link.targetTimestamp)
        let scale = Float(host.window.backingScaleFactor)
        host.turn(.timer) {
            boink_engine_frame_vsync(now, present, scale)
            return 1
        }
        host.drain()
    }

    #if BOINK_TEST
    /// `frame-link`: run the real link until `count` refreshes came.
    func awaitRefreshes(_ count: Int, seconds: Double) -> Bool {
        FrameDriver.stepNow = nil
        refreshes = 0
        turns = []
        forced = true
        sync()
        let deadline = Date().addingTimeInterval(seconds)
        while refreshes < count && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        forced = false
        sync()
        return refreshes >= count
    }

    /// `frame-times`: the turns of the last `awaitRefreshes`, without the first ten.
    func report() -> String {
        let run = turns.dropFirst(10)
        guard let first = run.first, let last = run.last, run.count > 2 else { return "\(turns.count) turns" }
        func spread(_ values: [Double]) -> String {
            let v = values.sorted()
            return [v[v.count / 2], v[v.count * 95 / 100], v[v.count - 1]].map { String(format: "%.1f", $0 * 1000) }.joined(separator: " ")
        }
        let gaps = zip(run.dropFirst(), run).map { $0.at - $1.at }
        return "\(turns.count) turns, \(String(format: "%.1f", Double(run.count - 1) / (last.at - first.at))) a second; ms (median, 95 %, most): between turns \(spread(gaps)), main thread \(spread(run.map(\.took)))"
    }
    #endif
}

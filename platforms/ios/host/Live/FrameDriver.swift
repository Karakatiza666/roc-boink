// The display link of the frame loop (`main.game`, core Frame; docs/design/gpu-game-design.md 4.8). The engine owns the loop
// (platforms/macos/engine/frame_loop.zig). This side runs one `boink_engine_frame_vsync` turn at each refresh while the engine says that
// the loop runs. The macOS twin is FrameLoop.swift.
import QuartzCore
import UIKit

/// The clock of the display link and of the touches.
@_cdecl("boink_host_frame_now")
public func boinkHostFrameNow() -> UInt64 { FrameDriver.nanoseconds(CACurrentMediaTime()) }

@MainActor final class FrameDriver: NSObject {
    private unowned let host: LiveHost
    private var link: CADisplayLink?
    /// The app is active. A paused app runs no frame.
    private var visible = true
    /// The refreshes that ran a turn so far (Probe.swift).
    private(set) var refreshes = 0
    /// Frames each second for the test of a slow display (the low power mode). 0 is the rate of the display.
    var slowRate: Float = 0 {
        didSet { if let link { rate(link) } }
    }

    init(_ host: LiveHost) {
        self.host = host
        super.init()
    }

    nonisolated static func nanoseconds(_ seconds: Double) -> UInt64 { UInt64(max(0, seconds) * 1_000_000_000) }

    /// `main.game` runs.
    var playing: Bool { boink_engine_frame_state() & 1 != 0 }

    /// After each turn, and when a surface or the app comes back: start or stop the link as the engine says.
    func sync() {
        let on = visible && host.halted == nil && boink_engine_frame_state() & 2 != 0
        if on, link == nil {
            let link = CADisplayLink(target: self, selector: #selector(fire(_:)))
            rate(link)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if !on {
            link?.invalidate()
            link = nil
        }
    }

    /// 60 Hz is the default of a link also on a display with 120 Hz (the Info.plist allows more). The low power mode gives 30.
    private func rate(_ link: CADisplayLink) {
        let most = slowRate > 0 ? slowRate : Float(UIScreen.main.maximumFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, most), maximum: most, preferred: most)
    }

    func visible(_ on: Bool) {
        if on == visible { return }
        visible = on
        if playing { boink_engine_frame_visible(on ? 1 : 0) }
        sync()
    }

    @objc private func fire(_ link: CADisplayLink) {
        guard !host.inTurn else { return }
        refreshes += 1
        host.devices.refresh()
        let now = FrameDriver.nanoseconds(CACurrentMediaTime())
        let present = FrameDriver.nanoseconds(link.targetTimestamp)
        let scale = Float(UIScreen.main.nativeScale)
        host.call("vsync") {
            boink_engine_frame_vsync(now, present, scale)
            return 1
        }
    }
}

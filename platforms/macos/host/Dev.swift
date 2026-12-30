// Dev mode (`boink dev` on a macOS app; docs/TEMPLATES_DESIGN.md 12.1): the engine adapter
// does the work (platforms/macos/engine/dev.zig: the kept model, the markup swap, the state
// file, SIGTERM). This side restores the window's frame, polls the engine every 50 ms and
// applies the batch of a swap, and on SIGTERM saves the frame and quits. Without dev mode
// (`boink_engine_dev_on` 0: a production build, or no BOINK_DEV_STATE) nothing here runs.

import AppKit
import BoinkEngine

extension Host {
    /// After `start`: when dev mode is on, the window takes the frame the last build saved
    /// (true; else the caller places it) and the poll starts.
    func devStart() -> Bool {
        guard boink_engine_dev_on() != 0 else { return false }
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self, !self.stopped else { timer.invalidate(); return }
            self.devPoll()
        }
        var n = 0
        let p = boink_engine_dev_place(&n)
        let parts = String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self)
            .split(separator: " ").compactMap { Double($0) }
        guard parts.count == 4 else { return false }
        window.setFrame(NSRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]), display: false)
        return true
    }

    /// One poll, between turns: a swap is a turn (its batch applied, then the queued events);
    /// SIGTERM saves the state with the window's frame and quits through the normal shutdown.
    func devPoll() {
        if halted || applying { return }
        switch boink_engine_dev_poll() {
        case 1:
            apply()
            drain()
        case 2:
            let f = window.frame
            let place = Array("\(Int(f.origin.x)) \(Int(f.origin.y)) \(Int(f.size.width)) \(Int(f.size.height))".utf8)
            place.withUnsafeBufferPointer { boink_engine_dev_save($0.baseAddress, $0.count) }
            // `boink dev` replaces the app: a recovery sheet or unfinished work must not hold
            // this quit.
            lostTexts = []
            quitWithoutWork = true
            NSApp.terminate(nil)
        default:
            break
        }
    }
}

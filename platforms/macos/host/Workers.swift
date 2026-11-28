// Workers (step M18): the engine runs pure Roc jobs on threads of its own
// (platforms/macos/engine/workers.zig). This side only brings an answer to the main thread:
// a worker thread calls `boink_host_work_wake`, and the main thread delivers every answer
// waiting with `boink_engine_work_done`, as a turn of the host (its batch is applied). Not
// taken from upstream: upstream's host/Workers.swift (1,166 lines) owns the pool, the
// worker instances and their heaps, which here are the engine's (deviations W1 to W7 in
// platforms/macos/UPSTREAM.md). A test build never gets the call: the spec step `await-work`
// delivers (test/Spec.swift), so a driven run is the same each time.

import AppKit
import BoinkEngine

/// A worker thread has an answer: deliver on the main thread, as a turn of its own. The
/// engine calls this at most once until the delivery.
@_cdecl("boink_host_work_wake")
public func boinkHostWorkWake() {
    DispatchQueue.main.async {
        guard let host = (NSApp.delegate as? AppDelegate)?.host else { return }
        host.turn(.event) {
            boink_engine_work_done()
            return 1
        }
    }
}

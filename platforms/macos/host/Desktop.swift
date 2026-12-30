// The desktop around the app (design 0010, `Io` kinds 45 and 180 to 182): open a URL or a file
// in its default app (core `Os.open!`), and the notifications (core `Notify`, Notify.swift).
// The engine calls this on the main thread, on the main stack. A test build's engine records
// the requests instead, and calls this only for a notification question that a spec holds open
// (`host-answer "notify-permission" "ask"`).

import AppKit
import BoinkEngine

#if BOINK_TEST
/// The calls whose question is open, oldest first (`host-event "notification-permission"`).
var heldQuestions: [UInt32] = []
#endif

/// Perform desktop request `kind` with `text`: the status of the answer (200 done, 6 failed, 3
/// an unknown kind), or 0 and the answer of call `id` later (`boink_engine_desktop_done`).
@_cdecl("boink_host_desktop")
public func boinkHostDesktop(_ id: UInt32, _ kind: UInt32, _ text: UnsafePointer<UInt8>?, _ len: Int) -> UInt32 {
    let target = String(decoding: UnsafeBufferPointer(start: text, count: text == nil ? 0 : len), as: UTF8.self)
    switch kind {
    case 45: return openTarget(target) ? 200 : 6
    case 180...182:
        #if BOINK_TEST
        heldQuestions.append(id)
        return 0
        #else
        return performNotification(id, kind, target)
        #endif
    default: return 3
    }
}

/// A text with a URL scheme is a URL; any other is a file path.
private func openTarget(_ target: String) -> Bool {
    if target.isEmpty { return false }
    if let url = URL(string: target), let scheme = url.scheme, scheme.count > 1 {
        return NSWorkspace.shared.open(url)
    }
    return NSWorkspace.shared.open(URL(fileURLWithPath: target))
}

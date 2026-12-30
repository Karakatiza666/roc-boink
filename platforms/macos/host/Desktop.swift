// The desktop around the app (design 0010, `Io` kind 45; core `Os.open!` from step SV3): open a
// URL or a file in its default app. The engine calls this on the main thread, on the main
// stack. A test build's engine records the request instead and never calls this.

import AppKit
import BoinkEngine

/// Perform desktop request `kind` with `text`: the status of the answer (200 done, 6 failed, 3
/// an unknown kind).
@_cdecl("boink_host_desktop")
public func boinkHostDesktop(_ kind: UInt32, _ text: UnsafePointer<UInt8>?, _ len: Int) -> UInt32 {
    let target = String(decoding: UnsafeBufferPointer(start: text, count: text == nil ? 0 : len), as: UTF8.self)
    switch kind {
    case 45: return openTarget(target) ? 200 : 6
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

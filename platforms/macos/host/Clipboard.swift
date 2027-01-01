// The clipboard of core Clipboard (kinds 40 and 41, `boink_host_clipboard` of boink_engine.h): the
// plain text of the general pasteboard. Every call answers at once. A test build has a pasteboard
// of its own, empty at the start as on the Linux test host, so a spec neither reads nor changes
// the user's clipboard.

import AppKit
import BoinkEngine

#if BOINK_TEST
private let pasteboard = NSPasteboard.withUniqueName()
#else
private let pasteboard = NSPasteboard.general
#endif

/// The reason of a write that the pasteboard refused (status 3).
private let writeRefused = "the clipboard: macOS did not take the text"

/// The bytes of the last answer: the engine reads them before the next call.
private var lastText = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 0)

/// `op` 0: read the text (200; 7 the pasteboard holds no text). 1: write `text` (200; 3 with the
/// reason when the pasteboard refused it).
@_cdecl("boink_host_clipboard")
public func boinkHostClipboard(_ id: UInt32, _ op: UInt32, _ text: UnsafePointer<UInt8>?, _ textLen: Int,
                               _ out: UnsafeMutablePointer<UnsafePointer<UInt8>?>?, _ outLen: UnsafeMutablePointer<Int>?) -> UInt32 {
    let status: UInt32
    var answer = ""
    if op == 1 {
        let written = String(decoding: UnsafeBufferPointer(start: text, count: text == nil ? 0 : textLen), as: UTF8.self)
        pasteboard.clearContents()
        if pasteboard.setString(written, forType: .string) {
            status = 200
        } else {
            (status, answer) = (3, writeRefused)
        }
    } else {
        answer = pasteboard.string(forType: .string) ?? ""
        status = answer.isEmpty ? 7 : 200
    }
    lastText.deallocate()
    let bytes = Array(answer.utf8)
    lastText = .allocate(capacity: bytes.count)
    _ = lastText.initialize(from: bytes)
    out?.pointee = lastText.baseAddress.map { UnsafePointer($0) }
    outLen?.pointee = bytes.count
    return status
}

// The clipboard of core Clipboard (kinds 40 and 41, `boink_host_clipboard` of boink_engine.h).
//
// Not on macOS yet: every call answers status 3 at once with the reason, so the engine links and an
// app gets `NotHere`. The NSPasteboard side is the step mac-services SV30, which replaces this file.

import BoinkEngine

/// The reason of status 3: static bytes, so they are still valid when the engine reads them.
private let clipboardNotHere: StaticString = "the clipboard: not on macOS yet"

@_cdecl("boink_host_clipboard")
public func boinkHostClipboard(_ id: UInt32, _ op: UInt32, _ text: UnsafePointer<UInt8>?, _ textLen: Int,
                               _ out: UnsafeMutablePointer<UnsafePointer<UInt8>?>?, _ outLen: UnsafeMutablePointer<Int>?) -> UInt32 {
    out?.pointee = clipboardNotHere.utf8Start
    outLen?.pointee = clipboardNotHere.utf8CodeUnitCount
    return 3
}

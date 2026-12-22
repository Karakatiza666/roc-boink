// The engine side of the live iOS app: the callbacks that boink_engine.h asks of the host (`boink_host_*`), and small helpers for its
// entries. The engine and the Roc app run only on the main thread; a callback that comes from inside an entry never calls an entry.
import Foundation
import UIKit

/// The bytes of a Swift text or array as the pointer and the length of an entry. An empty one points at a zero byte: no null pointer.
enum Bytes {
    private static let zero: UnsafeMutablePointer<UInt8> = {
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        p.initialize(to: 0)
        return p
    }()

    static func with<T>(_ bytes: [UInt8], _ body: (UnsafePointer<UInt8>, Int) -> T) -> T {
        if bytes.isEmpty { return body(zero, 0) }
        return bytes.withUnsafeBufferPointer { body($0.baseAddress!, $0.count) }
    }

    static func with<T>(_ text: String, _ body: (UnsafePointer<UInt8>, Int) -> T) -> T { with(Array(text.utf8), body) }

    /// A copy of `len` bytes at `p` (the engine's memory is valid only until its next entry).
    static func copy(_ p: UnsafePointer<UInt8>?, _ len: Int) -> [UInt8] {
        guard let p, len > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: p, count: len))
    }

    static func text(_ p: UnsafePointer<UInt8>?, _ len: Int) -> String { String(decoding: copy(p, len), as: UTF8.self) }
}

/// One line on standard error: the console of `simctl launch --console-pty`, which `boink dev` shows.
func logLine(_ line: String) {
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

/// The time in ms since the Unix epoch.
func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

// MARK: - Host callbacks (boink_engine.h)

/// An engine failure, a Roc crash, a Zig panic, or no memory: the app ends.
@_cdecl("boink_host_fatal")
public func boinkHostFatal(_ msg: UnsafePointer<UInt8>?, _ len: Int) -> Never {
    logLine("boink-ios: \(Bytes.text(msg, len))")
    exit(1)
}

/// A log line: level 0 `Host.log!`, 1 `dbg`, 2 a failed `expect` (the same words as the macOS host).
@_cdecl("boink_host_log")
public func boinkHostLog(_ level: UInt32, _ msg: UnsafePointer<UInt8>?, _ len: Int) {
    let tag = level == 0 ? "log" : (level == 1 ? "dbg" : "expect failed")
    autoreleasepool { logLine("\(tag): \(Bytes.text(msg, len))") }
}

@_cdecl("boink_host_now")
public func boinkHostNow() -> Int64 { nowMs() }

/// Request `id` (`Http.send!`): main thread, from a task's fiber. Live/Http.swift does the transfer.
@_cdecl("boink_host_http_start")
public func boinkHostHttpStart(_ id: UInt32, _ req: UnsafePointer<UInt8>?, _ reqLen: Int, _ body: UnsafePointer<UInt8>?, _ bodyLen: Int) {
    http.start(id: id, HttpRequest(text: Bytes.text(req, reqLen), body: Data(Bytes.copy(body, bodyLen))))
}

@_cdecl("boink_host_http_cancel")
public func boinkHostHttpCancel(_ id: UInt32) {
    http.cancel(id: id)
}

/// Worker answers wait (any thread): the main thread delivers them in a turn of their own.
@_cdecl("boink_host_work_wake")
public func boinkHostWorkWake() {
    DispatchQueue.main.async {
        MainActor.assumeIsolated { LiveHost.shared.call("work-done") { boink_engine_work_done(); return 1 } }
    }
}

/// A change of the local store (main thread, inside an entry): it goes to the defaults at once.
@_cdecl("boink_host_storage_write")
public func boinkHostStorageWrite(_ key: UnsafePointer<UInt8>?, _ keyLen: Int, _ value: UnsafePointer<UInt8>?, _ valueLen: Int, _ present: UInt32) {
    Storage.write(Bytes.text(key, keyLen), present != 0 ? Bytes.text(value, valueLen) : nil)
}

/// `Ctx.save_file!` and `Ctx.save_copy!`: the iOS host has no save panel. The save fails with status 6 in a turn of its own, as on Android.
@_cdecl("boink_host_save")
public func boinkHostSave(_ id: UInt32, _ name: UnsafePointer<UInt8>?, _ nameLen: Int, _ body: UnsafePointer<UInt8>?, _ bodyLen: Int,
                          _ path: UnsafePointer<UInt8>?, _ pathLen: Int) {
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            LiveHost.shared.call("save-done") {
                Bytes.with("boink: no save panel in the iOS host") { boink_engine_save_done(id, 6, $0, $1) }
                return 1
            }
        }
    }
}

/// The pointer capture of the desktop hosts: a touch screen has none.
@_cdecl("boink_host_pointer")
public func boinkHostPointer(_ what: UInt32, _ id: UInt64) {}

// MARK: - Storage

/// The app's local store: one dictionary of texts in the standard defaults, as the macOS host keeps it.
enum Storage {
    static let key = "boinkStorage"

    /// Gives the engine every entry, before `boink_engine_start`.
    static func load() {
        guard let stored = UserDefaults.standard.dictionary(forKey: key) else { return }
        for (k, v) in stored {
            guard let text = v as? String else { continue }
            Bytes.with(k) { kp, kn in Bytes.with(text) { vp, vn in boink_engine_storage_put(0, kp, kn, vp, vn) } }
        }
    }

    static func write(_ k: String, _ v: String?) {
        var stored = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if let v { stored[k] = v } else { stored.removeValue(forKey: k) }
        UserDefaults.standard.set(stored, forKey: key)
    }
}

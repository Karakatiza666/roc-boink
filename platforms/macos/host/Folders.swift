// The folder panel and the bookmarks of core `Files` (design 0010, `Io` kinds 190 and 195 to
// 197; `boink_host_folder` of boink_engine.h). The engine does the work in a folder; this side
// does only what needs AppKit and the security scope of the App Sandbox.
//
// A token of `remember!` is a UUID. Under it the app keeps the security-scoped bookmark of the
// file or folder and its path, in the dictionary `boinkBookmarks` of its defaults (the store's
// suite). A test build keeps them in memory: a spec's runs do not touch the defaults.

import AppKit
import BoinkEngine

private let bookmarksKey = "boinkBookmarks"

/// The bookmarks of a test build.
private var testBookmarks: [String: Any] = [:]

private var bookmarks: [String: Any] {
    get { storageKept ? storageDefaults.dictionary(forKey: bookmarksKey) ?? [:] : testBookmarks }
    set {
        if storageKept { storageDefaults.set(newValue, forKey: bookmarksKey) } else { testBookmarks = newValue }
    }
}

/// The bytes of the last answer given at once: the engine reads them before the next call.
private var lastAnswer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 0)

/// `op` 190: show a panel for a folder; 0, the answer comes later. 195: keep the bookmark of
/// the path `text` (200 and the token). 196: the path of the token `text` (200 and
/// `MOVED\tPATH`; 7 unknown, 4 gone). 197: drop the token.
@_cdecl("boink_host_folder")
public func boinkHostFolder(_ id: UInt32, _ op: UInt32, _ text: UnsafePointer<UInt8>?, _ textLen: Int,
                            _ out: UnsafeMutablePointer<UnsafePointer<UInt8>?>?, _ outLen: UnsafeMutablePointer<Int>?) -> UInt32 {
    let value = String(decoding: UnsafeBufferPointer(start: text, count: text == nil ? 0 : textLen), as: UTF8.self)
    let (status, answer): (UInt32, String)
    switch op {
    case 190:
        DispatchQueue.main.async {
            guard let host = (NSApp.delegate as? AppDelegate)?.host else { return }
            host.pickFolder(id)
        }
        return 0
    case 195: (status, answer) = remember(value)
    case 196: (status, answer) = recall(value)
    case 197:
        bookmarks[value] = nil
        (status, answer) = (200, "")
    default: (status, answer) = (3, "folders: an unknown request")
    }
    lastAnswer.deallocate()
    let bytes = Array(answer.utf8)
    lastAnswer = .allocate(capacity: bytes.count)
    _ = lastAnswer.initialize(from: bytes)
    out?.pointee = lastAnswer.baseAddress.map { UnsafePointer($0) }
    outLen?.pointee = bytes.count
    return status
}

private func bookmark(_ url: URL) throws -> [String: Any] {
    let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    return ["path": url.path, "data": data]
}

private func remember(_ path: String) -> (UInt32, String) {
    do {
        let token = UUID().uuidString
        bookmarks[token] = try bookmark(URL(fileURLWithPath: path))
        return (200, token)
    } catch {
        return (6, error.localizedDescription)
    }
}

private func recall(_ token: String) -> (UInt32, String) {
    guard let kept = bookmarks[token] as? [String: Any], let path = kept["path"] as? String,
          let data = kept["data"] as? Data else { return (7, "") }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                             bookmarkDataIsStale: &stale) else { return (4, "") }
    if url.startAccessingSecurityScopedResource() { scopedURLs.append(url) }
    let moved = url.path != path
    // A stale bookmark is made again, so the token keeps working.
    if stale || moved, let fresh = try? bookmark(url) { bookmarks[token] = fresh }
    return (200, "\(moved ? 1 : 0)\t\(url.path)")
}

extension Host {
    /// Ask for a folder, as a sheet on the window, and tell the engine: 200 and its path, or 7
    /// dismissed.
    func pickFolder(_ id: UInt32) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: frontWindow) { response in
            guard response == .OK, let url = panel.url else {
                self.folderDone(id, 7, "")
                return
            }
            if url.startAccessingSecurityScopedResource() { scopedURLs.append(url) }
            self.folderDone(id, 200, url.path)
        }
    }

    private func folderDone(_ id: UInt32, _ status: UInt16, _ text: String) {
        if halted { return }
        let t = Array(text.utf8)
        turn(.event) {
            t.withUnsafeBufferPointer { boink_engine_folder_done(id, status, $0.baseAddress, $0.count) }
            return 1
        }
    }
}

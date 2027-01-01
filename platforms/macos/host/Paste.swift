// `<boink:paste>` and `<boink:open>` (design 0010 3.5): a paste that no text field takes, and
// the files that Finder or the Dock opens with the app. A paste gives `text\nTEXT`, `too-large`
// or `files\n` and the payload of `Ctx.picked` (packages/core/Files.roc); an open gives the
// payload of `Ctx.picked`: the refused count, then an `ID\tSIZE\tMIME\tNAME` line for each file.

import AppKit
import BoinkEngine

/// A pasted text that is longer, in bytes of UTF-8, is `too-large`.
let maxPasteBytes = 1 << 20

/// The opened files that no `<boink:open>` heard yet: an open can start the app, before the
/// element is mounted. Each adds its file to the engine and gives its line (nil: refused).
private var keptOpens: [() -> String?] = []
/// More opened files than this wait are refused.
private let maxKeptOpens = 64
private var refusedOpens = 0

/// The payload of `Ctx.picked`; a nil line is a file that the engine refused.
func pickedPayload(_ lines: [String?], refused: Int = 0) -> String {
    let added = lines.compactMap { $0 }
    return (["\(refused + lines.count - added.count)"] + added).joined(separator: "\n")
}

/// Keep opened files for `<boink:open>` (main thread).
func keepOpened(_ files: [() -> String?]) {
    let room = maxKeptOpens - keptOpens.count
    keptOpens += files.prefix(room)
    refusedOpens += max(0, files.count - room)
}

/// Keep the regular files among the opened `urls`.
func keepOpenedURLs(_ urls: [URL]) {
    keepOpened(pickableFiles(urls, folder: false).map { file in { addPickedFile(file) } })
}

extension HostWindow {
    /// The Paste command, when no responder before the window took it: a focused text field or
    /// text area pastes by itself.
    @objc func paste(_ sender: Any?) {
        (NSApp.delegate as? AppDelegate)?.host?.paste(from: .general)
    }
}

extension Host {
    /// SUB of `paste` or `open`. `drain` gives a new `open` the kept files.
    func addFileSub(_ kind: String, _ key: SourceKey) {
        requireFilesGrant("boink:\(kind)")
        if kind == "paste" { pasteSubs.append(key) } else { openSubs.append(key) }
    }

    /// UNSUB: true when `key` was a `paste` or `open` subscription.
    func removeFileSub(_ key: SourceKey) -> Bool {
        if let i = pasteSubs.firstIndex(of: key) {
            pasteSubs.remove(at: i)
        } else if let i = openSubs.firstIndex(of: key) {
            openSubs.remove(at: i)
        } else {
            return false
        }
        return true
    }

    /// Give the pasteboard to the newest `<boink:paste>`.
    func paste(from pasteboard: NSPasteboard) {
        // Nothing listens: no handles, and the sound of a key that does nothing.
        guard !pasteSubs.isEmpty else { return NSSound.beep() }
        guard let data = pasteData(pasteboard) else { return }
        deliverPaste(data)
    }

    /// The event of the pasteboard: its files, else what its source put first of a text and a
    /// picture (the picture as a file); nil when it has none of them.
    private func pasteData(_ pasteboard: NSPasteboard) -> String? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) ?? []).compactMap { $0 as? URL }
        if !urls.isEmpty {
            let files = pickableFiles(urls, folder: false)
            return files.isEmpty ? nil : "files\n" + pickedPayload(files.map(addPickedFile))
        }
        guard let first = pasteboard.types?.first(where: { $0 == .string || $0 == .png || $0 == .tiff }) else { return nil }
        if first == .string {
            guard let text = pasteboard.string(forType: .string) else { return nil }
            return text.utf8.count > maxPasteBytes ? "too-large" : "text\n" + text
        }
        guard let url = writePastedPicture(pasteboard) else { return nil }
        return "files\n" + pickedPayload(pickableFiles([url], folder: false).map(addPickedFile))
    }

    /// The picture of the pasteboard as `Pasted picture.png` in a new temporary folder.
    private func writePastedPicture(_ pasteboard: NSPasteboard) -> URL? {
        let png = pasteboard.data(forType: .png)
            ?? pasteboard.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
        guard let png else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent("Pasted picture.png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: url)
        } catch {
            FileHandle.standardError.write(Data("[host] paste: cannot write the picture: \(error.localizedDescription)\n".utf8))
            return nil
        }
        return url
    }

    /// One turn for the newest `paste` subscription. One whose block is gone is dropped.
    func deliverPaste(_ data: String) {
        while let key = pasteSubs.last, !halted {
            if fireFileSub(key, data) { break }
            pasteSubs.removeAll { $0 == key }
        }
        drain()
    }

    /// Give the kept opened files to each `open` subscription, one turn each; with none mounted,
    /// keep them.
    func deliverOpens() {
        if halted || openSubs.isEmpty || (keptOpens.isEmpty && refusedOpens == 0) { return }
        let files = keptOpens, refused = refusedOpens
        keptOpens = []
        refusedOpens = 0
        let data = pickedPayload(files.map { $0() }, refused: refused)
        for key in openSubs where !halted && openSubs.contains(key) {
            if !fireFileSub(key, data) { openSubs.removeAll { $0 == key } }
        }
    }

    /// One turn of subscription `key` with `data`: false when its block is gone.
    private func fireFileSub(_ key: SourceKey, _ data: String) -> Bool {
        let bytes = Array(data.utf8)
        let ran = turn(.event) { bytes.withUnsafeBufferPointer { boink_engine_fire(key.block, key.index, $0.baseAddress, $0.count) } }
        return ran != 0
    }
}

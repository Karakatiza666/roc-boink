// Storage and picked files (steps M11 and M13; core `Ctx.load!`, `Ctx.read_file!` and
// the rest, `Io.call!` kinds 70 to 77 and 80 to 84, docs/gpu/DESIGN.md 5.3).
//
// The engine keeps the store and the table of picked files (platforms/macos/engine/store.zig)
// and answers the reads there. This side does only what needs AppKit or the defaults
// database:
// - Storage: the app's local store is the dictionary `boinkStorage` of its defaults (the
//   suite `BOINK_STORAGE_SUITE`, else the standard defaults). The key has no dot, so it is also
//   a KVO key path (ST9, `Host.observeValue`). `loadStorage` gives it to the
//   engine before the start; `boink_host_storage_write` writes each change back. A test build
//   never reads or writes the defaults: a spec seeds its own store (`local-storage`). A bytes
//   value (kinds 74 and 75) is the string of its standard padded base64, so the dictionary
//   holds strings only and `loadStorage` needs no case for it; kind 76 arrives as one
//   write per removed key.
// - Picking: `ui-file-button` opens an NSOpenPanel, `ui-drop-zone` takes dropped file URLs.
//   A button with `folder` picks one folder, added as a folder handle (mime `inode/directory`).
//   Each file is added to the engine by its path (`boink_engine_file_add`), and the element
//   gets one `files` event: the refused count, then `ID\tSIZE\tMIME\tNAME` lines (core
//   `Ctx.picked`). The host keeps access to each security-scoped URL it was given.
// - Saving: `boink_host_save` shows an NSSavePanel and writes the bytes; the end is
//   `boink_engine_save_done`, a turn of its own. For a copy of a picked file (a path) the panel
//   only gives the place: the engine copies on its IO pool.
//
// Changed from upstream host/Files.swift: no handle table of `Box(U64)` slots (a handle is a
// plain number the engine gives), no read queue here (the engine reads on its IO pool), saves
// answer the task (upstream's save has no result). No
// UniformTypeIdentifiers: the link inputs have no Swift overlay for it, so types are file
// extensions (`allowedFileTypes`, upstream's `mimeType` table).

import AppKit
import BoinkEngine

// MARK: - Storage

/// The defaults dictionary of the app's local store. A KVO key path is split at each dot, so
/// the key has none.
let storageKey = "boinkStorage"

/// The defaults of the local store, one instance for the process (the KVO observer is on it).
let storageDefaults: UserDefaults =
    ProcessInfo.processInfo.environment["BOINK_STORAGE_SUITE"].flatMap { UserDefaults(suiteName: $0) } ?? .standard

/// Whether the store is the defaults'. A test build keeps a spec's own store.
#if BOINK_TEST
let storageKept = false
#else
let storageKept = true
#endif

/// Give the engine the app's local store, before `boink_engine_start`.
func loadStorage() {
    guard storageKept, let stored = storageDefaults.dictionary(forKey: storageKey) else { return }
    for (key, value) in stored {
        guard let text = value as? String else { continue }
        let k = Array(key.utf8), v = Array(text.utf8)
        k.withUnsafeBufferPointer { kp in
            v.withUnsafeBufferPointer { vp in boink_engine_storage_put(0, kp.baseAddress, kp.count, vp.baseAddress, vp.count) }
        }
    }
}

/// A change of the local store (main thread): keep it in the defaults.
@_cdecl("boink_host_storage_write")
public func boinkHostStorageWrite(_ key: UnsafePointer<UInt8>?, _ keyLen: Int, _ value: UnsafePointer<UInt8>?, _ valueLen: Int, _ present: UInt32) {
    guard storageKept else { return }
    let k = String(decoding: UnsafeBufferPointer(start: key, count: key == nil ? 0 : keyLen), as: UTF8.self)
    let defaults = storageDefaults
    var stored = defaults.dictionary(forKey: storageKey) ?? [:]
    if present != 0 {
        stored[k] = String(decoding: UnsafeBufferPointer(start: value, count: value == nil ? 0 : valueLen), as: UTF8.self)
    } else {
        stored.removeValue(forKey: k)
    }
    defaults.set(stored, forKey: storageKey)
}

/// The dictionary as `boink_engine_storage_adopt` reads it: for each entry a u32 key length, the
/// key, a u32 value length and the value (native endian).
func packStorage(_ stored: [String: Any]) -> [UInt8] {
    var blob: [UInt8] = []
    func put(_ s: String) {
        let bytes = Array(s.utf8)
        withUnsafeBytes(of: UInt32(bytes.count)) { blob.append(contentsOf: $0) }
        blob.append(contentsOf: bytes)
    }
    for (key, value) in stored {
        guard let text = value as? String else { continue }
        put(key)
        put(text)
    }
    return blob
}

extension Host {
    /// ST9: the defaults changed (this process's own write, or another process's), between
    /// turns (`drain`, never inside an engine call). The engine takes the whole dictionary and
    /// names the keys whose value differs from its store: the own writes (the dictionary equals
    /// the store) name none, so only another process's change fires the `storage`
    /// subscriptions of its keys, one turn each, in key order.
    func reportStorage() {
        storageDirty = false
        let blob = packStorage(storageDefaults.dictionary(forKey: storageKey) ?? [:])
        let n = blob.withUnsafeBufferPointer { boink_engine_storage_adopt($0.baseAddress, $0.count) }
        var keys: [String] = []
        for i in 0..<n {
            var len = 0
            if let p = boink_engine_storage_changed(i, &len) {
                keys.append(String(decoding: UnsafeBufferPointer(start: p, count: len), as: UTF8.self))
            }
        }
        for key in keys {
            for source in storageSubs.keys.sorted() where !halted && storageSubs[source] == "0\t" + key {
                let block = source.block, index = source.index
                let ran = turn(.timer) { boink_engine_fire(block, index, nil, 0) }
                if ran == 0 { storageSubs.removeValue(forKey: source) }
            }
        }
    }
}

// MARK: - Saving

/// Save `id` (`Ctx.save_file!`, `Ctx.save_copy!`; main thread, from a task's fiber): the
/// save panel, as a sheet, after the current turn.
@_cdecl("boink_host_save")
public func boinkHostSave(_ id: UInt32, _ name: UnsafePointer<UInt8>?, _ nameLen: Int, _ body: UnsafePointer<UInt8>?, _ bodyLen: Int,
                          _ path: UnsafePointer<UInt8>?, _ pathLen: Int) {
    let suggested = String(decoding: UnsafeBufferPointer(start: name, count: name == nil ? 0 : nameLen), as: UTF8.self)
    // A path: a copy of a picked file, which the engine makes at the place the panel gives.
    let bytes = pathLen > 0 && path != nil ? nil : Data(UnsafeBufferPointer(start: body, count: body == nil ? 0 : bodyLen))
    DispatchQueue.main.async {
        guard let host = (NSApp.delegate as? AppDelegate)?.host else { return }
        host.save(id, suggested, bytes)
    }
}

extension Host {
    /// Ask where to save, write `bytes` there (nil: the engine copies), and tell the engine:
    /// 200 and the path, 7 dismissed, 6 failed and why.
    func save(_ id: UInt32, _ suggested: String, _ bytes: Data?) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggested
        panel.beginSheetModal(for: frontWindow) { response in
            guard response == .OK, let url = panel.url else {
                self.saveDone(id, 7, "")
                return
            }
            do {
                try bytes?.write(to: url, options: .atomic)
                self.saveDone(id, 200, url.path)
            } catch {
                self.saveDone(id, 6, error.localizedDescription)
            }
        }
    }

    func saveDone(_ id: UInt32, _ status: UInt16, _ text: String) {
        if halted { return }
        let t = Array(text.utf8)
        turn(.event) {
            t.withUnsafeBufferPointer { boink_engine_save_done(id, status, $0.baseAddress, $0.count) }
            return 1
        }
    }
}

// MARK: - Picking

/// Security-scoped URLs the host was given (an open panel, a drop): it keeps access to them
/// for the process, as the engine may read a picked file any time later.
var scopedURLs: [URL] = []

extension Host {
    /// `ui-file-button` (a push button that opens an open panel) or `ui-drop-zone` (a dashed
    /// outline that takes dropped files).
    func makeFileView(_ name: String) -> NSView {
        if name == "ui-file-button" {
            return NSButton(title: "", target: self, action: #selector(pickFiles(_:)))
        }
        let zone = DropZoneView()
        zone.host = self
        return zone
    }

    /// The extensions of a `types` attribute (comma-separated, lowercase); empty: any.
    static func fileTypes(_ types: String?) -> [String] {
        (types ?? "").split(separator: ",").compactMap {
            let ext = $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            return ext.isEmpty ? nil : ext
        }
    }

    /// Ask for files (with `folder`, one folder) in an open panel, as a sheet on the window.
    @objc func pickFiles(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        let panel = NSOpenPanel()
        let folder = n.attrs["folder"] == "true"
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.canCreateDirectories = folder
        panel.allowsMultipleSelection = !folder && n.attrs["multiple"] == "true"
        let types = Host.fileTypes(n.attrs["types"])
        if !folder && !types.isEmpty { panel.allowedFileTypes = types }
        panel.beginSheetModal(for: frontWindow) { response in
            guard response == .OK else { return }
            self.deliverFiles(panel.urls, at: n)
        }
    }

    /// Add the regular files among `urls` (at a `folder` button, the folders) to the engine
    /// and send the `files` event at `n`.
    func deliverFiles(_ urls: [URL], at n: Node) {
        if applying {
            DispatchQueue.main.async { self.deliverFiles(urls, at: n) }
            return
        }
        let files = pickableFiles(urls, folder: n.attrs["folder"] == "true")
        if files.isEmpty { return }  // no files: no event
        dispatch("files", at: n, text: pickedPayload(files.map(addPickedFile)))
    }
}

/// A file that the engine can take.
struct PickableFile {
    let url: URL
    let mime: String
    let size: UInt64
}

/// The regular files among `urls` (with `folder`, the folders). The host keeps access to each
/// security-scoped URL.
func pickableFiles(_ urls: [URL], folder: Bool) -> [PickableFile] {
    urls.filter(\.isFileURL).compactMap { url -> PickableFile? in
        if url.startAccessingSecurityScopedResource() { scopedURLs.append(url) }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]),
              (folder ? values.isDirectory : values.isRegularFile) == true else { return nil }
        let mime = folder ? "inode/directory" : mimeType(url.pathExtension)
        return PickableFile(url: url, mime: mime, size: folder ? 0 : UInt64(values.fileSize ?? 0))
    }
}

/// Add `file` to the engine: its `ID\tSIZE\tMIME\tNAME` line, or nil when the engine keeps 64
/// picked files already.
func addPickedFile(_ file: PickableFile) -> String? {
    let name = file.url.lastPathComponent
    let p = Array(file.url.path.utf8), nm = Array(name.utf8), m = Array(file.mime.utf8)
    let id = p.withUnsafeBufferPointer { pp in
        nm.withUnsafeBufferPointer { np in
            m.withUnsafeBufferPointer { mp in
                boink_engine_file_add(pp.baseAddress, pp.count, np.baseAddress, np.count, mp.baseAddress, mp.count, file.size)
            }
        }
    }
    return id == 0 ? nil : "\(id)\t\(file.size)\t\(file.mime)\t\(name)"
}

/// A drop target for files around one child (`ui-drop-zone`): a dashed outline, in the accent
/// colour while files it takes are dragged over it. Dropped files become a `files` event.
final class DropZoneView: Surface {
    weak var host: Host?
    private var targeted = false {
        didSet {
            border = targeted ? .solid(.controlAccentColor, 2) : .dashed(.separatorColor, 1.5)
            fill = targeted ? NSColor.controlAccentColor.withAlphaComponent(0.08) : .clear
        }
    }

    override init() {
        super.init()
        registerForDraggedTypes([.fileURL])
        border = .dashed(.separatorColor, 1.5)
        fill = .clear
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The dragged file URLs this zone takes (its `types`).
    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []
        let urls = objects.compactMap { $0 as? URL }
        guard let host, let n = host.byView[ObjectIdentifier(self)] else { return urls }
        let types = Host.fileTypes(n.attrs["types"])
        if types.isEmpty { return urls }
        return urls.filter { types.contains($0.pathExtension.lowercased()) }
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        targeted = !fileURLs(info).isEmpty
        return targeted ? .copy : []
    }

    override func draggingExited(_ info: NSDraggingInfo?) { targeted = false }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        targeted = false
        let urls = fileURLs(info)
        guard let host, !urls.isEmpty, let n = host.byView[ObjectIdentifier(self)] else { return false }
        host.deliverFiles(urls, at: n)
        return true
    }
}

/// The media type of a file extension (upstream host/Files.swift `mimeType`); "" unknown.
func mimeType(_ ext: String) -> String {
    switch ext.lowercased() {
    case "txt", "text", "log": return "text/plain"
    case "md", "markdown": return "text/markdown"
    case "csv": return "text/csv"
    case "html", "htm": return "text/html"
    case "css": return "text/css"
    case "js", "mjs": return "text/javascript"
    case "json": return "application/json"
    case "xml": return "application/xml"
    case "pdf": return "application/pdf"
    case "zip": return "application/zip"
    case "gz": return "application/gzip"
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "gif": return "image/gif"
    case "webp": return "image/webp"
    case "svg": return "image/svg+xml"
    case "heic": return "image/heic"
    case "mp3": return "audio/mpeg"
    case "wav": return "audio/wav"
    case "mp4": return "video/mp4"
    case "mov": return "video/quicktime"
    case "wasm": return "application/wasm"
    default: return ""
    }
}

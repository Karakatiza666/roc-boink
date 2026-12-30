// The desktop around the app (design 0010, `Io` kinds 45 and 180 to 188): open a URL or a
// file in its default app (core `Os.open!`), the notifications (core `Notify`, Notify.swift),
// reveal in Finder, Quick Look and open of a file handle (core `Files`; the engine sends the
// path), the print panel and PDF of core `Print` (Print.swift), and announcements to VoiceOver
// (core `Os.announce!`, and a `<text aria-live>` whose text changes, Views.swift).
// The engine calls this on the main thread, on the main stack. A test build's engine records
// the requests instead, and calls this only for a notification question that a spec holds open
// (`host-answer "notify-permission" "ask"`).

import AppKit
import BoinkEngine
#if BOINK_TEST
import BoinkEngineTest
#endif
import Quartz

#if BOINK_TEST
/// The calls whose question is open, oldest first (`host-event "notification-permission"`).
var heldQuestions: [UInt32] = []
#endif

/// Perform desktop request `kind` with `text`: the status of the answer (200 done, 4 the file
/// or the element is not there, 6 failed, 3 an unknown kind), or 0 and the answer of call `id` later (`boink_engine_desktop_done`).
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
    case 183...185: return showFile(kind, URL(fileURLWithPath: target))
    case 186: return printWindow(id)
    case 187: return pdfOfElement(id, target)
    case 188:
        // `MODE\0TEXT`; the engine's test build records these itself.
        let parts = target.split(separator: "\u{0}", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return 6 }
        announce(String(parts[1]), mode: String(parts[0]))
        return 200
    default: return 3
    }
}

/// VoiceOver says `text`. `mode` is `assertive` (it interrupts the speech in progress) or
/// `polite`. A test build records the request instead, as its engine does for `Os.announce!`.
func announce(_ text: String, mode: String) {
    #if BOINK_TEST
    let line = Array("announce \(mode) \"\(text)\"".utf8)
    line.withUnsafeBufferPointer { boink_engine_test_host_record($0.baseAddress, $0.count) }
    #else
    let priority: NSAccessibilityPriorityLevel = mode == "assertive" ? .high : .medium
    let element: NSResponder = NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp
    NSAccessibility.post(
        element: element, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: priority.rawValue])
    #endif
}

/// A text with a URL scheme is a URL; any other is a file path.
private func openTarget(_ target: String) -> Bool {
    if target.isEmpty { return false }
    if let url = URL(string: target), let scheme = url.scheme, scheme.count > 1 {
        return NSWorkspace.shared.open(url)
    }
    return NSWorkspace.shared.open(URL(fileURLWithPath: target))
}

/// 183: select the file in a Finder window. 184: Quick Look. 185: open it in its default app.
private func showFile(_ kind: UInt32, _ url: URL) -> UInt32 {
    guard FileManager.default.fileExists(atPath: url.path) else { return 4 }
    switch kind {
    case 183: NSWorkspace.shared.activateFileViewerSelecting([url])
    // After the current engine call: the panel changes the key window, which the app hears.
    case 184: DispatchQueue.main.async { quickLook.show(url) }
    default: return NSWorkspace.shared.open(url) ? 200 : 6
    }
    return 200
}

/// The one file that the app's Quick Look panel shows.
private final class QuickLook: NSObject, QLPreviewPanelDataSource {
    private var url: URL?

    func show(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { panel.reloadData() }
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { url as NSURL? }
}

private let quickLook = QuickLook()

/// The panel looks for its controller along the responder chain, which ends at the app's
/// delegate.
extension AppDelegate {
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = quickLook }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
}

// The phone effects of `Mobile` on UIKit: the share sheet, the pasteboard and the haptic generators. Also the
// clipboard of core Clipboard (kinds 40 and 41, `boink_host_clipboard` of boink_engine.h) on the pasteboard.
import UIKit

@MainActor enum Phone {
    static func run(_ command: PhoneCommand) {
        switch command {
        case .share(let text): share(text)
        case .copy(let text): UIPasteboard.general.string = text
        case .haptic(.tap): UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .haptic(.success): UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .haptic(.warning): UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .haptic(.error): UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    /// The clipboard of core Clipboard: `write` puts the text on it, nil reads it. A read with no text
    /// (or one the user did not allow) is status 7.
    static func clipboard(_ write: String?) -> (status: UInt16, text: String) {
        if let write {
            UIPasteboard.general.string = write
            return (200, "")
        }
        guard UIPasteboard.general.hasStrings, let text = UIPasteboard.general.string else { return (7, "") }
        return (200, text)
    }

    // On the top controller of the key window; an iPad shows the sheet as a popover, which needs a source.
    private static func share(_ text: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.compactMap(\.keyWindow).first?.rootViewController else { return logLine("boink: no window to share from") }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        top.present(sheet, animated: true)
    }
}

/// Kinds 40 and 41 (core Clipboard): UIKit is not called from a task's fiber, so the pasteboard is read or written
/// one turn later and the answer is a turn of its own (`boink_engine_clipboard_done`). Always status 0 here.
@_cdecl("boink_host_clipboard")
public func boinkHostClipboard(_ id: UInt32, _ op: UInt32, _ text: UnsafePointer<UInt8>?, _ textLen: Int,
                               _ out: UnsafeMutablePointer<UnsafePointer<UInt8>?>?, _ outLen: UnsafeMutablePointer<Int>?) -> UInt32 {
    let write = op == 1 ? Bytes.text(text, textLen) : nil
    DispatchQueue.main.async {
        MainActor.assumeIsolated {
            let answer = Phone.clipboard(write)
            LiveHost.shared.call("clipboard-done") {
                Bytes.with(answer.text) { boink_engine_clipboard_done(id, answer.status, $0, $1) }
                return 1
            }
        }
    }
    return 0
}

// The phone effects of `Mobile` on UIKit: the share sheet, the pasteboard and the haptic generators.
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

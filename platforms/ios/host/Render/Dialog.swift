// GP4: the element `dialog` on iOS: a UIAlertController. The rules (which dialog shows, where a Back goes, which events it drops)
// are in Core/Nav.swift (`Screens.dialog`, A1 to A3); the Android twin is Dialog.kt. The alert is presented over the top controller
// of the window, after the stack container ended its step (Navigation.swift): one change of the presented controllers at a time.
import Observation
import UIKit

@MainActor enum Alerts {
    /// The alert that shows, the node of its dialog and the text of its actions when it was made.
    private static var shown: UIAlertController?
    private static var key: NodeKey?
    private static var made = ""
    /// The press of each action of the alert that shows, by its title (the probe of the live app taps one).
    private static var taps: [(String, () -> Void)] = []
    /// A presentation or a dismissal of the alert runs.
    private(set) static var moving = false
    private static var watching = false

    /// From the first view of the session: sync after each change of the dialog that shows or of its content.
    static func start() {
        guard !watching else { return }
        watching = true
        watch()
        later()
    }

    private static func watch() {
        withObservationTracking {
            if let d = Render.host?.dialog { _ = content(d) }
        } onChange: {
            DispatchQueue.main.async { MainActor.assumeIsolated { watch(); sync() } }
        }
    }

    static func later() { DispatchQueue.main.async { MainActor.assumeIsolated { sync() } } }

    /// The title of the alert that shows, or nil (the probe).
    static var title: String? { shown?.presentingViewController != nil ? (shown?.title ?? "") : nil }

    /// The text of the actions of `d` (a change makes a new alert) and its title and message (a change shows in the alert that is there).
    private static func content(_ d: NodeModel) -> (actions: String, title: String?, message: String?) {
        let actions = buttons(d).map { "\($0.key.id).\($0.key.generation):\($0.label):\($0.attrs["role"] ?? ""):\($0.enabled)" }.joined(separator: "|")
        let message = d.kids.filter { $0.tag == "text" }.map(\.label).joined(separator: "\n")
        return (actions, d.attrs["title"], message.isEmpty ? nil : message)
    }

    private static func buttons(_ d: NodeModel) -> [NodeModel] { d.kids.filter { $0.tag == "button" } }

    /// Makes the alert equal to the dialog that shows (A1). It waits while a stack container moves; the container calls `later` at its end.
    static func sync() {
        guard !moving, !Navigation.stacks.contains(where: { $0.busy }) else { return }
        let want = Render.host?.dialog
        if let a = shown {
            // UIKit took it away: an action was tapped, or the container dismissed the controller under it.
            if a.presentingViewController == nil {
                clear()
            } else if want?.key != key || want.map({ content($0).actions }) != made {
                dismiss()
                return
            } else {
                if let d = want {
                    let c = content(d)
                    if a.title != c.title { a.title = c.title }
                    if a.message != c.message { a.message = c.message }
                }
                return
            }
        }
        guard let d = want, let from = top() else { return }
        let c = content(d)
        let a = UIAlertController(title: c.title, message: c.message, preferredStyle: .alert)
        taps = []
        let dialog = d.key
        for b in buttons(d) {
            let k = b.key
            let style: UIAlertAction.Style = b.attrs["role"] == "cancel" ? .cancel : (b.attrs["role"] == "destructive" ? .destructive : .default)
            let press = { tapped { Render.host?.press(k) } }
            let action = UIAlertAction(title: b.label, style: style) { _ in MainActor.assumeIsolated { press() } }
            action.isEnabled = b.enabled
            // UIKit takes one cancel action; a second one is a default action.
            if style == .cancel, a.actions.contains(where: { $0.style == .cancel }) {
                a.addAction(UIAlertAction(title: b.label, style: .default) { _ in MainActor.assumeIsolated { press() } })
            } else {
                a.addAction(action)
            }
            taps.append((b.label, press))
        }
        // With no button the host gives one OK, which sends `close` (as the Back of Android).
        if buttons(d).isEmpty {
            let close = { tapped { if Render.host?.dialog?.key == dialog { _ = Render.host?.dialogBack() } } }
            a.addAction(UIAlertAction(title: "OK", style: .cancel) { _ in MainActor.assumeIsolated { close() } })
            taps.append(("OK", close))
        }
        shown = a
        key = d.key
        made = c.actions
        moving = true
        from.view.window?.endEditing(true)
        from.present(a, animated: true) {
            moving = false
            later()
        }
    }

    /// An action ran: UIKit dismissed the alert. The press goes to the app; when its dialog is still there, `sync` shows it again.
    private static func tapped(_ press: () -> Void) {
        clear()
        press()
        later()
    }

    /// The probe of the live app: the action `title` of the alert that shows, as a tap does it (the alert goes, then its press).
    static func tap(_ title: String) -> Bool {
        guard let a = shown, a.presentingViewController != nil, let t = taps.first(where: { $0.0 == title }) else { return false }
        moving = true
        a.dismiss(animated: true) {
            moving = false
            t.1()
        }
        return true
    }

    /// The container must present or dismiss under the alert: the alert goes first, and the container goes on at the end.
    static func yield() {
        guard shown?.presentingViewController != nil, !moving else { return }
        dismiss()
    }

    private static func dismiss() {
        guard let a = shown else { return }
        moving = true
        a.dismiss(animated: true) {
            moving = false
            clear()
            for s in Navigation.stacks { s.later() }
            later()
        }
    }

    private static func clear() {
        shown = nil
        key = nil
        made = ""
        taps = []
    }

    /// The controller on top of the key window: the alert is presented from it.
    private static func top() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var c = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
        while let p = c?.presentedViewController, !p.isBeingDismissed { c = p }
        return c
    }
}

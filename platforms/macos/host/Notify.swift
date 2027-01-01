// The notifications of core `Notify` (design 0010 3.4, `Io` kinds 180 to 182;
// `boink_host_desktop` of boink_engine.h) and the clicks of `<boink:notification>`.
//
// An app with a bundle (`boink bundle`) uses UNUserNotificationCenter: the system asks the user
// for permission at the first post, `actions` are a category, `at` is a calendar trigger. The
// center stops a process without a bundle, so such an app (a run of `boink build`'s output)
// posts the title and the body with `osascript`.
//
// The center answers on its own threads and later, so every request of 180 and 182 returns 0
// and ends with `boink_engine_desktop_done` on the main thread.

import AppKit
import BoinkEngine
import UserNotifications

private let hasBundle = Bundle.main.bundleIdentifier != nil

// MARK: - Clicks

/// The clicks that no `<boink:notification>` heard yet, each `ID\0ACTION`: a click can start
/// the app, before the element is mounted. The newest `maxKeptClicks` stay.
private var keptClicks: [[UInt8]] = []
private let maxKeptClicks = 16

/// The user clicked notification `id` (`action` "") or one of its actions (main thread).
func keepClick(_ id: String, _ action: String) {
    if keptClicks.count == maxKeptClicks { keptClicks.removeFirst() }
    keptClicks.append(Array("\(id)\u{0}\(action)".utf8))
}

extension Host {
    /// Give each kept click to each `notification` subscription, one turn each; with none
    /// mounted, keep them. A subscription whose block is gone is dropped.
    func deliverClicks() {
        while !halted && !keptClicks.isEmpty && !clickSubs.isEmpty {
            let data = keptClicks.removeFirst()
            for key in clickSubs where !halted && clickSubs.contains(key) {
                let block = key.block, index = key.index
                let ran = turn(.timer) { data.withUnsafeBufferPointer { boink_engine_fire(block, index, $0.baseAddress, $0.count) } }
                if ran == 0 { clickSubs.removeAll { $0 == key } }
            }
        }
    }

    /// The later answer of desktop call `id`: a turn of its own.
    func desktopDone(_ id: UInt32, _ status: UInt16, _ reason: String) {
        desktopDone(id, status, bytes: Array(reason.utf8))
    }

    /// The same, with an answer of bytes (the PDF of kind 187).
    func desktopDone(_ id: UInt32, _ status: UInt16, bytes: [UInt8]) {
        if halted { return }
        turn(.event) {
            bytes.withUnsafeBufferPointer { boink_engine_desktop_done(id, status, $0.baseAddress, $0.count) }
            return 1
        }
        drain()
    }
}

/// Answer call `id` in a later turn of the main thread (never inside `boink_host_desktop`,
/// which the engine calls from a task).
private func answer(_ id: UInt32, _ status: UInt16, _ reason: String = "") {
    DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.host?.desktopDone(id, status, reason) }
}

// MARK: - The center's delegate

private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    /// The app is in front: show the notification all the same.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let chosen = response.actionIdentifier
        if chosen != UNNotificationDismissActionIdentifier {
            let id = response.notification.request.identifier
            let action = chosen == UNNotificationDefaultActionIdentifier ? "" : chosen
            DispatchQueue.main.async {
                keepClick(id, action)
                (NSApp.delegate as? AppDelegate)?.host?.drain()
            }
        }
        completionHandler()
    }
}

/// Before the app finishes launching, so that the click that started it is delivered.
func installNotificationDelegate() {
    if hasBundle { UNUserNotificationCenter.current().delegate = NotificationDelegate.shared }
}

// MARK: - The requests

/// The `text` of kind 180: NUL-separated id, title, subtitle, body, `at`, sound, then an id and
/// a title for each action (core `Notify`).
private struct Post {
    let id, title, subtitle, body: String
    /// ms since the epoch; 0: now.
    let atMs: Int64
    let sound: Bool
    let actions: [(id: String, title: String)]

    init?(_ text: String) {
        let fields = text.split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 6, fields.count % 2 == 0, let atMs = Int64(fields[4]) else { return nil }
        id = fields[0]
        title = fields[1]
        subtitle = fields[2]
        body = fields[3]
        self.atMs = atMs
        sound = fields[5] == "1"
        actions = stride(from: 6, to: fields.count, by: 2).map { (fields[$0], fields[$0 + 1]) }
    }
}

/// The call that posts each notification id when the permission answer comes. A cancel drops
/// it, a newer post of the id replaces it.
private var waitingPosts: [String: UInt32] = [:]

/// Kinds 180 (post), 181 (cancel) and 182 (permission): the status now, or 0 and the answer
/// of call `callId` later.
func performNotification(_ callId: UInt32, _ kind: UInt32, _ text: String) -> UInt32 {
    if !hasBundle { return performUnbundled(kind, text) }
    switch kind {
    case 180:
        guard let post = Post(text) else { return 6 }
        postWhenAllowed(callId, post)
    case 181:
        waitingPosts[text] = nil
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [text])
        center.removeDeliveredNotifications(withIdentifiers: [text])
        return 200
    case 182:
        // An empty `text` asks nothing.
        authorization(ask: !text.isEmpty) { status, reason in answer(callId, status, reason) }
    default:
        return 3
    }
    return 0
}

/// Give `then`, on the main thread, the status of the permission: 200 granted, 5 denied, 7 not
/// asked, 6 the system refused to ask (with its reason). `ask` shows the system's question if
/// it was not asked yet.
private func authorization(ask: Bool, then: @escaping (UInt16, String) -> Void) {
    let done = { (status: UInt16, reason: String) in DispatchQueue.main.async { then(status, reason) } }
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
        switch settings.authorizationStatus {
        case .notDetermined where ask:
            center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                if granted {
                    done(200, "")
                } else if let error, (error as? UNError)?.code != .notificationsNotAllowed {
                    done(6, error.localizedDescription)
                } else {
                    done(5, "")
                }
            }
        case .notDetermined: done(7, "")
        case .denied: done(5, "")
        default: done(200, "")
        }
    }
}

private func postWhenAllowed(_ callId: UInt32, _ post: Post) {
    waitingPosts[post.id] = callId
    authorization(ask: true) { status, reason in
        // A cancel or a newer post of the id came while the question was open.
        if waitingPosts[post.id] != callId { return answer(callId, 200) }
        waitingPosts[post.id] = nil
        if status != 200 { return answer(callId, status, reason) }
        add(post) { error in
            if let error { answer(callId, 6, error.localizedDescription) } else { answer(callId, 200) }
        }
    }
}

private func add(_ post: Post, then: @escaping (Error?) -> Void) {
    let content = UNMutableNotificationContent()
    content.title = post.title
    content.subtitle = post.subtitle
    content.body = post.body
    if post.sound { content.sound = .default }

    // A calendar trigger counts whole seconds and never fires for a time that is past.
    let date = Date(timeIntervalSince1970: Double(post.atMs) / 1000)
    var trigger: UNNotificationTrigger?
    if date.timeIntervalSinceNow > 1 {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .timeZone], from: date)
        trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }

    let center = UNUserNotificationCenter.current()
    if post.actions.isEmpty {
        center.add(UNNotificationRequest(identifier: post.id, content: content, trigger: trigger), withCompletionHandler: then)
        return
    }
    // The buttons of a notification are those of its category. One category for each set of
    // actions; the ones registered before stay, for the notifications that wait.
    let name = post.actions.map { "\($0.id)\u{1f}\($0.title)" }.joined(separator: "\u{1e}")
    let actions = post.actions.map { UNNotificationAction(identifier: $0.id, title: $0.title, options: []) }
    let category = UNNotificationCategory(identifier: name, actions: actions, intentIdentifiers: [], options: [])
    content.categoryIdentifier = name
    let request = UNNotificationRequest(identifier: post.id, content: content, trigger: trigger)
    center.getNotificationCategories { known in
        center.setNotificationCategories(known.filter { $0.identifier != name }.union([category]))
        center.add(request, withCompletionHandler: then)
    }
}

/// Without a bundle: the title and the body through `osascript`, at once. No permission is
/// asked and there is nothing to cancel or click.
private func performUnbundled(_ kind: UInt32, _ text: String) -> UInt32 {
    guard kind == 180 else { return 200 }
    guard let post = Post(text) else { return 6 }
    if post.atMs != 0 || !post.actions.isEmpty {
        FileHandle.standardError.write(Data("[host] notifications: this app has no bundle, so it posts now and without buttons. `at` and `actions` need boink bundle\n".utf8))
    }
    let script = Process()
    script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    // The texts are arguments of the script, never a part of its source.
    script.arguments = ["-e", "on run argv\ndisplay notification (item 2 of argv) with title (item 1 of argv)\nend run", post.title, post.body]
    do { try script.run() } catch { return 6 }
    return 200
}

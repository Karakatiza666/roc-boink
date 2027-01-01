---
description: "Show a system notification with core.Notify, at once or at a time, with buttons, and handle the click with boink:notification."
---

A notification is a short message that the system shows outside your window. `core.Notify` posts one, at once or at a set time, with buttons if you want them. Your app learns about the click.

The calls wait, so they run in a [task](/docs/boink/tasks) and take its `io`.

```roc
import core.Notify

remind! = |io| Notify.post!(io, {
	id: "tea",
	title: "Tea",
	body: "The tea is ready.",
	actions: [{ id: "snooze", title: "Snooze" }],
})
```

```boink
<boink:notification on={|r| if r.action == "snooze" then snooze(r.id) else open_item(r.id)} />
```

## The calls

| Call | What it does |
|---|---|
| `Notify.post!(io, post)` | Shows the notification. The system asks the user for permission at the first post |
| `Notify.cancel!(io, id)` | Removes a notification that waits for its time or is on the screen |
| `Notify.permission!(io, ask)` | `Granted`, `Denied` or `NotAsked`. With `Bool.True`, asks the user if the system did not ask yet |

| Field of a post | Meaning |
|---|---|
| `id` | Your name for it. A new post with the same id replaces the old one |
| `title` | The first line |
| `subtitle`, `body` | More text |
| `at` | When to show it, in milliseconds since the epoch. Without it, now |
| `actions` | At most 4 buttons, each with an `id` and a `title` |
| `sound` | `Bool.True` plays the sound of the system |

| Error of `post!` | Meaning |
|---|---|
| `Denied` | The user does not allow notifications |
| `NotGranted` | The [grants](/docs/boink/grants) do not list `Grant.notifications` |
| `Unsupported(why)` | This platform cannot show the notification |
| `Failed(why)` | Anything else, for example more than 4 actions |
| `Canceled` | The task was canceled |

## The click

`<boink:notification>` gives a `Notify.Response`: the `id` of the post and the `action`. The `action` is `""` for a click on the notification itself.

A click can come before the element is there, for example when the click starts the app. The host keeps such clicks, at most 16, until the first `<boink:notification>` mounts.

## Where it works

| Platform | Now |
|---|---|
| macOS | All of it, in an app made by `boink bundle`. Without a bundle, a post shows the title and the body at once: `at` and `actions` need the bundle, and no click comes |
| Blitz, DVUI | A title and a body, with `notify-send` on Linux and `osascript` on macOS. No subtitle and no sound. A post with `at` waits while the app runs, and is lost when the app exits. `cancel!` removes only a post that waits. A post with `actions` answers `Unsupported`. boink refuses `<boink:notification>`. On Windows, `post!` answers `Unsupported` |
| Web, iOS, Android | `post!` answers `Unsupported`, and boink refuses `<boink:notification>` |

In a spec, `expect-host`, `host-answer "notify-permission"`, `host-event "notification-permission"` and `host-event "notification-click"` test all of this without a real notification.

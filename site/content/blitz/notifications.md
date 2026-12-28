---
description: "Show a desktop notification from a Blitz app, and handle the systems where it fails."
---

A notification is a short message that the desktop shows outside your window. Use it when a long job ends and the user can be in another app. `Desktop.notify!(io, title, body)` shows one. The call waits for a tool of the system, so it runs in a [task](/docs/boink/tasks) and takes its `io`.

```boink Export.boink
<script lang="roc">
import core.Ctx
import core.Io
import core.Writer
import pf.Desktop

Model : { status : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { status: "" }

tell! : Io({}), Writer(Str) => Try({}, [Canceled])
tell! = |io, status| {
	match Desktop.notify!(io, "Export done", "The report is ready.") {
		Ok({}) => status.write!(|_| "Notification sent")
		Err(OpenFailed(why)) => status.write!(|_| "The report is ready. No notification: ${why}")
		Err(Canceled) => {}
	}
	Ok({})
}
</script>

<main>
	<button onclick={|_, ctx| ctx.at(status).run!(tell!)}>Export</button>
	<p>{status}</p>
</main>
```

The title and the body are plain arguments. A text that starts with `-` is not read as an option.

## What each system does

| System | Tool | What you need to know |
|---|---|---|
| Linux | `notify-send` | The computer must have this program and a desktop that shows notifications |
| macOS | `osascript` | macOS shows the notification as one of Script Editor, and only when the user allows its notifications |
| Windows | None | The call always returns `Err(OpenFailed("desktop notifications are not supported on Windows"))` |

## When it fails

A notification can fail, and the user can turn notifications off. So also show important messages in your window, as the example does.

| Answer | Meaning |
|---|---|
| `Ok({})` | The tool ended with exit code 0. This does not prove that the user saw the message |
| `Err(OpenFailed(why))` | No notification. `why` is for example the name of a missing program, or `exit code 1` |
| `Err(Canceled)` | The task was canceled. The notification can still appear |

A notification has a title and a body only. It has no buttons and no icon of your choice, and your app does not learn about a click.

To practice this in a small app, do the lesson [Clipboard and programs](/tutorial/blitz/clipboard).

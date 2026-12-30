---
description: "Use files, programs, the clipboard and notifications from a task of a DVUI app, and see what its errors do."
---

A DVUI app can work with the computer: files, other programs, the clipboard and sockets. The calls wait, so a [task](/docs/boink/tasks) makes them.

## Modules of the platform

The DVUI platform has modules for the computer. You import them with `pf`, the name of the platform.

| Module | What it does |
|---|---|
| `pf.File` | Read, write, list and watch files, and open the system's file chooser |
| `pf.Process` | Run a program and read its output. Now in [core Process](/docs/boink/system) |
| `pf.Clipboard` | Read and write the clipboard text. [`core.Clipboard`](/docs/boink/clipboard) does the same on every platform |
| `pf.Desktop` | Open a file or a URL, send a notification, read an environment variable |
| `pf.Timer` | `every!`, `debounce!`, a monotonic clock |
| `pf.Task` | Several things at once: `all!`, `race!`, `timeout!`, `scope!` |
| `pf.WebSocket` | A connection that exists as long as its scope |

```boink Open.boink
<script lang="roc">
import core.Ctx
import core.Io
import pf.File

Model : { text : Str, status : Str }

open! : Io(Model) => Try({}, [Canceled])
open! = |io| {
	match File.pick_open!(io, "Open", [{ label: "Text", extensions: ["txt", "md"] }]) {
		Ok(Picked(path)) =>
			match File.read_text!(io, path) {
				Ok(text) => io.write!(|m| { ..m, text, status: path })
				Err(_) => io.write!(|m| { ..m, status: "Could not read ${path}" })
			}
		Ok(Dismissed) => {}
		Err(_) => io.write!(|m| { ..m, status: "No file chooser" })
	}
	Ok({})
}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "", status: "" }
</script>

<window title="Open a file">
	<column pad="16" gap="8">
		<button onclick={|_, ctx| ctx.first!("open", open!)}>Open</button>
		<label>{status}</label>
		<scroll axis="y" height="fill">
			<label wrap="words">{text}</label>
		</scroll>
	</column>
</window>
```

`first!` means that a second click does not open a second chooser. On Linux the chooser needs a desktop portal or `zenity`. On Linux, `Desktop.open!` needs `xdg-open`, and `notify!` needs `notify-send`. On macOS they use `open` and `osascript`. On Windows `open!` works, and `notify!` gives `Err(OpenFailed("desktop notifications are not supported on Windows"))`.

## Errors and long work

A task that ends with an error other than `Canceled` prints `task failed [name]` on standard error. The app continues to run. Put errors that the user must see in the model, as `open!` does.

All Roc code of the window runs on one thread. A task that computes for a long time blocks the window. Call `io.yield!()` in its loop, or give the work to a [worker](/docs/boink/gpu).

A crash in a task ends that task, and the app continues to run. A crash in a handler or in the view ends the app.

To practice this in a small app, do the lesson [Files](/tutorial/dvui/files).

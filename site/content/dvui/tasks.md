---
description: "Tasks on DVUI: who owns a task, when it is canceled, and the files, programs, clipboard and sockets it can use."
---

A task is a Roc function that can wait: for a request, a timer, a file. It runs beside the window and changes the model when it is ready. [Context: ctx and tasks](/docs/boink/tasks) explains how to write one. This page says what DVUI adds.

## Every task has an owner

When the owner goes, the task is canceled. No task outlives its owner.

| Started by | It is canceled when |
|---|---|
| `ctx.run!(task!)` | The block of the handler goes: its `{#if}` branch, its `{#each}` item |
| `ctx.latest!(key, task!)` | The same, or another start with the same key |
| `ctx.first!(key, task!)` | The same as `run!`. While it runs, a new start does nothing |
| `ctx.cancel!(key)` | At once |
| `<boink:effect run={...}>` | The element goes, or a value that the task reads changes |
| `{#await}` | The block goes, or a value that the task reads changes |

A canceled task cannot change the model. Each wait in it gives `Err(Canceled)`, and `?` ends the task. So an old answer never replaces a new one, and you need no request ids. A write of a task can cancel the task itself, when it hides the block that owns it. That is safe as the last line.

## Files, programs and the desktop

The DVUI platform has modules for the machine. A task imports them with `pf`, the name of the platform. A browser has no files and no programs.

| Module | What it does |
|---|---|
| `pf.File` | Read, write, list and watch files; the system's file chooser |
| `pf.Process` | Run a program and read its output |
| `pf.Clipboard` | Read and write the clipboard text |
| `pf.Desktop` | Open a file or a URL, send a notification, read an environment variable |
| `pf.Timer` | `every!`, `debounce!`, a monotonic clock |
| `pf.Task` | Several things at once: `all!`, `race!`, `timeout!`, `scope!` |
| `pf.WebSocket` | A connection that lives as long as its scope |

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

`first!` means that a second click does not open a second chooser. On Linux the chooser needs a desktop portal or `zenity`. `Desktop.open!` needs `xdg-open`, and `notify!` needs `notify-send`. Desktop notifications give an error on Windows.

## Errors and long work

A task that ends with an error other than `Canceled` prints `task failed [name]` on standard error. The app runs on. Show errors that a user must see in the model, as `open!` does.

All Roc code of the window runs on one thread. A task that computes for a long time blocks the window. Call `io.yield!()` in its loop, or give the work to a [worker](/docs/boink/gpu).

A crash in a task ends that task, and the app runs on. A crash in a handler or in the view ends the app.

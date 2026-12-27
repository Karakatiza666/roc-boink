---
description: "A Blitz app can read and write files, run programs, show notifications, use the clipboard and open links with calls that run in a task."
---

A desktop app can use files, programs and other services of the computer. The calls for them are in modules of the Blitz platform, which an app imports as `pf`. Most of them wait, so they run in a [task](/docs/boink/tasks) and take its `io`. `pf.Args` and `Desktop.add_assets!` need no task.

| Module | What it does |
|---|---|
| `pf.File` | Read, write, list, delete and watch files, and choose a file or a folder |
| `pf.Desktop` | Open a URL or a file, show a notification, read an environment variable, register images and fonts |
| `pf.Process` | Run a program, or start one and read its output line by line |
| `pf.Clipboard` | Read and set the text of the clipboard |
| `pf.Args` | Read the arguments of the command line |

## Open a file

This app asks for a text file and shows it:

```boink Viewer.boink
<script lang="roc">
import core.Ctx
import core.Io
import core.Writer
import pf.File
import pf.Desktop

Model : { text : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "" }

open! : Io({}), Writer(Str) => Try({}, [Canceled])
open! = |io, text| {
	match File.pick_open!(io, "Open a text file", [{ label: "Text", extensions: ["txt", "md"] }]) {
		Ok(Picked(path)) =>
			match File.read_text!(io, path) {
				Ok(content) => {
					text.write!(|_| content)
					_ = Desktop.notify!(io, "Opened", path)
				}
				Err(_) => text.write!(|_| "Cannot read the file.")
			}
		_ => {}
	}
	Ok({})
}
</script>

<main>
	<button onclick={|_, ctx| ctx.at(text).run!(open!)}>Open</button>
	<pre>{text}</pre>
</main>
```

## Files

Paths are relative to the working directory, or absolute. `~` is not expanded, so read `HOME` with `Desktop.env!`.

`File.write!` replaces a file in one step, so a reader sees the old file or the new one. `File.data_dir!` gives the app's own directory for data. To keep settings, you can also use [storage](/docs/boink/storage).

`File.watch!` calls your function for each change of a file or a directory, until the task is canceled.

## Programs

```roc
out = Process.run!(io, { program: "git", args: ["log", "-1"] })?
line = Process.text(out)
```

A program that ends with an exit code other than 0 is still an `Ok`. Read `out.code`. When the task is canceled, the program is ended. `Process.spawn!` starts a program whose output you read while it runs.

## Open and notify

`Desktop.open!(io, target)` opens a URL or a file in its default program. It takes any target that your code gives, so never pass it a value from data that you do not trust. The program that it starts continues to run after your app quits.

The two calls use a tool of the system:

| System | `open!` | `notify!` |
|---|---|---|
| Linux | `xdg-open` | `notify-send` |
| macOS | `open` | `osascript`. macOS shows the notification as one of Script Editor, and only when the user allows its notifications |
| Windows | `ShellExecuteW` | No notifications: `Err(OpenFailed("desktop notifications are not supported on Windows"))` |

On Linux the computer needs `xdg-open` and `notify-send`.

## The clipboard

`Clipboard.set_text!(io, text)` puts text on the clipboard, and `Clipboard.text!(io)` reads it. Text fields handle copy and paste keys on their own.

To practice this in a small app, do the lesson [Files](/tutorial/blitz/files).

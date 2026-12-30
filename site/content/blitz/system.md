---
description: "A Blitz app can read and write files, run programs, use the clipboard and open links with calls that run in a task."
---

A desktop app can use files, programs and other services of the computer. The calls for them are in modules of the Blitz platform, which an app imports as `pf`. Most of them wait, so they run in a [task](/docs/boink/tasks) and take its `io`. `pf.Args` and `Desktop.add_assets!` need no task.

| Module | What it does |
|---|---|
| `pf.File` | Read, write, list, delete and watch files, and choose a file or a folder |
| `pf.Desktop` | Open a URL or a file and read an environment variable (both are [core Os](/docs/boink/system)), show a [notification](/docs/blitz/notifications), register images and fonts |
| `pf.Process` | Run a program, or start one and read its output line by line. Now in [core Process](/docs/boink/system), which this module passes calls to |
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

Model : { text : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "" }

open! : Io({}), Writer(Str) => Try({}, [Canceled])
open! = |io, text| {
	match File.pick_open!(io, "Open a text file", [{ label: "Text", extensions: ["txt", "md"] }]) {
		Ok(Picked(path)) =>
			match File.read_text!(io, path) {
				Ok(content) => text.write!(|_| content)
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

## Open a URL or a file

`Desktop.open!(io, target)` opens a URL or a file in its default program. It takes any target that your code gives, so never pass it a value from data that you do not trust. The program that it starts continues to run after your app quits.

The call uses a tool of the system:

| System | `open!` |
|---|---|
| Linux | `xdg-open`, which the computer must have |
| macOS | `open` |
| Windows | `ShellExecuteW` |

To tell the user that something is done, show a [notification](/docs/blitz/notifications).

## The clipboard

[`core.Clipboard`](/docs/boink/clipboard) reads and sets the text of the clipboard, the same way on every platform. `pf.Clipboard` has the same two calls for older code. Text fields handle copy and paste keys on their own.

## Files in an upload, window facts and random bytes

| What | In a Blitz window |
|---|---|
| `Http.file_body`, `Http.file_part_body` | Send a picked file, or a part of it. The host reads the bytes into memory, at most 256 MiB for one request |
| `Io.digest_file_range!` | The digest of a part of a picked file |
| `Io.random_bytes!` | Bytes from the random source of the system, at most 65536 in one call |
| `<boink:status of="focused">`, `of="visible">` | The window has the focus. The window is not minimized or covered. Some Linux desktops do not report this |
| [`core.Media`](/docs/boink/media) | Not on Blitz: each call answers `NotHere` |

To practice this in a small app, do the lesson [Files](/tutorial/blitz/files).

import core.Io
import Task

## Files and directories on the Blitz host (DESIGN.md "Batch 3C"). Every function
## takes the running task's `Io`: disk work runs on host threads, so a frame
## never waits for a slow disk, and every call is a cancellation point
## (`Err(Canceled)` once the task's owner cancels it).
##
## Paths are plain strings, relative to the working directory or absolute
## (`~` is not expanded: use `Desktop.env!(io, "HOME")`). A path from the
## command line, a file chooser or `data_dir!` all work the same way.
##
## `write!` is atomic: the bytes go to a temporary file next to the target,
## which is synced and then renamed over it, so a reader (or a crash) sees the
## old file or the new one, never half of it. Canceling a write before the
## rename leaves the old file.
File :: [].{

	## `NotFound` and `Denied` carry the path; `FileIo` the system's reason.
	Err : [NotFound(Str), Denied(Str), FileIo(Str), TooLarge(U64), BadUtf8, Canceled]

	Kind : [File, Dir, Link, Other]

	## `modified_ms`: milliseconds since the Unix epoch.
	Entry : { name : Str, kind : File.Kind, size : U64, modified_ms : I64 }

	## What a watch saw: a name in the watched directory (for a watched file,
	## the file's own name). `Overflow`: changes were lost; read again.
	Change : [Created(Str), Modified(Str), Removed(Str), Overflow]

	## A chooser filter: `{ label: "Text", extensions: ["txt", "md"] }`.
	Filter : { label : Str, extensions : List(Str) }

	## The whole file. More than 256 MiB is `TooLarge` (see `read_max!`).
	read! : Io(s), Str => Try(List(U8), File.Err)
	read! = |io, path| File.read_max!(io, path, 0)

	## The whole file, at most `max` bytes (0: 256 MiB).
	read_max! : Io(s), Str, U64 => Try(List(U8), File.Err)
	read_max! = |io, path, max| {
		r = io.op!(30, max, path, [])
		if (r.status == 200) Ok(r.body) else Err(err_of(r))
	}

	## The whole file as UTF-8 text.
	read_text! : Io(s), Str => Try(Str, File.Err)
	read_text! = |io, path| {
		bytes = File.read!(io, path)?
		Str.from_utf8(bytes).map_err(|_| BadUtf8)
	}

	## Replace the file atomically (created if it is missing; its directory must exist).
	write! : Io(s), Str, List(U8) => Try({}, File.Err)
	write! = |io, path, bytes| done(io.op!(31, 0, path, bytes))

	write_text! : Io(s), Str, Str => Try({}, File.Err)
	write_text! = |io, path, text| File.write!(io, path, text.to_utf8())

	## The entries of a directory, sorted by name (without `.` and `..`).
	list! : Io(s), Str => Try(List(File.Entry), File.Err)
	list! = |io, path| {
		r = io.op!(32, 0, path, [])
		if (r.status == 200) Ok(entries(r.body)) else Err(err_of(r))
	}

	## Delete a file (or an empty directory).
	delete! : Io(s), Str => Try({}, File.Err)
	delete! = |io, path| done(io.op!(37, 0, path, []))

	## Make a directory and its missing parents.
	make_dir! : Io(s), Str => Try({}, File.Err)
	make_dir! = |io, path| done(io.op!(38, 0, path, []))

	## The app's own data directory (`$XDG_DATA_HOME/<app>`, by default
	## `~/.local/share/<app>`), created if missing. `<app>` is the executable's
	## name, or `BOINK_APP_NAME`.
	data_dir! : Io(s) => Try(Str, File.Err)
	data_dir! = |io| {
		r = io.op!(36, 0, "", [])
		if (r.status == 200) Ok(r.text) else Err(err_of(r))
	}

	## Watch a file or a directory: `on_change!` runs for every change, in
	## order, until it fails or the task is canceled. The watch belongs to this
	## call: it ends when `watch!` returns (put it in an `effect` keyed by the
	## path, and a new path ends the old watch). A file is watched through its
	## directory, so an editor's atomic save is one `Modified`.
	watch! : Io(s), Str, (File.Change, Io(s) => Try({}, [Canceled, WatchErr(File.Err), ..e])) => Try({}, [Canceled, WatchErr(File.Err), ..e])
	watch! = |io, path, on_change!|
		Task.scope!(
			io,
			|c| {
				opened = c.op!(33, 0, path, [])
				if opened.status != 200 {
					return Err(WatchErr(err_of(opened)))
				}
				while Bool.True {
					r = c.op!(34, opened.num, "", [])
					change =
						match r.status {
							200 => change_of(r.text)
							2 => return Err(Canceled)
							_ => return Err(WatchErr(FileIo("the watch ended")))
						}
					on_change!(change, c)?
				}
			},
		)

	## Read a text file, then read it again after every change: `on_text!` gets
	## the text at the start and after each change, until it fails or the task
	## is canceled. A read that fails after a change (the file is being written)
	## waits for the next change. The dev loop of a Tailwind stylesheet (CSS M2):
	## `tailwindcss --watch` rewrites `tw.css`, and the app puts the text in its
	## model behind a `<style>` element, with no restart.
	follow_text! : Io(s), Str, (Str, Io(s) => Try({}, [Canceled, WatchErr(File.Err), ..e])) => Try({}, [Canceled, WatchErr(File.Err), ..e])
	follow_text! = |io, path, on_text!| {
		first = File.read_text!(io, path) ? |e| WatchErr(e)
		on_text!(first, io)?
		File.watch!(
			io,
			path,
			|change, c|
				match change {
					Modified(_) | Created(_) | Overflow =>
						match File.read_text!(c, path) {
							Ok(text) => on_text!(text, c)
							Err(_) => Ok({})
						}
					Removed(_) => Ok({})
				},
		)
	}

	## Ask the user for a file to open. `Dismissed` when they close the chooser.
	## In a window this is the system's chooser (the desktop portal when there
	## is one); headless, the answer is `BOINK_CHOOSER` (a path, or `dismiss`).
	pick_open! : Io(s), Str, List(File.Filter) => Try([Picked(Str), Dismissed], File.Err)
	pick_open! = |io, title, filters| pick!(io, 0, title, "", filters)

	## Ask the user where to save, suggesting `name`.
	pick_save! : Io(s), Str, Str, List(File.Filter) => Try([Picked(Str), Dismissed], File.Err)
	pick_save! = |io, title, name, filters| pick!(io, 1, title, name, filters)

	## Ask the user for a directory.
	pick_dir! : Io(s), Str => Try([Picked(Str), Dismissed], File.Err)
	pick_dir! = |io, title| pick!(io, 2, title, "", [])
}

pick! : Io(s), U64, Str, Str, List(File.Filter) => Try([Picked(Str), Dismissed], File.Err)
pick! = |io, what, title, default, filters| {
	parts = [title, default].concat(filters.join_map(|f| [f.label, Str.join_with(f.extensions, ",")]))
	r = io.op!(35, what, Str.join_with(parts, "\u(0)"), [])
	match r.status {
		200 => Ok(Picked(r.text))
		7 => Ok(Dismissed)
		_ => Err(err_of(r))
	}
}

err_of : Io.Answer -> File.Err
err_of = |r|
	match r.status {
		2 => Canceled
		4 => NotFound(r.text)
		5 => Denied(r.text)
		8 => TooLarge(r.num)
		_ => FileIo(r.text)
	}

done : Io.Answer -> Try({}, File.Err)
done = |r| if (r.status == 200) Ok({}) else Err(err_of(r))

change_of : Str -> File.Change
change_of = |text|
	match text.split_first("\t") {
		Ok({ before: "c", after }) => Created(after)
		Ok({ before: "m", after }) => Modified(after)
		Ok({ before: "r", after }) => Removed(after)
		_ => Overflow
	}

entries : List(U8) -> List(File.Entry)
entries = |body|
	Str.from_utf8_lossy(body).split_on("\n").keep_oks(
		|line|
			match line.split_on("\t") {
				[k, size, mtime, .. as rest] if !rest.is_empty() =>
					Ok({
						name: Str.join_with(rest, "\t"),
						kind: kind_of(k),
						size: U64.from_str(size) ?? 0,
						modified_ms: I64.from_str(mtime) ?? 0,
					})
				_ => Err(Skip)
			},
	)

kind_of : Str -> File.Kind
kind_of = |k|
	match k {
		"f" => File
		"d" => Dir
		"l" => Link
		_ => Other
	}

expect change_of("m\tnotes.txt") == Modified("notes.txt") and change_of("o\t") == Overflow
expect entries("f\t3\t1000\ta.txt\nd\t0\t0\tsub\n".to_utf8()) == [{ name: "a.txt", kind: File, size: 3, modified_ms: 1000 }, { name: "sub", kind: Dir, size: 0, modified_ms: 0 }]
expect err_of({ status: 4, num: 0, text: "x", body: [] }) == NotFound("x")

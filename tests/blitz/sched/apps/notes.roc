app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import html.Html exposing [attr, el, text, text_of]
import pf.Args
import pf.Clipboard
import pf.Desktop
import pf.File
import pf.Process
import pf.Timer

# examples/dvui/notes_l3/notes.roc with an html view (tests/dvui/sched/notes.scm); the task logic
# is the DVUI example's, unchanged. View: text_area -> textarea, task_or -> Html.task with
# task_or's error handling written out.
# A small notes editor: the platform's file, process, timer, clipboard and desktop
# APIs (DESIGN.md "Batch 3C"). Pattern: work that follows the model is a task node,
# work a user starts is `on_click_run`.
# - Open asks the system's file chooser; the file is read and watched by a task node.
# - Typing autosaves 1 s after the last key (`on_input_latest`: the next key cancels the
#   waiting save), with an atomic write.
# - A watch on the open file (`effect` keyed by the path: a new path ends the old
#   watch) reloads it when another program changes it, unless there are unsaved edits.
# - `Timer.every!` counts the seconds since the start without drift.
# - Count runs `wc -w` on the text; Copy puts it on the clipboard, Paste appends the
#   clipboard's text; Help opens a URL.
# - A failure shows in the status line (`task_or`), not only on standard error.
# The first argument, if any, is a file to open at the start.
Model : { path : Str, text : Str, saved : Str, status : Str, seconds : U64, words : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { path: Args.first_or(args, ""), text: "", saved: "", status: "", seconds: 0, words: "" }

NotesErr : [Canceled, NotesFile(File.Err), NotesProcess(Process.Err), NotesOpen(Str)]

file_err : File.Err -> Str
file_err = |e|
	match e {
		NotFound(p) => "not found: ${p}"
		Denied(p) => "denied: ${p}"
		FileIo(why) => why
		TooLarge(n) => "larger than ${n.to_str()} bytes"
		BadUtf8 => "not UTF-8 text"
		Canceled => "canceled"
	}

show_err : NotesErr -> Str
show_err = |e|
	match e {
		Canceled => "canceled"
		NotesFile(f) => file_err(f)
		NotesProcess(_) => "wc failed"
		NotesOpen(why) => why
	}

## Open: the chooser. The `follow!` task of the new path reads and watches it.
open! : Io(Model) => Try({}, NotesErr)
open! = |io| {
	picked = File.pick_open!(io, "Open a note", [{ label: "Text", extensions: ["txt", "md"] }]) ? |e| NotesFile(e)
	match picked {
		Picked(path) => io.write!(|m| { ..m, path, status: "opened" })
		Dismissed => io.write!(|m| { ..m, status: "nothing opened" })
	}
	Ok({})
}

## Autosave: the next key cancels this task in its sleep (the debounce).
autosave! : Str, Io(Model) => Try({}, NotesErr)
autosave! = |text, io| {
	io.sleep!(1_000)?
	path = io.read!(|m| m.path)
	if path != "" {
		File.write_text!(io, path, text) ? |e| NotesFile(e)
		io.write!(|m| { ..m, saved: text, status: "saved" })
	}
	Ok({})
}

## Follow the open file: read it, then reload it on a change from another program
## (keeping unsaved edits). Keyed by the path: a new path ends the old watch.
follow! : Str, Io(Model) => Try({}, NotesErr)
follow! = |path, io| {
	if path == "" {
		return Ok({})
	}
	first = File.read_text!(io, path) ? |e| NotesFile(e)
	io.write!(|m| { ..m, text: first, saved: first })
	result = File.watch!(
		io,
		path,
		|change, c|
			match change {
				Modified(_) | Created(_) => {
					text = File.read_text!(c, path) ? |e| NotesFile(e)
					# Our own save shows up here too: same text, nothing to do.
					c.write!(|m| if (text == m.saved) m else if (m.text == m.saved) { ..m, text, saved: text, status: "reloaded" } else { ..m, status: "changed on disk" })
					Ok({})
				}
				Removed(_) => {
					c.write!(|m| { ..m, status: "removed on disk" })
					Ok({})
				}
				Overflow => Ok({})
			},
	)
	match result {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(WatchErr(f)) => Err(NotesFile(f))
		Err(NotesFile(f)) => Err(NotesFile(f))
	}
}

clock! : Io(Model) => Try({}, NotesErr)
clock! = |io|
	Timer.every!(
		io,
		1_000,
		|n, c| {
			c.write!(|m| { ..m, seconds: n })
			Ok({})
		},
	)

count! : Io(Model) => Try({}, NotesErr)
count! = |io| {
	text = io.read!(|m| m.text)
	out = Process.run!(io, { program: "wc", args: ["-w"], stdin: text.to_utf8() }) ? |e| NotesProcess(e)
	io.write!(|m| { ..m, words: "${Process.text(out).trim()} words" })
	Ok({})
}

copy! : Io(Model) => Try({}, NotesErr)
copy! = |io| {
	Clipboard.set_text!(io, io.read!(|m| m.text))
	io.write!(|m| { ..m, status: "copied" })
	Ok({})
}

paste! : Io(Model) => Try({}, NotesErr)
paste! = |io| {
	match Clipboard.text!(io) {
		Ok(t) => io.write!(|m| { ..m, text: Str.concat(m.text, t), status: "pasted" })
		Err(Empty) => io.write!(|m| { ..m, status: "the clipboard is empty" })
	}
	Ok({})
}

help! : Io(Model) => Try({}, NotesErr)
help! = |io| {
	Desktop.open!(io, "https://github.com/Karakatiza666/roc-shpadoinkle") ? |e|
		match e {
			OpenFailed(why) => NotesOpen(why)
			NotGranted => NotesOpen("not granted")
			Canceled => Canceled
		}
	Ok({})
}

on_err : NotesErr, Model -> Model
on_err = |e, m| { ..m, status: "error: ${show_err(e)}" }

## What `task_or` does, for a task a click starts: the error goes into the status line.
reported : (Io(Model) => Try({}, NotesErr)) -> (Io(Model) => Try({}, NotesErr))
reported = |task!| |io|
	match task!(io) {
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| on_err(e, m))
			Ok({})
		}
		Ok({}) => Ok({})
	}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el(
				"div",
				[],
				[
					el(
						"div",
						[],
						[
							el("button", [attr("id", "open"), Html.on_click_run(|m| m, reported(open!))], [text("Open")]),
							el("button", [attr("id", "count"), Html.on_click_run(|m| m, reported(count!))], [text("Count")]),
							el("button", [attr("id", "copy"), Html.on_click_run(|m| m, reported(copy!))], [text("Copy")]),
							el("button", [attr("id", "paste"), Html.on_click_run(|m| m, reported(paste!))], [text("Paste")]),
							el("button", [attr("id", "help"), Html.on_click_run(|m| m, reported(help!))], [text("Help")]),
						],
					),
					el("label", [attr("id", "path")], [text_of(|m| if (m.path == "") "(no file)" else m.path)]),
					el(
						"textarea",
						[
							attr("id", "text"),
							Html.prop_of("value", |m| m.text),
							Html.on_input_latest("autosave", |t, m| { ..m, text: t, status: "editing" }, |t, io| reported(|c| autosave!(t, c))(io)),
						],
						[],
					),
					el("label", [attr("id", "status")], [text_of(|m| "${m.status} ${m.words}")]),
					el("label", [attr("id", "clock")], [text_of(|m| "up ${m.seconds.to_str()} s")]),
					# `Dvui.task_or("clock", clock!, on_err)`, written out.
					Html.task(
						"clock",
						|io| {
							match clock!(io) {
								Ok({}) => Ok({})
								Err(Canceled) => Err(Canceled)
								Err(e) => {
									io.write!(|s| on_err(e, s))
									Ok({})
								}
							}
						},
					),
					Html.effect(|m| m.path, |p, io| reported(|c| follow!(p, c))(io)),
				],
			),
		],
	)

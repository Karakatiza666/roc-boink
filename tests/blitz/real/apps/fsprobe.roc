app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
	ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.9/6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH62.tar.zst",
}

import core.App
import core.Io
import core.Http
import core.Ctx
import core.View
import core.Notify
import html.Html exposing [el, text_of]
import pf.Args
import pf.Clipboard
import pf.Desktop
import pf.File
import pf.Process
import pf.Task
import pf.Timer
import pf.WebSocket

# tests/dvui/apps/fsprobe.roc with an html view (tests/blitz/real,
# milestone M4); the task logic is the
# DVUI app's, except the child-process checks (Q10, docs/gpu/blitz-design.md 12): the
# canceled run waits for its child's pid instead of a fixed 300 ms, the spawn scope for
# its child's pid instead of 200 ms, and no sleep comes before a `kill -0` check (the
# Blitz host returns from a canceled run and from a scope's end once the child was
# reaped).

# The batch 3C host operations on the real host, in tool mode (`zig build dvui-test-real`):
# files (atomic write, read, list, delete, limits, a watch), child processes (run with stdin
# and both outputs, not found, the output bound, a canceled run kills its child, spawn with
# lines in and out, a spawned child killed at its scope's end), timers (`every!` without
# drift, `debounce!`, the monotonic clock), the desktop (env, open and notify through fake
# programs on PATH, the clipboard, a headless chooser), `Io.restrict`, and HTTP `max_bytes`.
# Arguments: a scratch directory (empty), the HTTP base URL. Each step prints one line.
Model : { dir : Str, base : Str, changes : List(Str), debounced : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { dir: Args.first_or(args, ".tmp/fsprobe"), base: Args.get(args, 1) ?? "", changes: [], debounced: 0 }

show_err : File.Err -> Str
show_err = |e|
	match e {
		NotFound(_) => "NotFound"
		Denied(_) => "Denied"
		FileIo(why) => "FileIo(${why})"
		TooLarge(n) => "TooLarge(${n.to_str()})"
		BadUtf8 => "BadUtf8"
		Canceled => "Canceled"
	}

show_perr : Process.Err -> Str
show_perr = |e|
	match e {
		NotFound(p) => "NotFound(${p})"
		Denied(_) => "Denied"
		ProcessIo(why) => "ProcessIo(${why})"
		TooLarge(n) => "TooLarge(${n.to_str()})"
		Canceled => "Canceled"
	}

change : File.Change -> Str
change = |c|
	match c {
		Created(n) => "created ${n}"
		Modified(n) => "modified ${n}"
		Removed(n) => "removed ${n}"
		Overflow => "overflow"
	}

# A child is gone when `kill -0 PID` fails.
gone! : Io(Model), Str => Str
gone! = |io, pidfile|
	match File.read_text!(io, pidfile) {
		Ok(pid) =>
			match Process.run!(io, { program: "sh", args: ["-c", "kill -0 ${pid.trim()} 2>/dev/null"] }) {
				Ok(out) => if (out.code == 0) "alive" else "gone"
				Err(e) => show_perr(e)
			}
		Err(e) => "no pid: ${show_err(e)}"
	}

# Wait until `path` holds a line (a child wrote its pid), looking every 5 ms, at most
# `tries` times.
started! : Io(Model), Str, U64 => Try({}, [Canceled, NoPid])
started! = |io, path, tries| {
	var $left = tries
	while $left > 0 {
		match File.read_text!(io, path) {
			Ok(t) if t.ends_with("\n") => return Ok({})
			_ => {}
		}
		io.sleep!(5)?
		$left = $left - 1
	}
	Err(NoPid)
}

files! : Io(Model) => Try({}, [Canceled])
files! = |io| {
	dir = io.read!(|m| m.dir)
	data =
		match File.data_dir!(io) {
			Ok(d) => if (d.ends_with("/xdg-data/fsprobe")) "ok" else d
			Err(e) => show_err(e)
		}
	io.print!("data_dir ${data}")
	_ = File.make_dir!(io, "${dir}/sub/deeper")
	_ = File.write_text!(io, "${dir}/a.txt", "hello")
	io.print!("read ${File.read_text!(io, "${dir}/a.txt") ?? "?"}")
	_ = File.write_text!(io, "${dir}/a.txt", "hello again")
	io.print!("read ${File.read_text!(io, "${dir}/a.txt") ?? "?"}")
	listing =
		match File.list!(io, dir) {
			Ok(es) =>
				Str.join_with(
					es.map(
						|e| {
							k =
								match e.kind {
									File => "f"
									Dir => "d"
									Link => "l"
									Other => "o"
								}
							"${k}:${e.name}:${if (e.kind == File) e.size.to_str() else "-"}:${if (e.modified_ms > 1_700_000_000_000) "t" else "0"}"
						},
					),
					" ",
				)
			Err(e) => show_err(e)
		}
	io.print!("list ${listing}")
	io.print!(
		"missing ${
			match File.read!(io, "${dir}/nope") {
				Ok(_) => "found?"
				Err(e) => show_err(e)
			}
		}",
	)
	io.print!(
		"limit ${
			match File.read_max!(io, "${dir}/a.txt", 4) {
				Ok(_) => "read?"
				Err(e) => show_err(e)
			}
		}",
	)
	io.print!(
		"delete ${
			match File.delete!(io, "${dir}/a.txt") {
				Ok({}) => if (File.read!(io, "${dir}/a.txt").is_err()) "ok" else "still there"
				Err(e) => show_err(e)
			}
		}",
	)
	# A watch of the directory, then an atomic write of a watched file.
	_ = File.write_text!(io, "${dir}/w.txt", "1")
	watcher = Task.spawn!(
		io,
		|c|
			File.watch!(
				c,
				dir,
				|ch, c2| {
					c2.write!(|m| { ..m, changes: m.changes.append(change(ch)) })
					if (c2.read!(|m| m.changes.len()) >= 3) Err(Enough) else Ok({})
				},
			),
	)
	# 250 ms apart: the polling fallback (no inotify instance left) sees each change.
	io.sleep!(250)?
	_ = File.write_text!(io, "${dir}/new.txt", "n")
	io.sleep!(250)?
	_ = File.write_text!(io, "${dir}/w.txt", "2")
	io.sleep!(250)?
	_ = File.delete!(io, "${dir}/new.txt")
	ended =
		match Task.timeout!(io, 3_000, |_| watcher.await!()) {
			Err(Enough) => "ended"
			Err(TimedOut) => "timed out"
			Err(e) => "error ${Str.inspect(e)}"
			Ok(_) => "returned"
		}
	io.print!("watch ${Str.join_with(io.read!(|m| m.changes), ", ")} (${ended})")
	file_watch = Task.spawn!(
		io,
		|c| File.watch!(c, "${dir}/w.txt", |ch, _| Err(Saw(change(ch)))),
	)
	io.sleep!(250)?
	_ = File.write_text!(io, "${dir}/other.txt", "x")
	_ = File.write_text!(io, "${dir}/w.txt", "3")
	saw =
		match Task.timeout!(io, 3_000, |_| file_watch.await!()) {
			Err(Saw(s)) => s
			_ => "nothing"
		}
	io.print!("file watch ${saw}")
	Ok({})
}

processes! : Io(Model) => Try({}, [Canceled])
processes! = |io| {
	dir = io.read!(|m| m.dir)
	r = Process.run!(io, { program: "sh", args: ["-c", "cat; echo err >&2; exit 3"], stdin: "in put".to_utf8() })
	io.print!(
		match r {
			Ok(out) => "run code ${out.code.to_str()} out ${Process.text(out)} err ${Str.from_utf8_lossy(out.stderr).trim()}"
			Err(e) => "run ${show_perr(e)}"
		},
	)
	io.print!(
		"run cwd ${
			match Process.run!(io, { program: "pwd", args: [], cwd: dir }) {
				Ok(out) => if (Process.text(out).ends_with("fsprobe-work")) "ok" else Process.text(out)
				Err(e) => show_perr(e)
			}
		}",
	)
	io.print!(
		"run missing ${
			match Process.run!(io, { program: "no-such-program-boink", args: [] }) {
				Ok(_) => "ran?"
				Err(e) => show_perr(e)
			}
		}",
	)
	io.print!(
		"run bound ${
			match Process.run!(io, { program: "yes", args: [], max_output: 1000 }) {
				Ok(_) => "ran?"
				Err(e) => show_perr(e)
			}
		}",
	)
	pidfile = "${dir}/sleep.pid"
	# The run is canceled once its child has written its pid (Q10: a fixed 300 ms
	# timeout could end before a slow start, leaving no pid), and the canceled call
	# returns only after the host reaped the child, so the check needs no wait.
	timed =
		Task.race!(
			io,
			[
				|c| {
					_ = Process.run!(c, { program: "sh", args: ["-c", "echo $$ > ${pidfile}; exec sleep 30"] }) ? |_| Err(Failed)
					Ok({})
				},
				|c| {
					started!(c, pidfile, 1000)?
					Err(TimedOut)
				},
			],
		)
	io.print!("run canceled ${if (timed == Err(TimedOut)) "timed out" else "?"}, child ${gone!(io, pidfile)}")
	spawned =
		Task.scope!(
			io,
			|c| {
				proc = Process.spawn!(c, { program: "sh", args: ["-c", "read x; echo got $x; echo two; exit 5"] }) ? |e| Err(SpawnErr(show_perr(e)))
				_ = proc.write!(c, "hi\n".to_utf8())
				proc.close_stdin!(c)
				a = proc.read_line!(c) ? |_| Err(NoLine)
				b = proc.read_line!(c) ? |_| Err(NoLine)
				end = if (proc.read_line!(c) == Err(Eof)) "eof" else "more"
				code = proc.wait!(c) ? |_| Err(NoCode)
				Ok("${a} | ${b} | ${end} | exit ${code.to_str()}")
			},
		)
	io.print!(
		"spawn ${
			match spawned {
				Ok(s) => s
				Err(e) => Str.inspect(e)
			}
		}",
	)
	pid2 = "${dir}/spawn.pid"
	_ =
		Task.scope!(
			io,
			|c| {
				_ = Process.spawn!(c, { program: "sh", args: ["-c", "echo $$ > ${pid2}; exec sleep 30"] })
				# Its end once the child runs (a fixed 200 ms could come first).
				started!(c, pid2, 1000)
			},
		)
	# The scope's end returns once the host reaped its child (Q10): no wait here.
	io.print!("spawn scope end: child ${gone!(io, pid2)}")
	Ok({})
}

timers! : Io(Model) => Try({}, [Canceled])
timers! = |io| {
	t0 = Timer.monotonic!(io)
	ticks =
		Timer.every!(
			io,
			40,
			|n, c| {
				c.sleep!(10)?
				if (n >= 5) Err(Stop(n)) else Ok({})
			},
		)
	took = Timer.monotonic!(io) - t0
	io.print!("every ${if (ticks == Err(Stop(5))) "5 ticks" else "?"} ${if (took >= 200 and took < 320) "on time" else "drift ${took.to_str()} ms"}")
	# Three debounces under one key in a row: only the last one runs.
	bump! = |c| {
		c.write!(|m| { ..m, debounced: m.debounced + 1 })
		Ok({})
	}
	Timer.debounce!(io, "d", 50, bump!)
	Timer.debounce!(io, "d", 50, bump!)
	Timer.debounce!(io, "d", 50, bump!)
	io.sleep!(200)?
	io.print!("debounce ran ${io.read!(|m| m.debounced).to_str()}")
	Ok({})
}

desktop! : Io(Model) => Try({}, [Canceled])
desktop! = |io| {
	dir = io.read!(|m| m.dir)
	io.print!("env ${if (Desktop.env!(io, "HOME").is_ok()) "HOME" else "no HOME"} ${if (Desktop.env!(io, "BOINK_SURELY_UNSET") == Err(NotSet)) "unset" else "?"}")
	o = Desktop.open!(io, "https://example.com/doc")
	n = Desktop.notify!(io, "Saved", "notes.txt")
	io.print!("open ${if (o == Ok({})) "ok" else "failed"} notify ${if (n == Ok({})) "ok" else "failed"}: ${(File.read_text!(io, "${dir}/../launched.txt") ?? "?").trim().replace_each("\n", " | ")}")
	# A target with a leading `-` starts nothing (xdg-open would read it as an option); notify-send gets `--`.
	od = Desktop.open!(io, "--version")
	nd = Desktop.notify!(io, "-t", "-b")
	io.print!("dash ${match od { Err(OpenFailed(why)) => "refused: ${why}", _ => "started" }} notify ${if (nd == Ok({})) "ok" else "failed"}: ${(File.read_text!(io, "${dir}/../launched.txt") ?? "?").trim().replace_each("\n", " | ")}")
	before = Clipboard.text!(io)
	Clipboard.set_text!(io, "copied")
	io.print!("clipboard ${if (before == Err(Empty)) "empty" else "?"} then ${Clipboard.text!(io) ?? "?"}")
	io.print!(
		"chooser ${
			match File.pick_open!(io, "Open", [{ label: "Text", extensions: ["txt"] }]) {
				Ok(Picked(p)) => p
				Ok(Dismissed) => "dismissed"
				Err(e) => show_err(e)
			}
		}",
	)
	Ok({})
}

# core.Notify on the desktop: the lines that the fake notify-send got after the three of
# `desktop!`. A post with `at` waits in the host; the same id replaces it, `cancel!` drops it.
notifications! : Io(Model) => Try({}, [Canceled])
notifications! = |io| {
	dir = io.read!(|m| m.dir)
	shown! = || Str.join_with((File.read_text!(io, "${dir}/../launched.txt") ?? "?").trim().split_on("\n").drop_first(3), " | ")
	said = |r|
		match r {
			Ok({}) => "ok"
			Err(Unsupported(why)) => "unsupported: ${why}"
			Err(Failed(why)) => "failed: ${why}"
			Err(_) => "?"
		}
	granted = Notify.permission!(io, Bool.True) == Granted
	now = said(Notify.post!(io, { id: "now", title: "Now", subtitle: "Sub", body: "B" }))
	past = said(Notify.post!(io, { id: "past", title: "Past", at: 1 }))
	failed = said(Notify.post!(io, { id: "f", title: "fail" }))
	action = said(Notify.post!(io, { id: "a", title: "A", actions: [{ id: "x", title: "X" }] }))
	io.print!("permission ${if (granted) "granted" else "?"}, now ${now}, past ${past}, ${failed}, action ${action}")
	soon = io.now!() + 1000
	first = said(Notify.post!(io, { id: "later", title: "Old", at: soon }))
	second = said(Notify.post!(io, { id: "later", title: "Later", at: soon }))
	gone = said(Notify.post!(io, { id: "gone", title: "Gone", at: soon }))
	Notify.cancel!(io, "gone")
	io.print!("waiting ${first} ${second} ${gone}: ${shown!()}")
	io.sleep!(2500)?
	io.print!("waited: ${shown!()}")
	Ok({})
}

restricted! : Io(Model) => Try({}, [Canceled])
restricted! = |io| {
	base = io.read!(|m| m.base)
	lib = io.restrict({ net: Bool.False, stdio: Bool.True, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False })
	f =
		match File.read!(lib, "/etc/hostname") {
			Err(FileIo(why)) => why
			_ => "?"
		}
	p =
		match Process.run!(lib, { program: "true", args: [] }) {
			Err(ProcessIo(why)) => why
			_ => "?"
		}
	h =
		match Http.get("${base}/d/eu").send!(lib, Http.response) {
			Err(HttpErr(Network(why))) => why
			_ => "?"
		}
	w =
		match WebSocket.connect!(lib, { url: "ws://127.0.0.1:1/x" }) {
			Err(Refused(why)) => why
			_ => "?"
		}
	io.print!("restrict ${f}, ${p}, ${h}, ${w}")
	# Its children inherit it.
	child = Task.spawn!(lib, |c| File.read!(c, "/etc/hostname").map_err(|_| Denied))
	io.print!("restrict child ${if (child.await!() == Err(Denied)) "denied" else "?"}")
	limited =
		match Http.get("${base}/d/eu").max_bytes(1).send!(io, Http.response) {
			Err(HttpErr(Network(why))) => why
			Ok(r) => "status ${r.status.to_str()}"
			Err(_) => "?"
		}
	full =
		match Http.get("${base}/d/eu").max_bytes(2).send!(io, Http.response) {
			Ok(r) => Str.from_utf8_lossy(r.body)
			Err(_) => "?"
		}
	io.print!("max_bytes 1: ${limited}, 2: ${full}")
	Ok({})
}

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	files!(io)?
	processes!(io)?
	timers!(io)?
	desktop!(io)?
	notifications!(io)?
	restricted!(io)?
	io.exit!(0)
	Ok({})
}

view : View(Model)
view = el("main", [], [Html.task("main", main!)])

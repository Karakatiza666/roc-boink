app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui

# The DVUI host's storage on the real host (ST1b, `zig build dvui-test-real`; run.sh starts
# it twice): the local area kept in `$XDG_DATA_HOME/<app>/boink-storage.json` across starts,
# written after a turn (the job pool) and at the exit; `num` 1 and 2 the session area (the
# web rule); 83 of an unknown handle answers 4. Kind 75 keeps bytes as base64 text in the same
# file and its answer comes after the host has written it (the probe reads the file at once:
# `flushed yes`); 74 gives them back, 76 clears an area, 77 answers granted (ST5).
Model : { runs : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { runs: 0 }

lines : List(U8) -> Str
lines = |body| Str.join_with(Str.from_utf8_lossy(body).split_on("\n"), ",")

# Whether the storage file holds the `bin` bytes (base64) right now.
file_has_bin! : Io(Model) => Bool
file_has_bin! = |io| {
	dir = io.op!(47, 0, "XDG_DATA_HOME", []).text
	body = io.op!(30, 0, "${dir}/storeprobe/boink-storage.json", []).body
	Str.from_utf8_lossy(body).contains("\"bin\": \"sQUAAAAAAAAA\"")
}

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	got = io.op!(70, 0, "runs", [])
	runs = if (got.status == 200) (U64.from_str(got.text) ?? 0) else 0
	io.print!("runs before: ${runs.to_str()}")
	_ = io.op!(71, 0, "runs", (runs + 1).to_str().to_utf8())
	# A turn ends while it sleeps: the job pool writes the file.
	io.sleep!(50)?
	_ = io.op!(71, 0, "quote", "a \"b\"\n\\c".to_utf8())
	_ = io.op!(71, 0, "gone", "x".to_utf8())
	_ = io.op!(72, 0, "gone", [])
	set = io.op!(75, 0, "bin", [177, 5, 0, 0, 0, 0, 0, 0, 0])
	flushed = file_has_bin!(io)
	_ = io.op!(71, 1, "tab", "1".to_utf8())
	_ = io.op!(71, 2, "tab2", "2".to_utf8())
	io.print!("local keys: ${lines(io.op!(73, 0, "", []).body)}")
	io.print!("session keys: ${lines(io.op!(73, 1, "", []).body)}")
	io.print!("release of no handle: ${io.op!(83, 7, "", []).status.to_str()}")
	io.print!("bin set: ${set.status.to_str()}, flushed ${if (flushed) "yes" else "no"}")
	io.print!("bin get: ${Str.join_with(io.op!(74, 0, "bin", []).body.map(|b| b.to_str()), ",")}")
	io.print!("bin missing: ${io.op!(74, 0, "none", []).status.to_str()}, text read: ${io.op!(74, 0, "quote", []).status.to_str()}")
	io.print!("durable: ${io.op!(77, 0, "", []).num.to_str()}")
	io.print!("clear session: ${io.op!(76, 1, "", []).status.to_str()}, keys: ${lines(io.op!(73, 1, "", []).body)}")
	io.write!(|m| { runs: m.runs + 1 })
	# The exit writes the last change (`quote`, `gone`) at once.
	io.exit!(0)
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("storeprobe")],
		[Dvui.column([], [Dvui.task("main", main!), Dvui.text_of(|m| "runs ${m.runs.to_str()}")])],
	)

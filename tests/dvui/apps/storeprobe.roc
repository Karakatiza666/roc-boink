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
# web rule); 83 of an unknown handle answers 4.
Model : { runs : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { runs: 0 }

lines : List(U8) -> Str
lines = |body| Str.join_with(Str.from_utf8_lossy(body).split_on("\n"), ",")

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
	_ = io.op!(71, 1, "tab", "1".to_utf8())
	_ = io.op!(71, 2, "tab2", "2".to_utf8())
	io.print!("local keys: ${lines(io.op!(73, 0, "", []).body)}")
	io.print!("session keys: ${lines(io.op!(73, 1, "", []).body)}")
	io.print!("release of no handle: ${io.op!(83, 7, "", []).status.to_str()}")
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

app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import html.Html exposing [el]
import pf.Args

# The store on the real Blitz host (ST1c; tests/blitz/real/run.sh), with no window
# (`--boink-run`). `write` sets a key whose value needs JSON escapes, sets and removes
# another, sets a session key and saves some bytes through the save chooser
# (`BOINK_CHOOSER` names the file); then, in every mode, it prints the key, the session key
# and the local keys. A second start (`read`) finds the key in `<data dir>/boink-storage.json`
# and no session key.
Model : { mode : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { mode: Args.first_or(args, "read") }

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	mode = io.read!(|m| m.mode)
	if mode == "write" {
		io.storage_set!("k", "v \"quoted\"\nline 2")
		io.storage_set!("gone", "x")
		io.storage_remove!("gone")
		io.session_set!("s", "1")
		saved =
			match io.save_file!("note.txt", "saved bytes".to_utf8()) {
				Ok(Saved(_)) => "saved"
				Ok(Dismissed) => "dismissed"
				Err(_) => "failed"
			}
		io.print!("save ${saved}")
	}
	io.print!("k ${io.storage_get!("k") ?? "missing"}")
	io.print!("s ${io.session_get!("s") ?? "missing"}")
	io.print!("keys=${Str.join_with(io.storage_keys!(), ",")}")
	Ok({})
}

view : View(Model)
view = el("main", [], [Html.task("main", main!)])

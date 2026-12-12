app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import core.Stored
import core.Codec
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

note : Stored(Str)
note = Stored.local("k", Codec.text)

gone : Stored(Str)
gone = Stored.local("gone", Codec.text)

tab : Stored(Str)
tab = Stored.session("s", Codec.text)

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	mode = io.read!(|m| m.mode)
	if mode == "write" {
		_ = io.store!(note, "v \"quoted\"\nline 2")
		_ = io.store!(gone, "x")
		_ = io.forget!(gone)
		_ = io.store!(tab, "1")
		saved =
			match io.save_file!("note.txt", "saved bytes".to_utf8()) {
				Ok(Saved(_)) => "saved"
				Ok(Dismissed) => "dismissed"
				Err(_) => "failed"
			}
		io.print!("save ${saved}")
	}
	io.print!("k ${io.load!(note) ?? "missing"}")
	io.print!("s ${io.load!(tab) ?? "missing"}")
	io.print!("keys=${Str.join_with(io.stored_keys!(Local) ?? [], ",")}")
	Ok({})
}

view : View(Model)
view = el("main", [], [Html.task("main", main!)])

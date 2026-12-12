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
# and no session key. `bin` is a `Codec.bin` key (kinds 74 and 75: base64 text in the file): the
# reply of its store! comes after the host has written the file, which the probe checks by
# reading the file at once (`flushed yes`).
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

bin : Stored(U64)
bin = Stored.local("bin", Codec.bin({}))

# Whether the storage file holds `bin` right now (the data directory as the host takes it).
file_has_bin! : Io(Model) => Bool
file_has_bin! = |io| {
	dir = io.op!(47, 0, "XDG_DATA_HOME", []).text
	body = io.op!(30, 0, "${dir}/storeprobe/boink-storage.json", []).body
	Str.from_utf8_lossy(body).contains("\"bin\":\"sQUAAAAAAAAA\"")
}

bin_text : Try(U64, [Canceled, Missing, Invalid(Str), Failed(Str)]) -> Str
bin_text = |r|
	match r {
		Ok(n) => n.to_str()
		Err(_) => "missing"
	}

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
		wrote = if (io.store!(bin, 5) == Ok({})) "kept" else "refused"
		io.print!("bin ${wrote}, flushed ${if (file_has_bin!(io)) "yes" else "no"}")
	}
	io.print!("bin ${bin_text(io.load!(bin))}")
	io.print!("k ${io.load!(note) ?? "missing"}")
	io.print!("s ${io.load!(tab) ?? "missing"}")
	io.print!("keys=${Str.join_with(io.stored_keys!(Local) ?? [], ",")}")
	Ok({})
}

view : View(Model)
view = el("main", [], [Html.task("main", main!)])

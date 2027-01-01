app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Io
import core.Media
import core.Region
import core.Tape
import core.View
import html.Html exposing [attr, el, on_click_run, text, text_of]

# The app of the case `kinds` in tests/e2e/web_apis.mjs: a page with the recorder of core `Tape` that
# also finishes a media recording, and a page with the add-on `region` that
# calls a TCP (210) and a SQLite (220) kind. `boink build` refuses core `Tcp` on the web, so it uses the numbers.
Model : { clip : Str, tape : Str, others : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { clip: "", tape: "", others: "" }

record! : Io(Model) => Try({}, [Canceled])
record! = |io| {
	said = match clip!(io) {
		Ok(size) => if (size > 0) "a clip with bytes" else "an empty clip"
		Err(problem) => Str.inspect(problem)
	}
	io.write!(|m| { ..m, clip: said })
	Ok({})
}

clip! : Io(Model) => Try(U64, Media.Problem)
clip! = |io| {
	capture = Media.open!(io, Media.camera)?
	recording = Media.record!(io, capture, "")?
	_ = Media.level!(io, capture)?
	clip = Media.finish!(io, recording)?
	Media.close!(io, capture)
	Ok(clip.size)
}

tape! : Io(Model) => Try({}, [Canceled])
tape! = |io| {
	said = match Tape.take!(io) {
		Ok(bytes) => if (Tape.from_bytes(bytes).is_ok()) "a tape" else "not a tape"
		Err(Canceled) => return Err(Canceled)
		Err(NoRecorder) => "no recorder"
	}
	io.write!(|m| { ..m, tape: said })
	Ok({})
}

# `Region.current!` loads the add-on first.
others! : Io(Model) => Try({}, [Canceled])
others! = |io| {
	time = Region.current!(io).time({ hour: 14, minute: 30 })
	tcp = io.op!(210, 9, "127.0.0.1\t0\t", [])
	sqlite = io.op!(220, 2, "", [])
	io.write!(|m| { ..m, others: "${time}, ${tcp.status.to_str()} ${tcp.text}, ${sqlite.status.to_str()} ${sqlite.text}" })
	Ok({})
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "record"), on_click_run(|m| m, record!)], [text("record")]),
			el("button", [attr("id", "tape"), on_click_run(|m| m, tape!)], [text("tape")]),
			el("button", [attr("id", "others"), on_click_run(|m| m, others!)], [text("others")]),
			el("p", [attr("id", "clip-out")], [text_of(|m| m.clip)]),
			el("p", [attr("id", "tape-out")], [text_of(|m| m.tape)]),
			el("p", [attr("id", "others-out")], [text_of(|m| m.others)]),
		],
	)

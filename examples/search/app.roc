app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, each, el, on_click, on_click_latest, on_click_remove, on_click_run, on_input_latest, on_submit_run, prop_of, show, text, text_of]
import core.View
import core.Attr
import core.Ctx
import core.Io
import core.Http
import core.Codec
import core.Lens

# Io task handlers on the web (docs/gpu/DESIGN.md, phase 18): the same
# `on_*_run`/`on_*_latest` handlers as `Dvui`, so this code ports to the desktop
# unchanged. Each handler writes its pending state at once, then starts a task
# that waits in place (JSPI) and writes the model when it has something to say.
# The dev server (platforms/web/www/serve.mjs) answers /search (600 ms
# for a one-letter query, 60 ms else; 500 for "boom"), /signup (400 ms; 409 for
# "taken") and /after/<ms>.
Row : { id : Str, status : Str }

Model : {
	query : Str,
	hits : Str,
	searches : U64,
	name : Str,
	signup : Str,
	open : Bool,
	ticks : U64,
	busy : Bool,
	loaded : Str,
	rows : List(Row),
	clicks : U64,
	latest : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	query: "",
	hits: "",
	searches: 0,
	name: "",
	signup: "",
	open: Bool.True,
	ticks: 0,
	busy: Bool.False,
	loaded: "",
	rows: ["a", "b", "c"].map(|id| { id, status: "idle" }),
	clicks: 0,
	latest: "",
}

# ---- search as you type: a new input cancels the running search in its wait,
# so an older (slower) response never overwrites a newer one.

search! : Str, Io(Model) => Try({}, [Canceled])
search! = |q, io| {
	hits =
		match Http.get("/search?q=${q}").send!(io, Http.as_text) {
			Ok(body) => if (body == "") "no hits" else body
			Err(Canceled) => return Err(Canceled)
			Err(HttpErr(Status(r))) => "error: ${r.status.to_str()}"
			Err(_) => "error: network"
		}
	io.write!(|m| { ..m, hits, searches: m.searches + 1 })
	Ok({})
}

# ---- a form: the submit writes "sending" at once; the reply writes the result.

signup! : Str, Io(Model) => Try({}, [Canceled])
signup! = |name, io| {
	status =
		match Http.post("/signup").body(Codec.text, name).send!(io, Http.response) {
			Ok(resp) if resp.status == 200 => Str.from_utf8_lossy(resp.body)
			Ok(resp) => "refused: ${resp.status.to_str()}"
			Err(Canceled) => return Err(Canceled)
			Err(_) => "network error"
		}
	io.write!(|m| { ..m, signup: status })
	Ok({})
}

# ---- tasks in a panel: closing the panel cancels them.

# A task node: a clock that runs while the panel is open.
tick! : Io(Model) => Try({}, [Canceled])
tick! = |io| {
	# The loop condition is only a guard: closing the panel cancels the task in its sleep.
	while io.read!(|m| m.open) {
		io.sleep!(100)?
		io.write!(|m| { ..m, ticks: m.ticks + 1 })
	}
	Ok({})
}

# A slow load started by a click in the panel. The defer clears `busy` however
# the task ends: it returns, or the panel closes and cancels it.
slow_load! : Io(Model) => Try({}, [Canceled])
slow_load! = |io| {
	io.defer!(|m| { ..m, busy: Bool.False })
	loaded =
		match Http.get("/after/1500").send!(io, Http.as_text) {
			Ok(body) => body
			Err(Canceled) => return Err(Canceled)
			Err(_) => "load failed"
		}
	io.write!(|m| { ..m, loaded })
	Ok({})
}

# A task error: a 404 is `HttpErr(Status(response))`, which this task turns into `Failed` with its
# message; the task ends with it, and the runtime reports it (`app.taskErrors`, the console).
broken! : Io(Model) => Try({}, [Canceled, Failed(Str)])
broken! = |io| {
	_ = Http.get("/search/missing").send!(io, Http.as_text).map_err(|e| if (e == Canceled) Canceled else Failed(Http.message(e)))?
	Ok({})
}

# ---- per-row tasks: the `Io` of a task in an `each` item is the item.

check! : Io(Row) => Try({}, [Canceled])
check! = |io| {
	io.sleep!(400)?
	io.write!(|r| { ..r, status: "ok" })
	Ok({})
}

# ---- `on_click_latest`: each click restarts the task; only the last one writes.

count! : Io(Model) => Try({}, [Canceled])
count! = |io| {
	io.sleep!(300)?
	n = io.read!(|m| m.clicks)
	io.write!(|m| { ..m, latest: "click ${n.to_str()}" })
	Ok({})
}

rows : Lens(Model, List(Row))
rows = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

button : Str, Str, Attr(Model) -> View(Model)
button = |id, label, handler| el("button", [attr("id", id), handler], [text(label)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("h1", [], [text("Task handlers")]),
			el(
				"section",
				[],
				[
					el("input", [attr("id", "query"), prop_of("value", |m| m.query), on_input_latest("search", |q, m| { ..m, query: q, hits: "searching..." }, search!)], []),
					el("p", [attr("id", "hits")], [text_of(|m| m.hits)]),
					el("p", [attr("id", "searches")], [text_of(|m| m.searches.to_str())]),
				],
			),
			el(
				"form",
				[attr("id", "signup"), on_submit_run(|name, m| { ..m, name, signup: "sending ${name}" }, signup!)],
				[
					el("input", [attr("id", "name"), attr("name", "name")], []),
					el("button", [attr("id", "send"), attr("type", "submit")], [text("Sign up")]),
				],
			),
			el("p", [attr("id", "signup-status")], [text_of(|m| m.signup)]),
			button("toggle", "Toggle panel", on_click(|m| { ..m, open: !m.open })),
			show(
				|m| m.open,
				el(
					"div",
					[attr("id", "panel")],
					[
						Html.task("clock", tick!),
						button("load", "Load slowly", on_click_run(|m| { ..m, busy: Bool.True, loaded: "" }, slow_load!)),
					],
				),
			),
			el("p", [attr("id", "ticks")], [text_of(|m| m.ticks.to_str())]),
			el("p", [attr("id", "busy")], [text_of(|m| if (m.busy) "busy" else "idle")]),
			el("p", [attr("id", "loaded")], [text_of(|m| m.loaded)]),
			button("broken", "Broken", on_click_run(|m| m, broken!)),
			el(
				"ul",
				[attr("id", "rows")],
				[
					each(
						rows,
						|r| r.id,
						el(
							"li",
							[class("row")],
							[
								text_of(|r| "${r.id}:${r.status}"),
								el("button", [class("check"), on_click_run(|r| { ..r, status: "checking" }, check!)], [text("check")]),
								el("button", [class("remove"), on_click_remove({})], [text("remove")]),
							],
						),
					),
				],
			),
			button("count", "Count", on_click_latest("count", |m| { ..m, clicks: m.clicks + 1, latest: "waiting" }, count!)),
			el("p", [attr("id", "latest")], [text_of(|m| m.latest)]),
		],
	)

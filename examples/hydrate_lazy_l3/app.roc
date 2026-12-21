app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.Lens
import core.Lazy
import core.View
import core.Ctx

# The server render of a lazy `{#each}` (WN3, docs/GUIDE.md "Lazy lists"): the server renders the
# places [0, initial) with no spacer, and the client's first refresh mounts the same places, so
# hydration adopts the server's rows. examples/hydrate_lazy_l3/specs/hydrate_lazy.scm.
Model : { rows : List(Str), shown : Lazy.Shown }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: (0.U64..<100).iter().map(|i| "row ${i.to_str()}").collect(), shown: { start: 0, end: 0, len: 0, pinned: Err(None) } }

rows_lens : Lens(Model, List(Str))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

status : Model -> Str
status = |m| "${m.shown.start.to_str()} to ${m.shown.end.to_str()} of ${m.shown.len.to_str()}"

css : Str
css =
	\\#box { height: 360px; width: 300px; overflow-y: auto; }
	\\.row { height: 24px; box-sizing: border-box; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("p", [attr("id", "status")], [text_of(status)]),
			el("div", [attr("id", "box")], [Html.each_lazy(rows_lens, |r| r, Lazy.{ initial: 15, overscan: 0, on_range: |r, m| { ..m, shown: r } }, el("div", [attr("class", "row")], [text_of(|r| r)]))]),
		],
	)

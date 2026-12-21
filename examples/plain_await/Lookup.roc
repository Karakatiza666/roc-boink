import core.View
import core.Http
import html.Html exposing [attr, el, on_click, text, text_of]

# A plain layer 3 view with an await, for `{@render Lookup.view at look}` (AW11). The key
# is `id`, so "next" starts a new task. The dev server answers `/after/<ms>` after <ms>
# milliseconds (500 ms: a test writes while the task waits). The `then` part reads the
# model: a write of `n` refreshes it.
Lookup :: [].{
	Model : { id : U64, n : U64 }

	view : View(Model)
	view =
		el(
			"div",
			[attr("id", "look")],
			[
				el("button", [attr("id", "next"), on_click(|m| { ..m, id: m.id + 1 })], [text("next")]),
				el("button", [attr("id", "bump"), on_click(|m| { ..m, n: m.n + 1 })], [text("bump")]),
				Html.await(
					|m| m.id.to_str(),
					|k, io| {
						body = Http.get("/after/500").send!(io, Http.as_text)?
						Ok("${k}: ${body}")
					},
					el("p", [attr("id", "loading")], [text("Loading "), text_of(|m| m.id.to_str())]),
					|got| el("p", [attr("id", "got")], [text(got), text_of(|m| " n=${m.n.to_str()}")]),
					|e| el("p", [attr("id", "error")], [text(Str.inspect(e))]),
				),
			],
		)
}

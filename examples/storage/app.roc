app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text]
import core.Ctx
import core.Io
import core.View
import core.Stored
import core.Codec

# Storage in direct-style tasks on the web (docs/gpu/DESIGN.md 5.3, kinds 70 to 73 and 82
# to 84), tested by tests/e2e/storage_test.roc. The counter is a `Stored(U64)` in JSON, the
# keys of the late tasks are plain strings (`Codec.text`).
# - `#a` and `#b`: two tasks that start at the mount, in one turn. Each reads "n" and
#   writes n + 1. A storage call does not wait, so no task runs between the read and the
#   write of another: they give 1 and 2, and "n" is 2.
# - `#late` (in a `show`) and `#kept`: a task that waits 0.5 s, ignores the wait's
#   answer, then writes its key and ends with `Ok`. The test hides `#late` while it waits:
#   a canceled task writes nothing and settles nothing. `#kept` is not canceled, so its
#   key is written and its part shows.
# - `#ticker` (in the same `show`): a task node that sleeps for a minute. The hide cancels
#   it, and its end writes nothing: the hide is one update (TC3).
Model : { shown : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { shown: Bool.False }

counter : Stored(U64)
counter = Stored.local("n", Codec.json({}))

bump! : Str, Io({}) => Try(Str, [Canceled])
bump! = |_k, io| {
	n =
		match io.load!(counter) {
			Ok(v) => v
			Err(Canceled) => return Err(Canceled)
			Err(_) => 0
		}
	_ = io.store!(counter, n + 1)
	Ok((n + 1).to_str())
}

# Write `key` after a wait, whatever the wait answered (a canceled task's wait gives
# `Canceled` at once, and this task goes on to the write), and end with `Ok`. A canceled
# task settles nothing, whatever its result (TC3): the host drops its settle.
write_after! : Str, Io({}) => Try(Str, [Canceled])
write_after! = |key, io| {
	_ = io.get_text!("/after/500")
	_ = io.store!(Stored.local(key, Codec.text), "written")
	Ok(key)
}

shows : Str, Str -> View(Model)
shows = |id, k| el("p", [attr("id", id)], [text(k)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "show"), on_click(|m| { ..m, shown: Bool.True })], [text("show")]),
			el("button", [attr("id", "hide"), on_click(|m| { ..m, shown: Bool.False })], [text("hide")]),
			Html.await(|_| "a", bump!, text("a..."), |v| shows("a", v), |_| text("a failed")),
			Html.await(|_| "b", bump!, text("b..."), |v| shows("b", v), |_| text("b failed")),
			Html.show(|m| m.shown, el("section", [], [el("i", [attr("id", "ticker")], [text("tick"), Html.task("tick", |io| io.sleep!(60000))]), Html.await(|_| "late", write_after!, el("i", [attr("id", "late-wait")], [text("late...")]), |v| shows("late", v), |_| text("late failed"))])),
			Html.await(|_| "kept", write_after!, text("kept..."), |v| shows("kept", v), |_| text("kept failed")),
		],
	)

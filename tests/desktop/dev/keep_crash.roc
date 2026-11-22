app [Model, init!, view, keep] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Dev mode level 3, D4c-1 (docs/DEV-MODEL-KEEP.md 8; tests/desktop/dev/keep-crash-*.txt):
# a crash in the app's `keep.save` or `keep.load` must not end the app. The host runs both
# on a fiber; a crash there is "model not saved: crashed (...)" (the state file is still
# written, the app exits 0) or "model not kept: crashed (...)" (a fresh start and the
# notice). `boom` picks what fails: "save" crashes the save; "load" crashes the load of
# the model saved with it; "overflow" overflows the load's stack (a guard hit on the
# fiber).
Model : { count : U64, boom : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0, boom: "" }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "inc"), Html.on_click(|m| { ..m, count: m.count + 1 })], [text_of(|m| "count ${m.count.to_str()}")]),
			el("button", [attr("id", "boom-save"), Html.on_click(|m| { ..m, boom: "save" })], [text("crash the save")]),
			el("button", [attr("id", "boom-load"), Html.on_click(|m| { ..m, boom: "load" })], [text("crash the load")]),
			el("button", [attr("id", "boom-overflow"), Html.on_click(|m| { ..m, boom: "overflow" })], [text("overflow the load")]),
			el("span", [attr("id", "boom")], [text_of(|m| "boom ${m.boom}")]),
		],
	)

# Not a tail call: each level keeps a frame, so a large `n` overflows any stack.
depth : U64 -> U64
depth = |n| if n == 0 0 else 1 + depth(n - 1)

save : Model -> Try(Str, Str)
save = |m|
	if m.boom == "save" {
		crash "keep.save crashed on purpose"
	} else {
		Json.to_str_try(m).map_err(Str.inspect)
	}

load : Str, Model -> Try(Model, Str)
load = |text, _fresh| {
	m : Model
	m = Json.parse(text).map_err(Str.inspect)?
	if m.boom == "load" {
		crash "keep.load crashed on purpose"
	} else if m.boom == "overflow" {
		Ok({ ..m, count: depth(1_000_000_000) })
	} else {
		Ok(m)
	}
}

keep : { save : Model -> Try(Str, Str), load : Str, Model -> Try(Model, Str) }
keep = { save, load }

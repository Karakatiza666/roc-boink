app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, show, text, text_of]
import core.View
import core.Ctx

# KB4: keys scroll the page and a scrolling box, the focused element is scrolled into view,
# and a scrolling box with no focusable child is a Tab stop, as in Chromium
# (tests/parity/specs/key_scroll.scm, on the web and Blitz hosts). Every box has a fixed
# place and size, so the scroll offsets are the same on both hosts: the page is 4000 px
# tall in a body with 8 px margins.
Model : { box : Str, buttons : Str, guard : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { box: "0", buttons: "0", guard: Bool.False }

# The scroll offset of a box: its scroll event gives "TOP HEIGHT".
top : Str -> Str
top = |data| data.split_on(" ").first() ?? "?"

at : Str -> Str
at = |place| "position:absolute;margin:0;box-sizing:border-box;${place}"

line : View(Model)
line = el("div", [attr("style", "height:20px;line-height:20px")], [text("line")])

view : View(Model)
view =
	el(
		"main",
		[attr("style", "position:relative;height:4000px;margin:0")],
		[
			el("button", [attr("id", "a"), attr("style", at("top:0;left:0;height:30px"))], [text("a")]),
			# A box with no focusable child: a Tab stop.
			el(
				"div",
				[attr("id", "box"), attr("style", at("top:40px;left:0;width:200px;height:100px;overflow:auto")), Html.on("scroll", |data, m| { ..m, box: top(data) })],
				List.repeat(line, 40),
			),
			# A box with buttons in it: not a Tab stop; the keys on a button scroll it.
			el(
				"div",
				[attr("id", "buttons"), attr("style", at("top:40px;left:300px;width:200px;height:100px;overflow:auto")), Html.on("scroll", |data, m| { ..m, buttons: top(data) })],
				[el("button", [attr("id", "in1"), attr("style", "display:block;margin:0;padding:0;border:1px solid;box-sizing:border-box;height:20px;line-height:18px;font-size:12px")], [text("in1")])]
					.concat(List.repeat(line, 40))
					.concat([el("button", [attr("id", "in2"), attr("style", "display:block;margin:0;padding:0;border:1px solid;box-sizing:border-box;height:20px;line-height:18px;font-size:12px")], [text("in2")])]),
			),
			el("input", [attr("id", "field"), attr("style", at("top:160px;left:0;width:150px;height:24px"))], []),
			el("p", [attr("id", "box-top"), attr("style", at("top:200px;left:0"))], [text_of(|m| "box ${m.box}")]),
			el("p", [attr("id", "buttons-top"), attr("style", at("top:230px;left:0"))], [text_of(|m| "buttons ${m.buttons}")]),
			# A key subscription that prevents ArrowDown and PageDown, while #guard says so.
			el("button", [attr("id", "guard"), attr("style", at("top:260px;left:0;height:30px")), on_click(|m| { ..m, guard: !m.guard })], [text_of(|m| if m.guard "keys are prevented" else "keys are not prevented")]),
			show(|m| m.guard, Html.keyboard("keydown", ["ArrowDown", "PageDown"], Bool.True, |_, m| m)),
			el("button", [attr("id", "far"), attr("style", at("top:2000px;left:0;height:30px"))], [text("far")]),
		],
	)

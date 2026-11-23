app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import html.Html exposing [attr, el, text, text_of, class_of, on_click, show]
import core.View
import core.Ctx
import "anim_tw.css" as tw : Str

# Desktop work queue Q8 (docs/ANIMATION_DESIGN.md 8, steps A0 to A3; docs/gpu/blitz-design.md
# 12): CSS transitions and animations on the desktop.
#
# - A0, the clock (anim_clock.txt): `#t1` transitions its opacity (1 s, linear) when `#go`
#   toggles its class; `#a1` runs `@keyframes fadein` (1 s) from the start. The harness's
#   virtual clock moves with `advance`.
# - A1, `prefers-reduced-motion` (anim_motion.txt): `#rm` is red under `reduce`, green
#   under `no-preference`; `#tw-motion` uses Tailwind's `motion-safe:` and `motion-reduce:`.
# - A2, `@starting-style` (anim_starting.txt): `#s1` (plain CSS) and `#s2` (Tailwind v4
#   `starting:opacity-0`) are shown by `#show` and fade in from 0.
# - A3, events (anim_events.txt): the `transitionend` and `animationend` handlers of `#t1`
#   and `#a1`, and a `transitionrun` handler on their parent (the events bubble), append to
#   the log shown in `#log`.
#
# anim_tw.css is Tailwind v4.3.5's output for this file (scripts/tailwind.sh -i
# tests/desktop/queue/anim_tw_in.css -o tests/desktop/queue/anim_tw.css).
Model : { on : Bool, shown : Bool, log : List(Str) }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: Bool.False, shown: Bool.False, log: [] }

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\.box { width: 100px; height: 20px; background: rgb(0, 0, 255); }
	\\#t1 { opacity: 0.2; transition: opacity 1000ms linear; }
	\\#t1.on { opacity: 1; }
	\\#a1 { animation: fadein 1000ms linear 1 forwards; }
	\\@keyframes fadein { from { opacity: 0 } to { opacity: 1 } }
	\\#s1 { opacity: 1; transition: opacity 1000ms linear; }
	\\@starting-style { #s1 { opacity: 0; } }
	\\#rm { color: rgb(0, 0, 0); }
	\\@media (prefers-reduced-motion: reduce) { #rm { color: rgb(255, 0, 0); } }
	\\@media (prefers-reduced-motion: no-preference) { #rm { color: rgb(0, 128, 0); } }

note : Str -> (Str, Model -> Model)
note = |what| |_ev, m| { ..m, log: m.log.append(what) }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(tw)]),
			el("style", [], [text(css)]),
			el("button", [attr("id", "go"), on_click(|m| { ..m, on: !m.on })], [text("go")]),
			el("button", [attr("id", "show"), on_click(|m| { ..m, shown: !m.shown })], [text("show")]),
			el(
				"div",
				[attr("id", "boxes"), Html.on("transitionrun", note("run"))],
				[
					el("div", [attr("id", "t1"), class_of(|m| if m.on "box on" else "box"), Html.on("transitionend", note("t1 end")), Html.on("transitioncancel", note("t1 cancel"))], []),
					el("div", [attr("id", "a1"), attr("class", "box"), Html.on("animationstart", note("a1 start")), Html.on("animationend", note("a1 end"))], []),
				],
			),
			show(
				|m| m.shown,
				el(
					"div",
					[],
					[
						el("div", [attr("id", "s1"), attr("class", "box")], []),
						el("div", [attr("id", "s2"), attr("class", "box transition-opacity duration-1000 ease-linear starting:opacity-0")], []),
					],
				),
			),
			el("p", [attr("id", "rm")], [text("rm")]),
			el("p", [attr("id", "tw-motion"), attr("class", "motion-safe:text-green-700 motion-reduce:text-red-700")], [text("tw")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
		],
	)

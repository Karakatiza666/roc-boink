app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, class_of, on_click, show]
import core.View
import core.Ctx
import "anim_tw.css" as tw : Str

# The animation parity test (docs/ANIMATION_DESIGN.md 8.2; desktop work queue Q8 and Q14): one
# app on two hosts, held to the same exact values by one set of specs, tests/parity/specs/anim_*.scm,
# which the web and Blitz spec runners run on this app (zig build spec-web, spec-blitz).
# anim_blitz.roc is the same app on the Blitz platform (only the platform line differs), for
# the animation window check of scripts/blitz.sh. A wrapper per animated element logs all
# eight event kinds with their event data into `#all`.
#
# - A0, the clock (anim_clock.scm): `#t1` transitions its opacity (1 s, linear) when `#go`
#   toggles its class; `#a1` runs `@keyframes fadein` (1 s) from the start. The harness's
#   virtual clock moves with `advance`.
# - A1, `prefers-reduced-motion` (anim_motion.scm): `#rm` is red under `reduce`, green
#   under `no-preference`; `#tw-motion` uses Tailwind's `motion-safe:` and `motion-reduce:`.
# - A2, `@starting-style` (anim_starting.scm): `#s1` (plain CSS) and `#s2` (Tailwind v4
#   `starting:opacity-0`) are shown by `#show` and fade in from 0; so does the `::before`
#   of `#s3` (Q8b: a pseudo-element's own starting style).
# - A3, events (anim_events.scm): the `transitionend` and `animationend` handlers of `#t1`
#   and `#a1`, and a `transitionrun` handler on their parent (the events bubble), append to
#   the log shown in `#log`.
# - Q8a, an animation and a transition on one property (anim_mix.scm): `#m1` (plain CSS) has
#   `transition: opacity` and gets `@keyframes fadein` from `#mix`; `#m2` has Tailwind's
#   `transition` and gets `animate-bounce` (transform). The animation's values start no
#   transition (CSS Transitions 1 3); the `transitionrun` handler of `#mixes` logs any.
#   Q8d: `#m3::before` has the same `transition` and gets the same fade (a pseudo-element
#   is an owning element of transitions too).
# - Q8c, harness timing (anim_timing.scm): `until` moves the animation clock; `#jump`
#   scrolls to `#end` smoothly (`scroll-behavior: smooth`, Blitz's own animation, on real
#   time).
#
# anim_tw.css is Tailwind v4.3.5's output for this app (scripts/tailwind.sh -i
# tests/parity/anim/anim_tw_in.css -o tests/parity/anim/anim_tw.css).
Model : { on : Bool, shown : Bool, mix : Bool, log : List(Str), all : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: Bool.False, shown: Bool.False, mix: Bool.False, log: [], all: [] }

css : Str
css =
	\\html { scroll-behavior: smooth; }
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\#spacer { height: 1000px; }
	\\.box { width: 100px; height: 20px; background: rgb(0, 0, 255); }
	\\#t1 { opacity: 0.2; transition: opacity 1000ms linear; }
	\\#t1.on { opacity: 1; }
	\\#a1 { animation: fadein 1000ms linear 1 forwards; }
	\\@keyframes fadein { from { opacity: 0 } to { opacity: 1 } }
	\\#s1 { opacity: 1; transition: opacity 1000ms linear; }
	\\@starting-style { #s1 { opacity: 0; } }
	\\#s3::before { content: ""; display: block; width: 50px; height: 10px; background: rgb(255, 0, 0); opacity: 1; transition: opacity 1000ms linear; }
	\\@starting-style { #s3::before { opacity: 0; } }
	\\#m1 { opacity: 1; transition: opacity 300ms linear; }
	\\#m1.run { animation: fadein 1000ms linear; }
	\\#m3::before { content: ""; display: block; height: 0; opacity: 1; transition: opacity 300ms linear; }
	\\#m3.run::before { animation: fadein 1000ms linear; }
	\\#all, #by-element { position: fixed; top: 0; left: 0; width: 1px; height: 1px; overflow: hidden; }
	\\#log { height: 48px; overflow: hidden; }
	\\#rm { color: rgb(0, 0, 0); }
	\\@media (prefers-reduced-motion: reduce) { #rm { color: rgb(255, 0, 0); } }
	\\@media (prefers-reduced-motion: no-preference) { #rm { color: rgb(0, 128, 0); } }

# A3w: a wrapper per animated element logs all eight event kinds into #all (bubbled), each
# with its event data: the property or animation name, then " ::before" for a pseudo-element.
kinds : List(Str)
kinds = ["transitionrun", "transitionstart", "transitionend", "transitioncancel", "animationstart", "animationend", "animationiteration", "animationcancel"]

# The same log, each element's own events in the order they came, the elements in tree order.
# Chromium sends the events of one frame in the order of its elements' heap addresses, not in
# tree order (Blink's AnimationTimeline::ServiceAnimations sorts by kPointerOrder), so `#all`'s
# order across elements in one frame changes with the page's history. `#by-element` does not.
by_element : List(Str) -> Str
by_element = |all| Str.join_with(["t1", "a1", "m1", "m2", "m3", "s1", "s2", "s3"].join_map(|n| all.keep_if(|e| e.starts_with("${n} "))), ", ")

wrap : Str, View(Model) -> View(Model)
wrap = |name, child| el("div", kinds.map(|k| Html.on(k, |ev, m| { ..m, all: m.all.append("${name} ${k} ${ev}") })), [child])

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
			el("button", [attr("id", "mix"), on_click(|m| { ..m, mix: !m.mix })], [text("mix")]),
			el("button", [attr("id", "show"), on_click(|m| { ..m, shown: !m.shown })], [text("show")]),
			el(
				"div",
				[attr("id", "boxes"), Html.on("transitionrun", note("run"))],
				[
					wrap("t1", el("div", [attr("id", "t1"), class_of(|m| if m.on "box on" else "box"), Html.on("transitionend", note("t1 end")), Html.on("transitioncancel", note("t1 cancel"))], [])),
					wrap("a1", el("div", [attr("id", "a1"), attr("class", "box"), Html.on("animationstart", note("a1 start")), Html.on("animationend", note("a1 end"))], [])),
				],
			),
			el(
				"div",
				[attr("id", "mixes"), Html.on("transitionrun", note("mix run"))],
				[
					wrap("m1", el("div", [attr("id", "m1"), class_of(|m| if m.mix "box run" else "box")], [])),
					wrap("m2", el("div", [attr("id", "m2"), class_of(|m| if m.mix "box transition animate-bounce" else "box transition")], [])),
					wrap("m3", el("div", [attr("id", "m3"), class_of(|m| if m.mix "run" else "")], [])),
				],
			),
			show(
				|m| m.shown,
				el(
					"div",
					[],
					[
						wrap("s1", el("div", [attr("id", "s1"), attr("class", "box")], [])),
						wrap("s2", el("div", [attr("id", "s2"), attr("class", "box transition-opacity duration-1000 ease-linear starting:opacity-0")], [])),
						wrap("s3", el("div", [attr("id", "s3"), Html.on("transitionrun", note("s3 run"))], [])),
					],
				),
			),
			el("p", [attr("id", "rm")], [text("rm")]),
			el("p", [attr("id", "tw-motion"), attr("class", "motion-safe:text-green-700 motion-reduce:text-red-700")], [text("tw")]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
			el("p", [attr("id", "all")], [text_of(|m| Str.join_with(m.all, ", "))]),
			el("p", [attr("id", "by-element")], [text_of(|m| by_element(m.all))]),
			el("a", [attr("id", "jump"), attr("href", "#end")], [text("jump")]),
			el("div", [attr("id", "spacer")], []),
			el("p", [attr("id", "end")], [text("end")]),
		],
	)

import Attr

## The spec of a transition (docs/ANIMATION_DESIGN.md 3.3): a short string that
## `Anim.transition`, `Anim.intro` and `Anim.outro` put in a static attribute
## (`data-boink-t`, `data-boink-in`, `data-boink-out`). The host reads it when the
## block of the element mounts after the first render (the intro) or goes (the outro:
## the host keeps the nodes until it ended). No Roc call at run time, and the static
## render keeps the attribute. The names are an engine contract, not HTML, so these
## calls are in core; the boink directives `transition:`, `in:` and `out:` lower to them
## (packages/core/boink.zon, docs/BOINK_SCHEMA.md 12).
Anim :: { spec : Str }.{

	## The Tailwind kind: the host sets Headless UI v2's phase attributes and the app's
	## CSS does the motion. Entering: `data-closed data-enter data-transition`, then no
	## `data-closed` (so the element's CSS transitions run from its closed style), and no
	## `data-enter data-transition` when they end. Leaving: `data-leave data-transition`,
	## then `data-closed`; the nodes go when no animation runs under them. With
	## Tailwind: `class("transition duration-200 data-closed:opacity-0 data-leave:duration-150
	## motion-reduce:transition-none")`. Reduced motion follows the app's CSS.
	## Like every kind, a function of an options record (`css` has no options).
	css : {} -> Anim
	css = |{}| { spec: "css" }

	## The built-in kinds (docs/ANIMATION_DESIGN.md 3.2, 8.5): the host plays keyframes from the
	## spec (the closed state; the open state is the element's own style), `fill: both`. Each kind
	## is a function of an options record whose fields all have a default, so `fade({})` and
	## `fade({ duration: 200 })` work. Common fields: `duration` and `delay` (ms), `easing` (a CSS
	## easing; the spec keeps it without spaces). Lengths are px. The spec has every field:
	## `fade duration=400 delay=0 easing=linear`. Under reduced motion the host plays no built-in
	## (it is instant), except after `.always()`.
	Fade := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear" }

	## Opacity from 0.
	fade : Fade -> Anim
	fade = |o| { spec: "fade ${timing(o.duration, o.delay, o.easing)}" }

	Fly := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)", x : Dec ?? 0, y : Dec ?? 0, opacity : Dec ?? 0 }

	## From `translate(x, y)` and `opacity`.
	fly : Fly -> Anim
	fly = |o| { spec: "fly ${timing(o.duration, o.delay, o.easing)} x=${num(o.x)} y=${num(o.y)} opacity=${num(o.opacity)}" }

	Slide := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)", axis : [X, Y] ?? Y }

	## From size 0 on the axis (height, or width with `X`): the size, its paddings, margins and
	## borders, with `overflow: hidden`. The host measures the open size when it plays.
	slide : Slide -> Anim
	slide = |o| {
		axis = match o.axis {
			X => "x"
			Y => "y"
		}
		{ spec: "slide ${timing(o.duration, o.delay, o.easing)} axis=${axis}" }
	}

	Scale := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)", start : Dec ?? 0, opacity : Dec ?? 0 }

	## From `scale(start)` and `opacity`.
	scale : Scale -> Anim
	scale = |o| { spec: "scale ${timing(o.duration, o.delay, o.easing)} start=${num(o.start)} opacity=${num(o.opacity)}" }

	Blur := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.65, 0, 0.35, 1)", amount : Dec ?? 5, opacity : Dec ?? 0 }

	## From `blur(amount)` and `opacity`.
	blur : Blur -> Anim
	blur = |o| { spec: "blur ${timing(o.duration, o.delay, o.easing)} amount=${num(o.amount)} opacity=${num(o.opacity)}" }

	## The common fields of a built-in spec.
	timing : U64, U64, Str -> Str
	timing = |duration, delay, easing| "duration=${duration.to_str()} delay=${delay.to_str()} easing=${easing.replace_each(" ", "")}"

	## A number of a built-in spec: no ".0" after a whole number (`20`, `0.5`, `-12.5`).
	num : Dec -> Str
	num = |d| d.to_str().drop_suffix(".0")

	## A built-in also plays under reduced motion (decision 4 of docs/ANIMATION_DESIGN.md 8.1:
	## instant by default, an opt-out per transition). The token `always` comes before `global`,
	## which stays the last token. No effect on `css`: its CSS decides.
	always : Anim -> Anim
	always = |a|
		if a.spec.starts_with("css") or a.spec.contains(" always") a
		else if a.spec.ends_with(" global") { spec: "${a.spec.drop_suffix(" global")} always global" }
		else { spec: "${a.spec} always" }

	## Global: the transition also plays when a parent block mounts or goes, not only
	## the element's own block. The host reads `global` as the last token of the spec.
	global : Anim -> Anim
	global = |a| if a.spec.ends_with(" global") a else { spec: "${a.spec} global" }

	## The spec as the host reads it.
	text : Anim -> Str
	text = |a| a.spec

	## The intro and the outro of an element (docs/ANIMATION_DESIGN.md 3.3): the intro
	## plays when the element's own block (its `show` part, `switch` branch or `each`
	## item) mounts after the first render, the outro when that block goes; the host
	## keeps the block's nodes, frozen, until the outro ended. With `Anim.css({})` the
	## app's CSS does the motion. A static attribute (`data-boink-t`), so the static
	## render and the render law see it. The `.boink` form is `transition:css`.
	transition : Anim -> Attr(s)
	transition = |a| Static("data-boink-t", a.text())

	## The intro only (`data-boink-in`); `.boink`: `in:css`.
	intro : Anim -> Attr(s)
	intro = |a| Static("data-boink-in", a.text())

	## The outro only (`data-boink-out`); `.boink`: `out:css`.
	outro : Anim -> Attr(s)
	outro = |a| Static("data-boink-out", a.text())
}

expect Anim.css({}).text() == "css"
expect Anim.css({}).global().text() == "css global"
expect Anim.css({}).global().global().text() == "css global"

# The built-in kinds (8.5): every field, in a fixed order; defaults when the record is empty.
expect Anim.fade({}).text() == "fade duration=400 delay=0 easing=linear"
expect Anim.fade({ duration: 200, delay: 50, easing: "cubic-bezier(0.2, 0, 0, 1)" }).text() == "fade duration=200 delay=50 easing=cubic-bezier(0.2,0,0,1)"
expect Anim.fly({}).text() == "fly duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) x=0 y=0 opacity=0"
expect Anim.fly({ x: -12.5, y: 20, opacity: 0.5 }).text() == "fly duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) x=-12.5 y=20 opacity=0.5"
expect Anim.slide({}).text() == "slide duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) axis=y"
expect Anim.slide({ axis: X, duration: 200 }).text() == "slide duration=200 delay=0 easing=cubic-bezier(0.33,1,0.68,1) axis=x"
expect Anim.scale({}).text() == "scale duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) start=0 opacity=0"
expect Anim.scale({ start: 0.5, opacity: 0.25 }).text() == "scale duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) start=0.5 opacity=0.25"
expect Anim.blur({}).text() == "blur duration=400 delay=0 easing=cubic-bezier(0.65,0,0.35,1) amount=5 opacity=0"
expect Anim.blur({ amount: 10, opacity: 1 }).text() == "blur duration=400 delay=0 easing=cubic-bezier(0.65,0,0.35,1) amount=10 opacity=1"
# `always` before `global` (the engine reads `global` as the last token), once.
expect Anim.fade({}).always().text() == "fade duration=400 delay=0 easing=linear always"
expect Anim.fade({}).global().always().text() == "fade duration=400 delay=0 easing=linear always global"
expect Anim.css({}).global().always().text() == "css global"
expect Anim.fade({}).always().global().always().text() == "fade duration=400 delay=0 easing=linear always global"

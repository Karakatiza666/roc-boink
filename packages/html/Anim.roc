import core.Attr
import core.AnimSpec

## The CSS animation engine (docs/ANIMATION_ENGINES.md 2, 3, 4): the default engine of the
## `html` frontend, on the web and the desktop host. An `Anim` is a spec text that
## `Anim.transition`, `Anim.intro`, `Anim.outro` and `Anim.animate` put in a static attribute
## (`data-boink-t`, `-in`, `-out`, `-animate`). The host plays it; there is no Roc call at run
## time. A distinct nominal type: a value of another engine (or of `core.Anim`) is a type error
## here. The built-ins are written on the generic calls `between`, `keyframes`, `move`,
## `move_between` and `measured`, as a user transition is.
Anim :: { spec : Str }.{

	## Timing fields of the generic calls: `duration` and `delay` in ms, `easing` a CSS easing.
	## The easing is of the whole play: frames from `between` and `keyframes` are exact, so a
	## curve that is affine in `t` (all the built-ins) has Svelte's values at each time.

	## The Tailwind kind: the host sets Headless UI v2's phase attributes and the app's CSS does
	## the motion (docs/ANIMATION_DESIGN.md 8.3). `always` has no effect on it.
	css : {} -> Anim
	css = |{}| { spec: "css" }

	## Two states: `closed` (CSS declarations at `t` 0) and `open` (at `t` 1; empty: the
	## element's own style). The intro plays from closed to open, the outro back, with the easing.
	## Exact: 1 or 2 keyframes. `between({ closed: "opacity: 0" })` is `fade`.
	Between := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", closed : Str, open : Str ?? "" }

	between : Between -> Anim
	between = |o| {
		open = if o.open.trim() == "" [] else [(1, o.open)]
		keyframes({ duration: o.duration, delay: o.delay, easing: o.easing, frames: [(0, o.closed)].concat(open) })
	}

	## Frames as given: `(t, declarations)`, `t` from 0 to 1 (`(0.6, "opacity: 0.8")` is `60%`).
	## A missing `t` 0 or 1 is the element's own style. Exact (no samples).
	Keyframes := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", frames : List((Dec, Str)) }

	keyframes : Keyframes -> Anim
	keyframes = |o| { spec: wire(o.duration, o.delay, o.easing, o.frames.map(|(t, s)| (t, AnimSpec.style(s)))) }

	## The CSS text of a value that the host reads from the element before the play:
	## `measured("height")` is `var(--boink-m-height)`, the element's computed height. For the
	## open state of a size (`slide`).
	measured : Str -> Str
	measured = |prop| "var(--boink-m-${prop})"

	## The symbolic FLIP delta of `move` and `move_between` (docs/ANIMATION_ENGINES.md 4): CSS
	## text that the host binds per moved element. `dx`, `dy`: the old place minus the new one,
	## a length in px. `sx`, `sy`: the old size over the new size, a number. Arithmetic on them is
	## `calc()`: `"calc(${d.dx} * 0.5)"`.
	Delta : { dx : Str, dy : Str, sx : Str, sy : Str }

	delta : Delta
	delta = { dx: "var(--boink-dx)", dy: "var(--boink-dy)", sx: "var(--boink-sx)", sy: "var(--boink-sy)" }

	## A user `animate:` function (Svelte's `css(t, u)` with the delta): `css(t, u, d)` gives the
	## style at `t` (0 is the old place, 1 the new one; `u` is `1 - t`), `d` is `delta`. It is
	## called 26 times when the view is built; the host binds the delta and plays the frames,
	## added to the element's own transform. For `Anim.animate`.
	Move := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", css : (Dec, Dec, Delta -> Str) }

	move : Move -> Anim
	move = |o| { spec: wire(o.duration, o.delay, o.easing, AnimSpec.sample(|t, u| AnimSpec.style((o.css)(t, u, delta)))) }

	## The exact form of `move`: `closed(d)` is the style at the old place, the new place is the
	## element's own style. `flip` is `move_between` with a translate and a scale.
	MoveBetween := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", closed : (Delta -> Str) }

	move_between : MoveBetween -> Anim
	move_between = |o| keyframes({ duration: o.duration, delay: o.delay, easing: o.easing, frames: [(0, (o.closed)(delta))] })

	## Your own keyframes (docs/ANIMATION_DESIGN.md 8.5.7): `css(t, u)` sampled 26 times when the
	## view is built (`t` = 0, 0.04, ... 1). For a curve that is not affine in `t`; else
	## `between` or `keyframes` are exact and shorter. The spec text is the one of `core.Anim.custom`.
	Custom := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", css : (Dec, Dec -> Str) }

	custom : Custom -> Anim
	custom = |o| { spec: "custom ${AnimSpec.timing(o.duration, o.delay, o.easing)} frames=${AnimSpec.encode(AnimSpec.frames(AnimSpec.sample(o.css)))}" }

	## The built-ins (Svelte's `svelte/transition` and `svelte/animate`), each on the calls above.
	## The option records and defaults are the ones of `core.Anim`. Lengths are px. Under reduced
	## motion the host plays none of them (instant), except after `.always()`.
	Fade := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear" }

	## Opacity from 0.
	fade : Fade -> Anim
	fade = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: "opacity: 0" })

	Fly := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)", x : Dec ?? 0, y : Dec ?? 0, opacity : Dec ?? 0 }

	## From `translate(x, y)` and `opacity`.
	fly : Fly -> Anim
	fly = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: "transform: translate(${num(o.x)}px, ${num(o.y)}px); opacity: ${num(o.opacity)}" })

	Slide := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)", axis : [X, Y] ?? Y }

	## From size 0 on the axis (height, or width with `X`): the size, its paddings, margins and
	## borders, with `overflow: hidden`. The open state is measured when the host plays.
	slide : Slide -> Anim
	slide = |o| {
		ps = match o.axis {
			X => ["width", "padding-left", "padding-right", "margin-left", "margin-right", "border-left-width", "border-right-width"]
			Y => ["height", "padding-top", "padding-bottom", "margin-top", "margin-bottom", "border-top-width", "border-bottom-width"]
		}
		state = |value| Str.join_with(ps.map(|p| "${p}: ${value(p)}").concat(["overflow: hidden"]), "; ")
		between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: state(|_p| "0px"), open: state(measured) })
	}

	Scale := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)", start : Dec ?? 0, opacity : Dec ?? 0 }

	## From `scale(start)` and `opacity`.
	scale : Scale -> Anim
	scale = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: "transform: scale(${num(o.start)}); opacity: ${num(o.opacity)}" })

	Blur := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.65, 0, 0.35, 1)", amount : Dec ?? 5, opacity : Dec ?? 0 }

	## From `blur(amount)` and `opacity`.
	blur : Blur -> Anim
	blur = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: "filter: blur(${num(o.amount)}px); opacity: ${num(o.opacity)}" })

	Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)" }

	## FLIP (docs/ANIMATION_DESIGN.md 4.5, 8.6), for `Anim.animate` on the root element of a keyed
	## `each` item: each item that changed its place or size moves from the old one. A fixed
	## duration (Svelte's default depends on the distance).
	flip : Flip -> Anim
	flip = |o| move_between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: |d| "transform: translate(${d.dx}, ${d.dy}) scale(${d.sx}, ${d.sy})" })

	## Also plays under reduced motion (decision 4 of docs/ANIMATION_DESIGN.md 8.1). The token
	## `always` comes before `global`. No effect on `css`: its CSS decides.
	always : Anim -> Anim
	always = |a| if a.spec.starts_with("css") a else { spec: AnimSpec.always(a.spec) }

	## Also plays when a parent block mounts or goes, not only the element's own block.
	global : Anim -> Anim
	global = |a| { spec: AnimSpec.global(a.spec) }

	## The spec as the host reads it.
	text : Anim -> Str
	text = |a| a.spec

	## The intro and the outro of an element (`data-boink-t`; `.boink`: `transition:fade`).
	transition : Anim -> Attr(s)
	transition = |a| Static("data-boink-t", a.spec)

	## The intro only (`data-boink-in`; `.boink`: `in:fade`).
	intro : Anim -> Attr(s)
	intro = |a| Static("data-boink-in", a.spec)

	## The outro only (`data-boink-out`; `.boink`: `out:fade`).
	outro : Anim -> Attr(s)
	outro = |a| Static("data-boink-out", a.spec)

	## The FLIP mark of a keyed `each` item (`data-boink-animate`; `.boink`: `animate:flip`).
	animate : Anim -> Attr(s)
	animate = |a| Static("data-boink-animate", a.spec)

	## The wire of the generic kind: `keyframes duration=D delay=D easing=E frames=F`.
	wire : U64, U64, Str, List((Dec, Str)) -> Str
	wire = |duration, delay, easing, frames| "keyframes ${AnimSpec.timing(duration, delay, easing)} frames=${AnimSpec.encode(AnimSpec.frames(frames))}"

	num : Dec -> Str
	num = |d| AnimSpec.num(d)
}

# The built-ins: the spec texts of the `#gen` part of E1 (tests/parity/builtin/builtin_web.roc).
expect Anim.fade({ duration: 200 }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}"
expect Anim.slide({ duration: 200, easing: "linear" }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{height:0px;padding-top:0px;padding-bottom:0px;margin-top:0px;margin-bottom:0px;border-top-width:0px;border-bottom-width:0px;overflow:hidden}100%25{height:var(--boink-m-height);padding-top:var(--boink-m-padding-top);padding-bottom:var(--boink-m-padding-bottom);margin-top:var(--boink-m-margin-top);margin-bottom:var(--boink-m-margin-bottom);border-top-width:var(--boink-m-border-top-width);border-bottom-width:var(--boink-m-border-bottom-width);overflow:hidden}"
expect Anim.flip({ duration: 200, easing: "linear" }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}"

# The defaults and options of each built-in (the records of core.Anim).
expect Anim.fade({}).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}"
expect Anim.fade({ duration: 200, delay: 50, easing: "cubic-bezier(0.2, 0, 0, 1)" }).text() == "keyframes duration=200 delay=50 easing=cubic-bezier(0.2,0,0,1) frames=0%25{opacity:0}"
expect Anim.fade({ easing: "linear(0, 0.25 50%, 1)" }).text() == "keyframes duration=400 delay=0 easing=linear(0,0.25%2050%25,1) frames=0%25{opacity:0}"
expect Anim.fly({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(0px,0px);opacity:0}"
expect Anim.fly({ x: -12.5, y: 20, opacity: 0.5 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(-12.5px,20px);opacity:0.5}"
expect Anim.slide({}).text().starts_with("keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{height:0px;")
expect Anim.slide({ axis: X }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{width:0px;padding-left:0px;padding-right:0px;margin-left:0px;margin-right:0px;border-left-width:0px;border-right-width:0px;overflow:hidden}100%25{width:var(--boink-m-width);padding-left:var(--boink-m-padding-left);padding-right:var(--boink-m-padding-right);margin-left:var(--boink-m-margin-left);margin-right:var(--boink-m-margin-right);border-left-width:var(--boink-m-border-left-width);border-right-width:var(--boink-m-border-right-width);overflow:hidden}"
expect Anim.scale({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:scale(0);opacity:0}"
expect Anim.scale({ start: 0.5, opacity: 0.25 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:scale(0.5);opacity:0.25}"
expect Anim.blur({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.65,0,0.35,1) frames=0%25{filter:blur(5px);opacity:0}"
expect Anim.blur({ amount: 10, opacity: 1 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.65,0,0.35,1) frames=0%25{filter:blur(10px);opacity:1}"
expect Anim.flip({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}"

# The generic calls.
expect Anim.between({ closed: "opacity: 0", open: "opacity: 0.5" }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}100%25{opacity:0.5}"
expect Anim.between({ duration: 100, closed: "color: rgb(0, 0, 0)", open: " " }).text() == "keyframes duration=100 delay=0 easing=linear frames=0%25{color:rgb(0,0,0)}"
expect Anim.keyframes({ duration: 300, frames: [(0, "opacity: 0"), (0.6, "opacity: 1; transform: scale(1.1)"), (1, "transform: scale(1)")] }).text() == "keyframes duration=300 delay=0 easing=linear frames=0%25{opacity:0}60%25{opacity:1;transform:scale(1.1)}100%25{transform:scale(1)}"
expect Anim.measured("padding-top") == "var(--boink-m-padding-top)"
expect Anim.delta == { dx: "var(--boink-dx)", dy: "var(--boink-dy)", sx: "var(--boink-sx)", sy: "var(--boink-sy)" }
expect Anim.move_between({ duration: 100, closed: |d| "transform: translateX(${d.dx})" }).text() == "keyframes duration=100 delay=0 easing=linear frames=0%25{transform:translateX(var(--boink-dx))}"
expect AnimSpec.decode(Anim.move({ duration: 300, css: |_t, u, d| "transform: translate(calc(${d.dx} * ${Anim.num(u)}), calc(${d.dy} * ${Anim.num(u)}))" }).text()).starts_with("keyframes duration=300 delay=0 easing=linear frames=0%{transform:translate(calc(var(--boink-dx) * 1),calc(var(--boink-dy) * 1))}4%{transform:translate(calc(var(--boink-dx) * 0.96),")
expect Anim.move({ css: |t, _u, d| "opacity: ${Anim.num(t)}; left: ${d.sx}" }).text().ends_with("96%25{opacity:0.96;left:var(--boink-sx)}100%25{opacity:1;left:var(--boink-sx)}")
expect Anim.move({ css: |_t, _u, _d| "x: 1" }).text().split_on("}").len() == 27
expect Anim.css({}).text() == "css"

# `custom`: the text of core.Anim.custom (26 samples).
expect Anim.custom({ css: |t, _u| "opacity: ${t.to_str()}" }).text().starts_with("custom duration=400 delay=0 easing=linear frames=0%25{opacity:%200.0}4%25{opacity:%200.04}8%25{")
expect Anim.custom({ css: |t, _u| "opacity: ${t.to_str()}" }).text().ends_with("96%25{opacity:%200.96}100%25{opacity:%201.0}")
expect AnimSpec.decode(Anim.custom({ duration: 200, delay: 10, easing: "ease-in", css: |_t, u| "transform: translateX(${u.to_str()}px)" }).text()).contains("custom duration=200 delay=10 easing=ease-in frames=0%{transform: translateX(1.0px)}4%{transform: translateX(0.96px)}")

# `always` before `global`, once; none on `css`.
expect Anim.fade({}).always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always"
expect Anim.fade({}).global().always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect Anim.fade({}).always().global().always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect Anim.css({}).global().always().text() == "css global"
expect Anim.css({}).global().global().text() == "css global"
expect Anim.custom({ css: |_t, _u| "x: 1" }).global().always().text().ends_with("100%25{x:%201} always global")

# The attach functions.
expect
	match Anim.animate(Anim.flip({ duration: 300 })) {
		Static(n, v) => n == "data-boink-animate" and v == Anim.flip({ duration: 300 }).text()
		_ => Bool.False
	}
expect
	match (Anim.transition(Anim.css({})), Anim.intro(Anim.css({})), Anim.outro(Anim.css({}).global())) {
		(Static("data-boink-t", "css"), Static("data-boink-in", "css"), Static("data-boink-out", "css global")) => Bool.True
		_ => Bool.False
	}

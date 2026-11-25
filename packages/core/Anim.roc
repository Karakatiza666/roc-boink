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

	Custom := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", css : (Dec, Dec -> Str) }

	## Your own keyframes (docs/ANIMATION_DESIGN.md 3.3, 8.5.7): `css(t, u)` gives the style at
	## `t` (0 is the closed state, 1 the open state; `u` is `1 - t`), for example
	## `custom({ duration: 300, css: |t, _u| "transform: scale(${t.to_str()})" })`. It is called
	## 26 times when the view is built (`t` = 0, 0.04, ... 1); the spec carries the result as
	## one `frames=` token (a `@keyframes` body, encoded), so there is no Roc call at run time.
	## The intro plays the frames from `t` 0 to 1, the outro from 1 to 0, with the easing.
	custom : Custom -> Anim
	custom = |o| { spec: "custom ${timing(o.duration, o.delay, o.easing)} frames=${encode(frames(o.css))}" }

	Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)" }

	## FLIP (docs/ANIMATION_DESIGN.md 4.5, 8.6): for `Anim.animate` on the root element of a keyed
	## `each` item. When the list inserts, removes or moves items, each item that changed its place
	## slides from its old place to its new one (a transform, `duration` and `delay` in ms, a CSS
	## `easing`); a leaving item leaves the flow at its old place. The spec is
	## `flip duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1)`. Under reduced motion the
	## items move at once, except after `.always()`. Svelte's default duration depends on the
	## distance; here it is a fixed 400 ms, as for the other built-ins.
	flip : Flip -> Anim
	flip = |o| { spec: "flip ${timing(o.duration, o.delay, o.easing)}" }

	## The `@keyframes` body of `custom`: `0%{css(0, 1)}4%{css(0.04, 0.96)}...100%{css(1, 0)}`.
	frames : (Dec, Dec -> Str) -> Str
	frames = |style| {
		var $out = ""
		var $k = 0.0
		while $k <= 25 {
			t = $k * 0.04
			$out = "${$out}${num($k * 4)}%{${style(t, 1 - t)}}"
			$k = $k + 1
		}
		$out
	}

	## The common fields of a built-in spec. The easing loses the spaces next to `,`, `(` and
	## `)` (`cubic-bezier(0.33,1,0.68,1)`); any other space (`linear(0, 0.25 50%, 1)`) is
	## encoded, as a `%` is.
	timing : U64, U64, Str -> Str
	timing = |duration, delay, easing| "duration=${duration.to_str()} delay=${delay.to_str()} easing=${encode(tight(easing))}"

	## A CSS value without the spaces next to `,`, `(` and `)`.
	tight : Str -> Str
	tight = |s|
		s.split_on(" ").keep_if(|w| w != "").fold(
			"",
			|acc, w|
				if acc == "" or acc.ends_with(",") or acc.ends_with("(") or w.starts_with(",") or w.starts_with(")") "${acc}${w}"
				else "${acc} ${w}",
		)

	## A value of a spec, so that it is one token (docs/ANIMATION_DESIGN.md 8.5.7): each ASCII
	## byte other than a letter, a digit and `-_.,()#/:;!{}*+` becomes `%XX` (upper-case hex),
	## so a space is `%20`, a `%` is `%25`, `"` is `%22`. Other bytes stay. The hosts decode every
	## value (`decodeURIComponent` on the web). Numbers and names do not change.
	encode : Str -> Str
	encode = |s|
		Str.from_utf8_lossy(
			s.to_utf8().fold(
				[],
				|acc, b|
					if b >= 128 or keep(b) acc.append(b)
					else acc.concat(['%', hex(b // 16), hex(b % 16)]),
			),
		)

	keep : U8 -> Bool
	keep = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or "-_.,()#/:;!{}*+".to_utf8().contains(b)

	hex : U8 -> U8
	hex = |d| if d < 10 '0' + d else 'A' + d - 10

	## The inverse of `encode` (for tests; the hosts decode).
	decode : Str -> Str
	decode = |s| {
		bytes = s.to_utf8()
		var $out = []
		var $i = 0
		while $i < bytes.len() {
			b = bytes.get($i) ?? 0
			if b == '%' and $i + 2 < bytes.len() {
				$out = $out.append(unhex(bytes.get($i + 1) ?? 0) * 16 + unhex(bytes.get($i + 2) ?? 0))
				$i = $i + 3
			} else {
				$out = $out.append(b)
				$i = $i + 1
			}
		}
		Str.from_utf8_lossy($out)
	}

	unhex : U8 -> U8
	unhex = |c| if c >= 'a' c - 'a' + 10 else if c >= 'A' c - 'A' + 10 else c - '0'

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

	## The FLIP mark of a keyed `each` item (`data-boink-animate`, docs/ANIMATION_DESIGN.md 4.5):
	## put it on the root element of the item, `Anim.animate(Anim.flip({}))`. The engine tells
	## the host before the list inserts, removes or moves items; the host plays the moves. The
	## `.boink` form is `animate:flip`, allowed only on the root element of a keyed `{#each}` item.
	animate : Anim -> Attr(s)
	animate = |a| Static("data-boink-animate", a.text())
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

# D4b (8.5.7): the encoding of a value, `|always` in any order, `custom`, `linear()` easings.
expect Anim.encode("a: b; 50% (1, 2)") == "a:%20b;%2050%25%20(1,%202)"
expect Anim.decode(Anim.encode("a: b; 50% (1, 2)")) == "a: b; 50% (1, 2)"
expect Anim.decode(Anim.encode("\"<&>'=\t%%20")) == "\"<&>'=\t%%20"
expect Anim.encode("\"<&>'=") == "%22%3C%26%3E%27%3D"
expect Anim.encode("cubic-bezier(0.33,1,0.68,1)") == "cubic-bezier(0.33,1,0.68,1)"
expect Anim.decode(Anim.encode("é ü")) == "é ü"
expect Anim.decode("a%3a%3Ab") == "a::b"
expect Anim.fade({ easing: "linear(0, 0.25 50%, 1)" }).text() == "fade duration=400 delay=0 easing=linear(0,0.25%2050%25,1)"
expect Anim.fade({ easing: " cubic-bezier( 0.2 , 0, 0,1 ) " }).text() == "fade duration=400 delay=0 easing=cubic-bezier(0.2,0,0,1)"
expect Anim.fade({}).always().global().text() == "fade duration=400 delay=0 easing=linear always global"
expect Anim.custom({ css: |t, _u| "opacity: ${t.to_str()}" }).text().starts_with("custom duration=400 delay=0 easing=linear frames=0%25{opacity:%200.0}4%25{opacity:%200.04}8%25{")
expect Anim.custom({ css: |t, _u| "opacity: ${t.to_str()}" }).text().ends_with("96%25{opacity:%200.96}100%25{opacity:%201.0}")
expect Anim.frames(|t, u| "a: ${t.to_str()}; b: ${u.to_str()}").split_on("}").len() == 27
expect Anim.decode(Anim.custom({ duration: 200, delay: 10, easing: "ease-in", css: |_t, u| "transform: translateX(${u.to_str()}px)" }).text()).contains("custom duration=200 delay=10 easing=ease-in frames=0%{transform: translateX(1.0px)}4%{transform: translateX(0.96px)}")
expect Anim.custom({ css: |_t, _u| "x: 1" }).global().always().text().ends_with("100%25{x:%201} always global")

# D5 (8.6): the FLIP kind and its mark.
expect Anim.flip({}).text() == "flip duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1)"
expect Anim.flip({ duration: 200, delay: 50, easing: "linear" }).text() == "flip duration=200 delay=50 easing=linear"
expect Anim.flip({ easing: "linear(0, 0.25 50%, 1)" }).text() == "flip duration=400 delay=0 easing=linear(0,0.25%2050%25,1)"
expect Anim.flip({ duration: 200 }).always().text() == "flip duration=200 delay=0 easing=cubic-bezier(0.33,1,0.68,1) always"
expect
	match Anim.animate(Anim.flip({ duration: 300 })) {
		Static(n, v) => n == "data-boink-animate" and v == "flip duration=300 delay=0 easing=cubic-bezier(0.33,1,0.68,1)"
		_ => Bool.False
	}

import core.Attr
import core.AnimSpec

## The DVUI animation engine (docs/ANIMATION_ENGINES.md E8, design 6.3). A `Tween` is a spec
## text that the DVUI host plays at each frame, with no Roc call at run time: a linear
## interpolation between typed frames, at `easing(p)`, where the easing is a function of
## `dvui.easing` that the wire names. It is a distinct nominal type: an `html.Anim` given to
## `Tween.intro` is a type error.
##
## Wire (the shared grammar of `AnimSpec`):
## `tween duration=D delay=D easing=WORD [repeat=N|forever] [alternate=1] frames=F [always] [global]`, `F` encoded by
## `AnimSpec.encode`. `Tween.fade({})` is
## `tween duration=400 delay=0 easing=linear frames=0%25{alpha:0}`.
Tween :: { spec : Str }.{

	## The easing of the whole play: a function of `dvui.easing`, by name (the wire word is
	## the tag in lower camel case, `OutCubic` is `outCubic`).
	Easing : [Linear, InQuad, OutQuad, InOutQuad, InCubic, OutCubic, InOutCubic, InSine, OutSine, InOutSine, OutBack]

	## The wire word of an easing: the name of its function in `dvui.easing`.
	easing_wire : Easing -> Str
	easing_wire = |e|
		match e {
			Linear => "linear"
			InQuad => "inQuad"
			OutQuad => "outQuad"
			InOutQuad => "inOutQuad"
			InCubic => "inCubic"
			OutCubic => "outCubic"
			InOutCubic => "inOutCubic"
			InSine => "inSine"
			OutSine => "outSine"
			InOutSine => "inOutSine"
			OutBack => "outBack"
		}

	## A state of the node. Each field defaults to the node's own value, so a frame names
	## only what differs and `{}` is the own state. `alpha` 0 to 1 (multiplies); `dx`, `dy`
	## logical px (paint only, as a CSS translate); `mx`, `my` multiples of the FLIP delta
	## (added to `dx`, `dy`); `height`, `width` a fraction of the node's min size (layout).
	## A misspelled field is a `roc check` error at the call.
	Frame := { alpha : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, mx : Dec ?? 0, my : Dec ?? 0, height : Dec ?? 1, width : Dec ?? 1 }

	## The declarations of a frame: only the fields that differ from the own state, in field
	## order (`alpha:0;dy:20`). The own state is "".
	frame_wire : Frame -> Str
	frame_wire = |f| {
		parts = [("alpha", f.alpha, 1), ("dx", f.dx, 0), ("dy", f.dy, 0), ("mx", f.mx, 0), ("my", f.my, 0), ("height", f.height, 1), ("width", f.width, 1)]
		Str.join_with(parts.keep_if(|(_n, v, own)| v != own).map(|(n, v, _own)| "${n}:${AnimSpec.num(v)}"), ";")
	}

	## The options of `keyframes`: `frames` as (t, frame), `t` 0 to 1.
	Keyframes := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, frames : List((Dec, Frame)) }

	## A play through the frames as given. A missing `0%` or `100%` frame is the own state.
	keyframes : Keyframes -> Tween
	keyframes = |o| { spec: wire(o.duration, o.delay, o.easing, o.frames.map(|(t, f)| (t, frame_wire(f)))) }

	## The options of `between`: `closed` is the state before an intro (and after an outro),
	## `open` the state when shown (the own state when not given).
	Between := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, closed : Frame, open : Frame ?? {} }

	## A play between two frames: frame `0%` is `closed`, frame `100%` is `open` (no frame when
	## `open` is the own state).
	between : Between -> Tween
	between = |o| {
		open = frame_wire(o.open)
		body = [(0, frame_wire(o.closed))].concat(if (open == "") [] else [(1, open)])
		{ spec: wire(o.duration, o.delay, o.easing, body) }
	}

	## The options of `custom`: `frame(t, u)`, `t` 0 to 1 and `u` is `1 - t`.
	Custom := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, frame : (Dec, Dec -> Frame) }

	## A play of 26 samples of `frame(t, u)` (`AnimSpec.sample`), for a curve that is not
	## affine in `t`.
	custom : Custom -> Tween
	custom = |o| { spec: wire(o.duration, o.delay, o.easing, AnimSpec.sample(|t, u| frame_wire((o.frame)(t, u)))) }

	## The options of `fade`.
	Fade := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear }

	## Alpha from 0 (Svelte's `fade`).
	fade : Fade -> Tween
	fade = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: { alpha: 0 } })

	## The options of `fly`: the offset `x`, `y` in px and the alpha `opacity` of the closed state.
	Fly := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic, x : Dec ?? 0, y : Dec ?? 0, opacity : Dec ?? 0 }

	## An offset and alpha from the closed state (Svelte's `fly`).
	fly : Fly -> Tween
	fly = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: { alpha: o.opacity, dx: o.x, dy: o.y } })

	## The options of `slide`: `axis` `Y` (height, the default) or `X` (width).
	Slide := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic, axis : [X, Y] ?? Y }

	## The size on one axis from 0 (Svelte's `slide`; it changes the layout).
	slide : Slide -> Tween
	slide = |o| {
		# The branches are record literals of different fields: the annotation makes both a Frame.
		closed : Frame
		closed = match o.axis {
			X => { width: 0 }
			Y => { height: 0 }
		}
		between({ duration: o.duration, delay: o.delay, easing: o.easing, closed })
	}

	## The options of `flip`.
	Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic }

	## From the old place to the new one, by the FLIP delta (`mx: 1, my: 1`). For `Tween.animate`.
	flip : Flip -> Tween
	flip = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: { mx: 1, my: 1 } })

	## For `play:`: `n` passes, at least 1. A pass back (`alternate`) counts one. It replaces an
	## earlier `repeat` or `forever`.
	repeat : Tween, U64 -> Tween
	repeat = |a, n| { spec: with_word(a.spec, "repeat", if (n == 1) "" else n.to_str()) }

	## For `play:`: passes until the node goes.
	forever : Tween -> Tween
	forever = |a| { spec: with_word(a.spec, "repeat", "forever") }

	## For `play:`: each second pass plays back.
	alternate : Tween -> Tween
	alternate = |a| { spec: with_word(a.spec, "alternate", "1") }

	## The spec also plays under reduced motion. Once; before `global`.
	always : Tween -> Tween
	always = |a| { spec: AnimSpec.always(a.spec) }

	## The spec also plays when a parent block mounts or goes. Once; the last token.
	global : Tween -> Tween
	global = |a| { spec: AnimSpec.global(a.spec) }

	## The spec text.
	text : Tween -> Str
	text = |a| a.spec

	## The play in both directions (`transition:`): `data-boink-t`.
	transition : Tween -> Attr(s)
	transition = |a| Static("data-boink-t", a.spec)

	## The play when the node comes (`in:`): `data-boink-in`.
	intro : Tween -> Attr(s)
	intro = |a| Static("data-boink-in", a.spec)

	## The play when the node goes (`out:`): `data-boink-out`.
	outro : Tween -> Attr(s)
	outro = |a| Static("data-boink-out", a.spec)

	## The play when a keyed item moves (`animate:`, FLIP): `data-boink-animate`.
	animate : Tween -> Attr(s)
	animate = |a| Static("data-boink-animate", a.spec)

	## The play that begins with the node and ends with it (`play:`): `data-boink-play`. It also
	## plays at the first mount of the app, where `in:` does not.
	play : Tween -> Attr(s)
	play = |a| Static("data-boink-play", a.spec)

	# The spec with the field `name` (empty value: without it). The fields that a call sets are
	# before `frames=`, in one order for any order of the calls.
	with_word : Str, Str, Str -> Str
	with_word = |spec, name, value| {
		toks = spec.split_on(" ")
		words = ["repeat", "alternate"].map(
			|w|
				if (w != name) Str.join_with(toks.keep_if(|t| t.starts_with("${w}=")), "")
				else if (value == "") ""
				else "${w}=${value}",
		).keep_if(|w| w != "")
		rest = toks.keep_if(|t| !(t.starts_with("repeat=") or t.starts_with("alternate=")))
		Str.join_with(rest.map(|t| if (t.starts_with("frames=")) Str.join_with(words.append(t), " ") else t), " ")
	}

	wire : U64, U64, Easing, List((Dec, Str)) -> Str
	wire = |duration, delay, easing, frames| "tween duration=${duration.to_str()} delay=${delay.to_str()} easing=${easing_wire(easing)} frames=${AnimSpec.encode(AnimSpec.frames(frames))}"
}

# The built-ins, with their defaults (the wire texts of the design, 2.2).
expect Tween.fade({}).text() == "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0}"
expect Tween.fly({ y: 20 }).text() == "tween duration=400 delay=0 easing=outCubic frames=0%25{alpha:0;dy:20}"
expect Tween.slide({}).text() == "tween duration=400 delay=0 easing=outCubic frames=0%25{height:0}"
expect Tween.flip({}).text() == "tween duration=400 delay=0 easing=outCubic frames=0%25{mx:1;my:1}"

# The options of each built-in.
expect Tween.fade({ duration: 200, delay: 50, easing: InOutSine }).text() == "tween duration=200 delay=50 easing=inOutSine frames=0%25{alpha:0}"
expect Tween.fly({ x: -12.5, y: 20, opacity: 0.5, easing: Linear }).text() == "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0.5;dx:-12.5;dy:20}"
expect Tween.fly({ opacity: 1 }).text() == "tween duration=400 delay=0 easing=outCubic frames=0%25{}"
expect Tween.slide({ axis: X }).text() == "tween duration=400 delay=0 easing=outCubic frames=0%25{width:0}"
expect Tween.flip({ duration: 200, easing: Linear }).text() == "tween duration=200 delay=0 easing=linear frames=0%25{mx:1;my:1}"

# between: the open frame only when it is not the own state; every Frame field in field order.
expect Tween.between({ closed: { alpha: 0 }, open: { alpha: 0.5 } }).text() == "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0}100%25{alpha:0.5}"
expect Tween.between({ closed: { alpha: 0 }, open: {} }).text() == Tween.fade({}).text()
expect Tween.between({ closed: { width: 0.5, height: 0, my: 2, mx: -1, dy: 3, dx: 4, alpha: 0.25 } }).text() == "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0.25;dx:4;dy:3;mx:-1;my:2;height:0;width:0.5}"

# keyframes: the frames as given; custom: 26 samples, the last the own state here.
expect Tween.keyframes({ duration: 300, easing: OutBack, frames: [(0, { alpha: 0, dy: 10 }), (0.6, { alpha: 1 }), (1, {})] }).text() == "tween duration=300 delay=0 easing=outBack frames=0%25{alpha:0;dy:10}60%25{}100%25{}"
expect Tween.custom({ frame: |t, _u| { alpha: t } }).text().ends_with("96%25{alpha:0.96}100%25{}")
expect Tween.custom({ duration: 200, delay: 10, easing: InQuad, frame: |_t, u| { dx: u * 8 } }).text().starts_with("tween duration=200 delay=10 easing=inQuad frames=0%25{dx:8}4%25{dx:7.68}8%25{")
expect Tween.custom({ frame: |_t, _u| {} }).text().split_on("}").len() == 27

# Every easing: the name of its dvui.easing function.
expect {
	words = [Linear, InQuad, OutQuad, InOutQuad, InCubic, OutCubic, InOutCubic, InSine, OutSine, InOutSine, OutBack].map(|e| Tween.easing_wire(e))
	words == ["linear", "inQuad", "outQuad", "inOutQuad", "inCubic", "outCubic", "inOutCubic", "inSine", "outSine", "inOutSine", "outBack"]
}

# The modifiers: once each, `always` before `global` in any order.
expect Tween.fade({ duration: 200 }).always().global().text() == "tween duration=200 delay=0 easing=linear frames=0%25{alpha:0} always global"
expect Tween.fade({}).global().always().text() == "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0} always global"
expect Tween.fade({}).global().global().always().always().text() == "tween duration=400 delay=0 easing=linear frames=0%25{alpha:0} always global"
expect Tween.flip({}).global().text() == "tween duration=400 delay=0 easing=outCubic frames=0%25{mx:1;my:1} global"

# repeat, forever, alternate: before `frames=`, in one order; a second call replaces the first; `repeat(1)` writes nothing.
expect Tween.fade({ duration: 800 }).forever().alternate().text() == "tween duration=800 delay=0 easing=linear repeat=forever alternate=1 frames=0%25{alpha:0}"
expect Tween.fade({ duration: 800 }).always().alternate().repeat(3).text() == "tween duration=800 delay=0 easing=linear repeat=3 alternate=1 frames=0%25{alpha:0} always"
expect Tween.fade({}).forever().repeat(2).text() == Tween.fade({}).repeat(2).text()
expect Tween.fade({}).repeat(2).forever().text() == Tween.fade({}).forever().text()
expect Tween.fade({}).forever().repeat(1).text() == Tween.fade({}).text()
expect Tween.fade({}).alternate().alternate().text() == Tween.fade({}).alternate().text()

# The attach functions: a static attribute with the spec.
static_of : Attr({}) -> Try((Str, Str), [NotStatic])
static_of = |a|
	match a {
		Static(n, v) => Ok((n, v))
		_ => Err(NotStatic)
	}

expect {
	spec = Tween.fade({}).text()
	got = [Tween.transition(Tween.fade({})), Tween.intro(Tween.fade({})), Tween.outro(Tween.fade({})), Tween.animate(Tween.fade({})), Tween.play(Tween.fade({}))].map(static_of)
	got == [Ok(("data-boink-t", spec)), Ok(("data-boink-in", spec)), Ok(("data-boink-out", spec)), Ok(("data-boink-animate", spec)), Ok(("data-boink-play", spec))]
}

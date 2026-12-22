# Shapes adapted from packages/macos/MacAnim.roc (from roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0, see platforms/macos/LICENSE-UPL)
import core.Attr
import core.AnimSpec

## The mobile animation engine: a spec text that the Android and iOS hosts play (A1 spec 1.4).
## A distinct nominal type, as `MacAnim` is. The wire is the shared `AnimSpec` grammar.
## Units: `dx` and `dy` are logical units (1 dp, 1 pt); durations are milliseconds.
MobileAnim :: { spec : Str }.{

	## The easing of the whole play: `Linear`, the standard curves, or your own control points.
	Easing : [Linear, EaseIn, EaseOut, EaseInOut, OutCubic, InOutCubic, OutBack, Bezier({ x1 : Dec, y1 : Dec, x2 : Dec, y2 : Dec })]

	## The wire word of an easing: `linear` or `cubic-bezier(x1,y1,x2,y2)`.
	easing_wire : Easing -> Str
	easing_wire = |e|
		match e {
			Linear => "linear"
			EaseIn => bezier(0.42, 0, 1, 1)
			EaseOut => bezier(0, 0, 0.58, 1)
			EaseInOut => bezier(0.42, 0, 0.58, 1)
			OutCubic => bezier(0.33, 1, 0.68, 1)
			InOutCubic => bezier(0.65, 0, 0.35, 1)
			OutBack => bezier(0.34, 1.56, 0.64, 1)
			Bezier({ x1, y1, x2, y2 }) => bezier(x1, y1, x2, y2)
		}

	## The physics of a spring: the `mass` on the spring, its `stiffness` and its `damping`, from
	## rest. The defaults are those of `MacAnim.Spring`: an underdamped spring that overshoots
	## once and settles in about 1.5 s.
	Spring := { mass : Dec ?? 1, stiffness : Dec ?? 100, damping : Dec ?? 10 }

	## The timing of a two-state play: `Curve(easing)`, the play's duration along a cubic curve,
	## or `Spring(spring)`, a spring from the closed state to the open one (or back), which lasts
	## its own settling time (the play's `duration` is not used). `flip` takes no spring.
	Timing : [Curve(Easing), Spring(Spring)]

	## The wire words of a timing: `duration=D delay=D easing=E`, or for a spring
	## `delay=D easing=spring(mass,stiffness,damping)` (the host takes the duration from the spring).
	timing_wire : U64, U64, Timing -> Str
	timing_wire = |duration, delay, timing|
		match timing {
			Curve(e) => AnimSpec.timing(duration, delay, easing_wire(e))
			Spring(sp) => "delay=${delay.to_str()} easing=spring(${num(sp.mass)},${num(sp.stiffness)},${num(sp.damping)})"
		}

	## A state of the layer. Each field defaults to the own value, so `{}` is the own state.
	## A frame has no shift: the move of `animate:` is made by `flip` only.
	Frame := { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0 }

	## The declarations of a frame: only the parts that differ from the own state. The own state is "".
	frame_wire : Frame -> Str
	frame_wire = |f| {
		translate = if (f.dx == 0 and f.dy == 0) [] else ["translate(${num(f.dx)},${num(f.dy)})"]
		scaled = if (f.sx == 1 and f.sy == 1) [] else ["scale(${num(f.sx)},${num(f.sy)})"]
		rotate = if (f.rotate == 0) [] else ["rotate(${num(f.rotate)})"]
		transform = translate.concat(scaled).concat(rotate)
		opacity = if (f.opacity == 1) [] else ["opacity:${num(f.opacity)}"]
		Str.join_with(opacity.concat(if (transform.len() == 0) [] else ["transform:${Str.join_with(transform, " ")}"]), ";")
	}

	## The options of `keyframes`: `frames` as (t, frame), `t` 0 to 1.
	Keyframes := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, frames : List((Dec, Frame)) }

	## A play through the frames as given. A missing `0%` or `100%` frame is the own state.
	keyframes : Keyframes -> MobileAnim
	keyframes = |o| { spec: wire(o.duration, o.delay, Curve(o.easing), o.frames.map(|(t, f)| (t, frame_wire(f)))) }

	## The options of `between`: `closed` is the state before an intro, `open` the state when shown.
	Between := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(Linear), closed : Frame, open : Frame ?? {} }

	## A play from `closed` (frame `0%`) to `open` (frame `100%`, none when it is the own state).
	between : Between -> MobileAnim
	between = |o| {
		open = frame_wire(o.open)
		body = [(0, frame_wire(o.closed))].concat(if (open == "") [] else [(1, open)])
		{ spec: wire(o.duration, o.delay, o.timing, body) }
	}

	## The options of `custom`: `frame(t, u)`, `t` 0 to 1 and `u` is `1 - t`.
	Custom := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, frame : (Dec, Dec -> Frame) }

	## A play of 26 samples of `frame(t, u)` (`AnimSpec.sample`), for a curve that is not affine in `t`.
	custom : Custom -> MobileAnim
	custom = |o| { spec: wire(o.duration, o.delay, Curve(o.easing), AnimSpec.sample(|t, u| frame_wire((o.frame)(t, u)))) }

	## The options of `fade`.
	Fade := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear }

	## Opacity from 0.
	fade : Fade -> MobileAnim
	fade = |o| between({ duration: o.duration, delay: o.delay, timing: Curve(o.easing), closed: { opacity: 0 } })

	## The options of `fly`: the offset `x`, `y` in logical units and the `opacity` of the closed state.
	Fly := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic), x : Dec ?? 0, y : Dec ?? 0, opacity : Dec ?? 0 }

	## An offset and opacity from the closed state.
	fly : Fly -> MobileAnim
	fly = |o| between({ duration: o.duration, delay: o.delay, timing: o.timing, closed: { opacity: o.opacity, dx: o.x, dy: o.y } })

	## The options of `scale`: `start` is the scale of the closed state, `opacity` its opacity.
	Scale := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic), start : Dec ?? 0, opacity : Dec ?? 0 }

	## From `scale(start)` and `opacity`. A layer play: the layout does not change.
	scale : Scale -> MobileAnim
	scale = |o| between({ duration: o.duration, delay: o.delay, timing: o.timing, closed: { sx: o.start, sy: o.start, opacity: o.opacity } })

	## The options of `flip`.
	Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic }

	## From the old place to the new one, by the FLIP delta (the wire word `shift(1,1)`). The only kind
	## for `MobileAnim.animate`. An own kind of `animate:` calls it and sets the timing.
	flip : Flip -> MobileAnim
	flip = |o| { spec: wire(o.duration, o.delay, Curve(o.easing), [(0, "transform:shift(1,1)")]) }

	## A state of an element with a timing, for the attribute `pose`: the drawn opacity, offset,
	## scale and rotation. A field that is not given is the own state. The host plays each change
	## of a field from the drawn value to the new value; the first value applies with no play.
	## A pose never changes the layout. `timing`: a curve (default `OutCubic`, `duration` ms) or a spring.
	Pose := { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0, duration : U64 ?? 300, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic) }

	## The wire text of a pose: `pose duration=D delay=D easing=E frames=100%25{...}`; with a
	## spring there is no `duration`.
	pose_word : Pose -> Str
	pose_word = |p| {
		frame = frame_wire({ opacity: p.opacity, dx: p.dx, dy: p.dy, sx: p.sx, sy: p.sy, rotate: p.rotate })
		"pose ${timing_wire(p.duration, p.delay, p.timing)} frames=${AnimSpec.encode(AnimSpec.frames([(1, frame)]))}"
	}

	## One spec for each OS: `os android=SPEC ios=SPEC`, each part encoded. The host plays the
	## part of its OS. Do not nest a `per_os`; a part is a kind of this module. Put `always` and
	## `global` on the result.
	per_os : { android : MobileAnim, ios : MobileAnim } -> MobileAnim
	per_os = |o| { spec: "os android=${AnimSpec.encode(o.android.spec)} ios=${AnimSpec.encode(o.ios.spec)}" }

	## The delay that grows by `ms` for each earlier mark with the same spec in the same record
	## (at most 20 steps). It replaces an earlier stagger; 0 takes it away. On a `per_os` it goes
	## on both parts.
	stagger : MobileAnim, U64 -> MobileAnim
	stagger = |a, ms| { spec: with_word(a.spec, "stagger", if (ms == 0) "" else ms.to_str()) }

	## For `play:`: `n` passes, at least 1. A pass back (`alternate`) counts one. It replaces an
	## earlier `repeat` or `forever`. On a `per_os` it goes on both parts, as `stagger` does.
	repeat : MobileAnim, U64 -> MobileAnim
	repeat = |a, n| { spec: with_word(a.spec, "repeat", if (n == 1) "" else n.to_str()) }

	## For `play:`: passes until the element goes.
	forever : MobileAnim -> MobileAnim
	forever = |a| { spec: with_word(a.spec, "repeat", "forever") }

	## For `play:`: each second pass plays back.
	alternate : MobileAnim -> MobileAnim
	alternate = |a| { spec: with_word(a.spec, "alternate", "1") }

	## The spec also plays under reduced motion. Once; before `global`.
	always : MobileAnim -> MobileAnim
	always = |a| { spec: AnimSpec.always(a.spec) }

	## The spec also plays when a parent block mounts or goes. Once; the last token.
	global : MobileAnim -> MobileAnim
	global = |a| { spec: AnimSpec.global(a.spec) }

	## The spec text.
	text : MobileAnim -> Str
	text = |a| a.spec

	## The play in both directions (`transition:`): `data-boink-t`.
	transition : MobileAnim -> Attr(s)
	transition = |a| Static("data-boink-t", a.spec)

	## The play when the node comes (`in:`): `data-boink-in`.
	intro : MobileAnim -> Attr(s)
	intro = |a| Static("data-boink-in", a.spec)

	## The play when the node goes (`out:`): `data-boink-out`.
	outro : MobileAnim -> Attr(s)
	outro = |a| Static("data-boink-out", a.spec)

	## The exit of a `<screen>` of a native stack: the container plays its own transition and tells the end (docs/MOBILE_NAVIGATION_DESIGN.md, rule O6). The route scan puts it on each screen; it is not an animation of the page.
	screen : {} -> MobileAnim
	screen = |_| { spec: "screen" }

	## The play when a keyed item moves (`animate:`, FLIP): `data-boink-animate`.
	animate : MobileAnim -> Attr(s)
	animate = |a| Static("data-boink-animate", a.spec)

	## The play that begins with the element and ends with it (`play:`): `data-boink-play`. It also
	## plays at the first mount of the app, where `in:` does not.
	play : MobileAnim -> Attr(s)
	play = |a| Static("data-boink-play", a.spec)

	# The spec with the field `name` (empty value: without it), on each part of an `os` spec.
	with_word : Str, Str, Str -> Str
	with_word = |spec, name, value|
		if (spec.starts_with("os ")) Str.join_with(spec.split_on(" ").map(|tok| part_word(tok, name, value)), " ")
		else put_word(spec, name, value)

	part_word : Str, Str, Str -> Str
	part_word = |tok, name, value|
		match tok.split_first("=") {
			Ok({ before, after }) => if (before == "android" or before == "ios") "${before}=${AnimSpec.encode(put_word(AnimSpec.decode(after), name, value))}" else tok
			Err(_) => tok
		}

	# The fields that a call sets are before `frames=`, in one order for any order of the calls.
	put_word : Str, Str, Str -> Str
	put_word = |spec, name, value| {
		toks = spec.split_on(" ")
		words = ["stagger", "repeat", "alternate"].map(
			|w|
				if (w != name) Str.join_with(toks.keep_if(|t| t.starts_with("${w}=")), "")
				else if (value == "") ""
				else "${w}=${value}",
		).keep_if(|w| w != "")
		rest = toks.keep_if(|t| !(t.starts_with("stagger=") or t.starts_with("repeat=") or t.starts_with("alternate=")))
		Str.join_with(rest.map(|t| if (t.starts_with("frames=")) Str.join_with(words.append(t), " ") else t), " ")
	}

	wire : U64, U64, Timing, List((Dec, Str)) -> Str
	wire = |duration, delay, timing, frames| "keyframes ${timing_wire(duration, delay, timing)} frames=${AnimSpec.encode(AnimSpec.frames(frames))}"

	bezier : Dec, Dec, Dec, Dec -> Str
	bezier = |x1, y1, x2, y2| "cubic-bezier(${num(x1)},${num(y1)},${num(x2)},${num(y2)})"

	num : Dec -> Str
	num = |d| AnimSpec.num(d)
}

# A1: the defaults of fade.
expect MobileAnim.fade({}).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}"

# A2: options of fade and flip; the FLIP delta is shift(1,1) (it has no field in a frame).
expect MobileAnim.fade({ duration: 200 }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}"
expect MobileAnim.flip({ duration: 200, easing: Linear }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:shift(1,1)}"
expect MobileAnim.flip({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:shift(1,1)}"

# A3: the spin kind of the fade example.
expect MobileAnim.keyframes({ duration: 200, easing: Linear, frames: [(0, { rotate: 90 }), (1, {})] }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:rotate(90)}100%25{}"

# A4: between with all frame fields; transform order is translate, scale, rotate.
expect MobileAnim.between({ closed: { rotate: 90, sy: 2, sx: 0.5, dy: 3, dx: 4, opacity: 0.25 } }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0.25;transform:translate(4,3)%20scale(0.5,2)%20rotate(90)}"

# A5: every easing word.
expect {
	words = [Linear, EaseIn, EaseOut, EaseInOut, OutCubic, InOutCubic, OutBack, Bezier({ x1: 0.1, y1: 0.2, x2: 0.3, y2: 0.4 })].map(|e| MobileAnim.easing_wire(e))
	words == ["linear", "cubic-bezier(0.42,0,1,1)", "cubic-bezier(0,0,0.58,1)", "cubic-bezier(0.42,0,0.58,1)", "cubic-bezier(0.33,1,0.68,1)", "cubic-bezier(0.65,0,0.35,1)", "cubic-bezier(0.34,1.56,0.64,1)", "cubic-bezier(0.1,0.2,0.3,0.4)"]
}

# A6: the modifiers; once each, `always` before `global` in any order.
expect MobileAnim.fade({ duration: 200 }).always().global().text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect MobileAnim.fade({}).global().always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect MobileAnim.fade({}).global().global().always().always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always global"

# A7: the attach functions give a static attribute with the spec.
static_of : Attr({}) -> Try((Str, Str), [NotStatic])
static_of = |a|
	match a {
		Static(n, v) => Ok((n, v))
		_ => Err(NotStatic)
	}

expect {
	spec = MobileAnim.fade({}).text()
	got = [MobileAnim.transition(MobileAnim.fade({})), MobileAnim.intro(MobileAnim.fade({})), MobileAnim.outro(MobileAnim.fade({})), MobileAnim.animate(MobileAnim.fade({})), MobileAnim.play(MobileAnim.fade({}))].map(static_of)
	got == [Ok(("data-boink-t", spec)), Ok(("data-boink-in", spec)), Ok(("data-boink-out", spec)), Ok(("data-boink-animate", spec)), Ok(("data-boink-play", spec))]
}

# B1: fly, scale, custom: the defaults and the options, as in MacAnim.
expect MobileAnim.fly({ y: 20 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0;transform:translate(0,20)}"
expect MobileAnim.fly({ x: -12.5, y: 20, opacity: 0.5, timing: Curve(Linear) }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0.5;transform:translate(-12.5,20)}"
expect MobileAnim.fly({ opacity: 1 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{}"
expect MobileAnim.scale({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0;transform:scale(0,0)}"
expect MobileAnim.scale({ start: 0.5, opacity: 0.25, duration: 100 }).text() == "keyframes duration=100 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0.25;transform:scale(0.5,0.5)}"
expect MobileAnim.custom({ frame: |t, _u| { opacity: t } }).text().ends_with("96%25{opacity:0.96}100%25{}")
expect MobileAnim.custom({ duration: 200, delay: 10, easing: EaseIn, frame: |_t, u| { dx: u * 8 } }).text().starts_with("keyframes duration=200 delay=10 easing=cubic-bezier(0.42,0,1,1) frames=0%25{transform:translate(8,0)}4%25{transform:translate(7.68,0)}8%25{")
expect MobileAnim.custom({ frame: |_t, _u| {} }).text().split_on("}").len() == 27

# B2: a spring has no duration and Core Animation's defaults; the bytes are those of MacAnim.
expect MobileAnim.fly({ y: 20, opacity: 1, timing: Spring({}) }).text() == "keyframes delay=0 easing=spring(1,100,10) frames=0%25{transform:translate(0,20)}"
expect MobileAnim.scale({ start: 0.5, delay: 30, duration: 900, timing: Spring({ mass: 2, stiffness: 300, damping: 25.5 }) }).text() == "keyframes delay=30 easing=spring(2,300,25.5) frames=0%25{opacity:0;transform:scale(0.5,0.5)}"
expect MobileAnim.between({ closed: { dx: 8 }, open: { opacity: 0.5 }, timing: Spring({ stiffness: 200 }) }).text() == "keyframes delay=0 easing=spring(1,200,10) frames=0%25{transform:translate(8,0)}100%25{opacity:0.5}"
expect MobileAnim.fly({ x: 8, timing: Spring({ damping: 20 }) }).always().text() == "keyframes delay=0 easing=spring(1,100,20) frames=0%25{opacity:0;transform:translate(8,0)} always"

# B3: stagger goes before `frames=`, only when it is not 0, and a second call replaces the first.
expect MobileAnim.fly({ y: 20 }).stagger(40).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) stagger=40 frames=0%25{opacity:0;transform:translate(0,20)}"
expect MobileAnim.fade({}).stagger(0).text() == MobileAnim.fade({}).text()
expect MobileAnim.fade({}).stagger(40).stagger(70).text() == "keyframes duration=400 delay=0 easing=linear stagger=70 frames=0%25{opacity:0}"
expect MobileAnim.fade({}).stagger(40).stagger(0).text() == MobileAnim.fade({}).text()
expect MobileAnim.fade({}).stagger(40).always().global().text() == "keyframes duration=400 delay=0 easing=linear stagger=40 frames=0%25{opacity:0} always global"
expect MobileAnim.fly({ timing: Spring({}) }).stagger(25).text() == "keyframes delay=0 easing=spring(1,100,10) stagger=25 frames=0%25{opacity:0}"

# B4: per_os: each part encoded; `always` and `global` after both; stagger on both parts.
expect MobileAnim.per_os({ android: MobileAnim.fade({ duration: 200 }), ios: MobileAnim.fly({ x: 390, opacity: 1, timing: Spring({ stiffness: 300, damping: 30 }) }) }).text() == "os android=keyframes%20duration%3D200%20delay%3D0%20easing%3Dlinear%20frames%3D0%2525{opacity:0} ios=keyframes%20delay%3D0%20easing%3Dspring(1,300,30)%20frames%3D0%2525{transform:translate(390,0)}"
expect MobileAnim.per_os({ android: MobileAnim.fade({}), ios: MobileAnim.fade({}) }).always().global().text().ends_with(" always global")
expect MobileAnim.per_os({ android: MobileAnim.fade({}), ios: MobileAnim.fly({}) }).stagger(30).text() == MobileAnim.per_os({ android: MobileAnim.fade({}).stagger(30), ios: MobileAnim.fly({}).stagger(30) }).text()
expect MobileAnim.per_os({ android: MobileAnim.fade({}), ios: MobileAnim.fade({}) }).stagger(30).stagger(0).text() == MobileAnim.per_os({ android: MobileAnim.fade({}), ios: MobileAnim.fade({}) }).text()

# B5: pose: duration 300, OutCubic by default; only the fields that differ; a spring has no duration.
expect MobileAnim.pose_word({}) == "pose duration=300 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=100%25{}"
expect MobileAnim.pose_word({ dy: 320 }) == "pose duration=300 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=100%25{transform:translate(0,320)}"
expect MobileAnim.pose_word({ opacity: 0.5, dx: 4, dy: 3, sx: 0.5, sy: 2, rotate: 90, duration: 120, delay: 10, timing: Curve(Linear) }) == "pose duration=120 delay=10 easing=linear frames=100%25{opacity:0.5;transform:translate(4,3)%20scale(0.5,2)%20rotate(90)}"
expect MobileAnim.pose_word({ dy: 0, timing: Spring({}) }) == "pose delay=0 easing=spring(1,100,10) frames=100%25{}"
expect MobileAnim.pose_word({ opacity: 0, timing: Spring({ mass: 2, stiffness: 300, damping: 25.5 }), delay: 30 }) == "pose delay=30 easing=spring(2,300,25.5) frames=100%25{opacity:0}"

# B6: repeat, forever, alternate: before `frames=`, in one order; a second call replaces the first; `repeat(1)` writes nothing.
expect MobileAnim.fade({ duration: 800 }).forever().alternate().text() == "keyframes duration=800 delay=0 easing=linear repeat=forever alternate=1 frames=0%25{opacity:0}"
expect MobileAnim.fade({ duration: 800 }).alternate().stagger(40).repeat(3).always().text() == "keyframes duration=800 delay=0 easing=linear stagger=40 repeat=3 alternate=1 frames=0%25{opacity:0} always"
expect MobileAnim.fade({}).forever().repeat(2).text() == MobileAnim.fade({}).repeat(2).text()
expect MobileAnim.fade({}).repeat(2).forever().text() == MobileAnim.fade({}).forever().text()
expect MobileAnim.fade({}).forever().repeat(1).text() == MobileAnim.fade({}).text()
expect MobileAnim.fade({}).alternate().alternate().text() == MobileAnim.fade({}).alternate().text()
expect MobileAnim.per_os({ android: MobileAnim.fade({}), ios: MobileAnim.fly({}) }).forever().alternate().text() == MobileAnim.per_os({ android: MobileAnim.fade({}).forever().alternate(), ios: MobileAnim.fly({}).forever().alternate() }).text()

# NV4: the exit of a screen of a native stack is the spec `screen`.
expect static_of(MobileAnim.outro(MobileAnim.screen({}))) == Ok(("data-boink-out", "screen"))

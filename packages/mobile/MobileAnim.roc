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

	## The timing of a two-state play. V1 has only a curve (no spring).
	Timing : [Curve(Easing)]

	## The wire words of a timing: `duration=D delay=D easing=E`.
	timing_wire : U64, U64, Timing -> Str
	timing_wire = |duration, delay, timing|
		match timing {
			Curve(e) => AnimSpec.timing(duration, delay, easing_wire(e))
		}

	## A state of the layer. Each field defaults to the own value, so `{}` is the own state.
	Frame := { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, mx : Dec ?? 0, my : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0 }

	## The declarations of a frame: only the parts that differ from the own state. The own state is "".
	frame_wire : Frame -> Str
	frame_wire = |f| {
		translate = if (f.dx == 0 and f.dy == 0) [] else ["translate(${num(f.dx)},${num(f.dy)})"]
		shift = if (f.mx == 0 and f.my == 0) [] else ["shift(${num(f.mx)},${num(f.my)})"]
		scaled = if (f.sx == 1 and f.sy == 1) [] else ["scale(${num(f.sx)},${num(f.sy)})"]
		rotate = if (f.rotate == 0) [] else ["rotate(${num(f.rotate)})"]
		transform = translate.concat(shift).concat(scaled).concat(rotate)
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

	## The options of `fade`.
	Fade := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear }

	## Opacity from 0.
	fade : Fade -> MobileAnim
	fade = |o| between({ duration: o.duration, delay: o.delay, timing: Curve(o.easing), closed: { opacity: 0 } })

	## The options of `flip`.
	Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic }

	## From the old place to the new one, by the FLIP delta (`mx: 1, my: 1`). For `MobileAnim.animate`.
	flip : Flip -> MobileAnim
	flip = |o| between({ duration: o.duration, delay: o.delay, timing: Curve(o.easing), closed: { mx: 1, my: 1 } })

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

	## The play when a keyed item moves (`animate:`, FLIP): `data-boink-animate`.
	animate : MobileAnim -> Attr(s)
	animate = |a| Static("data-boink-animate", a.spec)

	wire : U64, U64, Timing, List((Dec, Str)) -> Str
	wire = |duration, delay, timing, frames| "keyframes ${timing_wire(duration, delay, timing)} frames=${AnimSpec.encode(AnimSpec.frames(frames))}"

	bezier : Dec, Dec, Dec, Dec -> Str
	bezier = |x1, y1, x2, y2| "cubic-bezier(${num(x1)},${num(y1)},${num(x2)},${num(y2)})"

	num : Dec -> Str
	num = |d| AnimSpec.num(d)
}

# A1: the defaults of fade.
expect MobileAnim.fade({}).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}"

# A2: options of fade and flip; the FLIP delta is shift(1,1).
expect MobileAnim.fade({ duration: 200 }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}"
expect MobileAnim.flip({ duration: 200, easing: Linear }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:shift(1,1)}"
expect MobileAnim.flip({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:shift(1,1)}"

# A3: the spin kind of the fade example.
expect MobileAnim.keyframes({ duration: 200, easing: Linear, frames: [(0, { rotate: 90 }), (1, {})] }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:rotate(90)}100%25{}"

# A4: between with all frame fields; transform order is translate, shift, scale, rotate.
expect MobileAnim.between({ closed: { rotate: 90, sy: 2, sx: 0.5, my: 2, mx: -1, dy: 3, dx: 4, opacity: 0.25 } }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0.25;transform:translate(4,3)%20shift(-1,2)%20scale(0.5,2)%20rotate(90)}"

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
	got = [MobileAnim.transition(MobileAnim.fade({})), MobileAnim.intro(MobileAnim.fade({})), MobileAnim.outro(MobileAnim.fade({})), MobileAnim.animate(MobileAnim.fade({}))].map(static_of)
	got == [Ok(("data-boink-t", spec)), Ok(("data-boink-in", spec)), Ok(("data-boink-out", spec)), Ok(("data-boink-animate", spec))]
}

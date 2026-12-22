import core.Attr
import core.AnimSpec

## The macOS animation engine (docs/TEMPLATE_TARGETS.md T18b, docs/ANIMATION_ENGINES.md 6.4).
## A `MacAnim` is a spec text that the macOS host plays with Core Animation, with no Roc call at
## run time. It is a distinct nominal type: a `Tween` or an `Anim` given to `MacAnim.intro` is a
## type error. `MacAnim.transition`, `intro`, `outro` and `animate` put the spec in a static
## attribute (`data-boink-t`, `-in`, `-out`, `-animate`); the engine's INTRO, LEAVE, REVIVE and
## FLIP records name the nodes that carry them. `MacAnim.play` (`play:`) puts it in
## `data-boink-play`: the host plays it from the batch that made the node until the node goes.
##
## Wire (the shared grammar of `AnimSpec`):
## `keyframes duration=D delay=D easing=E [repeat=N|forever] [alternate=1] frames=F [always] [global]`, `F` encoded by
## `AnimSpec.encode`. Each frame is `T%{DECLS}` with the two properties that a layer animates
## with Core Animation: `opacity` and `transform`. A transform is these functions in this order,
## each only when it is not the identity: `translate(dx,dy)` (points), `shift(mx,my)` (multiples
## of the FLIP delta, the old place minus the new one), `scale(sx,sy)`, `rotate(degrees)`.
## `easing` is `linear` or `cubic-bezier(x1,y1,x2,y2)` (the control points of a
## `CAMediaTimingFunction`). Every built-in is exact: 1 or 2 keyframes. A spring (`Timing`'s
## `Spring`) is `delay=D easing=spring(mass,stiffness,damping) frames=F` with no `duration`: the
## play lasts the spring's `settlingDuration`, and `F` is the closed frame (`0%`) and, when it is
## not the own state, the open one (`100%`).
MacAnim :: { spec : Str }.{

	## The easing of the whole play: `Linear`, the three standard curves, the Svelte-like cubic
	## curves and `OutBack`, or your own control points.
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

	## The physics of a spring (`CASpringAnimation`): the `mass` on the spring, its `stiffness`
	## and its `damping`, from rest (`initialVelocity` 0). The defaults are Core Animation's: an
	## underdamped spring that overshoots once and settles in about 1.5 s.
	Spring := { mass : Dec ?? 1, stiffness : Dec ?? 100, damping : Dec ?? 10 }

	## The timing of a two-state play (`between` and the kinds on it that move the layer: `fly`,
	## `slide`, `scale`): `Curve(easing)`, the play's duration along a cubic curve, or
	## `Spring(spring)`, a `CASpringAnimation` from the closed state to the open one (or back),
	## which lasts its own `settlingDuration` (the play's `duration` is not used). FLIP takes no
	## spring: `flip` keeps its `easing`.
	Timing : [Curve(Easing), Spring(Spring)]

	## The wire words of a timing: `duration=D delay=D easing=E`, or for a spring
	## `delay=D easing=spring(mass,stiffness,damping)` (the host takes the duration from
	## `settlingDuration`).
	timing_wire : U64, U64, Timing -> Str
	timing_wire = |duration, delay, timing|
		match timing {
			Curve(e) => AnimSpec.timing(duration, delay, easing_wire(e))
			Spring(sp) => "delay=${delay.to_str()} easing=spring(${num(sp.mass)},${num(sp.stiffness)},${num(sp.damping)})"
		}

	## A state of the layer. Each field defaults to the layer's own value, so a frame names only
	## what differs and `{}` is the own state. `opacity` 0 to 1 (multiplies); `dx`, `dy` points,
	## paint only; `mx`, `my` multiples of the FLIP delta (added to `dx`, `dy`); `sx`, `sy` the
	## scale; `rotate` degrees, clockwise on screen (as CSS `rotate`; `expect-anim`'s `m12` is 1 at 90). A misspelled field is a `roc check` error at the call.
	Frame := { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, mx : Dec ?? 0, my : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0 }

	## The declarations of a frame: only the properties that differ from the own state
	## (`opacity:0;transform:translate(0,20) scale(0.5,0.5)`). The own state is "".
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
	keyframes : Keyframes -> MacAnim
	keyframes = |o| { spec: wire(o.duration, o.delay, Curve(o.easing), o.frames.map(|(t, f)| (t, frame_wire(f)))) }

	## The options of `between`: `closed` is the state before an intro (and after an outro),
	## `open` the state when shown (the own state when not given); `timing` a curve or a spring.
	Between := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(Linear), closed : Frame, open : Frame ?? {} }

	## A play between two frames: frame `0%` is `closed`, frame `100%` is `open` (no frame when
	## `open` is the own state).
	between : Between -> MacAnim
	between = |o| {
		open = frame_wire(o.open)
		body = [(0, frame_wire(o.closed))].concat(if (open == "") [] else [(1, open)])
		{ spec: wire(o.duration, o.delay, o.timing, body) }
	}

	## The options of `custom`: `frame(t, u)`, `t` 0 to 1 and `u` is `1 - t`.
	Custom := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear, frame : (Dec, Dec -> Frame) }

	## A play of 26 samples of `frame(t, u)` (`AnimSpec.sample`), for a curve that is not
	## affine in `t`.
	custom : Custom -> MacAnim
	custom = |o| { spec: wire(o.duration, o.delay, Curve(o.easing), AnimSpec.sample(|t, u| frame_wire((o.frame)(t, u)))) }

	## The options of `fade`.
	Fade := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? Linear }

	## Opacity from 0 (Svelte's `fade`).
	fade : Fade -> MacAnim
	fade = |o| between({ duration: o.duration, delay: o.delay, timing: Curve(o.easing), closed: { opacity: 0 } })

	## The options of `fly`: the offset `x`, `y` in points and the `opacity` of the closed state.
	Fly := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic), x : Dec ?? 0, y : Dec ?? 0, opacity : Dec ?? 0 }

	## An offset and opacity from the closed state (Svelte's `fly`).
	fly : Fly -> MacAnim
	fly = |o| between({ duration: o.duration, delay: o.delay, timing: o.timing, closed: { opacity: o.opacity, dx: o.x, dy: o.y } })

	## The options of `slide`: `axis` `Y` (the height, the default) or `X` (the width).
	Slide := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic), axis : [X, Y] ?? Y }

	## The layer scaled from 0 on one axis (Svelte's `slide`). A layer play is paint only: the
	## layout does not change, so the neighbours keep their places (the DVUI `slide` changes it).
	## For a stack child whose place opens and closes, use `disclose`.
	slide : Slide -> MacAnim
	slide = |o| {
		# The branches are record literals of different fields: the annotation makes both a Frame.
		closed : Frame
		closed = match o.axis {
			X => { sx: 0 }
			Y => { sy: 0 }
		}
		between({ duration: o.duration, delay: o.delay, timing: o.timing, closed })
	}

	## The options of `scale`: `start` is the scale of the closed state, `opacity` its opacity.
	Scale := { duration : U64 ?? 400, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic), start : Dec ?? 0, opacity : Dec ?? 0 }

	## From `scale(start)` and `opacity` (Svelte's `scale`).
	scale : Scale -> MacAnim
	scale = |o| between({ duration: o.duration, delay: o.delay, timing: o.timing, closed: { sx: o.start, sy: o.start, opacity: o.opacity } })

	## The options of `flip`.
	Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Easing ?? OutCubic }

	## From the old place to the new one, by the FLIP delta (`mx: 1, my: 1`). For `MacAnim.animate`.
	## Not on the row of a `list`: the table animates the moves of its rows (boink: ROW KIND).
	flip : Flip -> MacAnim
	flip = |o| between({ duration: o.duration, delay: o.delay, timing: Curve(o.easing), closed: { mx: 1, my: 1 } })

	## The direction of a `row_slide`: `Default` is `Down` for an insert (`in:`) and `Up` for a
	## removal (`out:`).
	RowDirection : [Default, Up, Down, Left, Right]

	## The options of `row_slide`.
	RowSlide := { dir : RowDirection ?? Default }

	## A table row's own kinds (NSTableView row animations, `insertRows`/`removeRows(at:withAnimation:)`):
	## only on the row of a `list` (`in:row_fade`, boink checks the place). AppKit fixes the
	## duration and the curve, so they take none. Under Reduce Motion a slide or a gap is a fade,
	## unless `always`. Wire: `row effect=fade|slide|gap [dir=up|down|left|right] [always] [global]`.
	row_fade : {} -> MacAnim
	row_fade = |_| { spec: "row effect=fade" }

	## The row slides in or out (`.slideUp`, `.slideDown`, `.slideLeft`, `.slideRight`).
	row_slide : RowSlide -> MacAnim
	row_slide = |o| {
		dir = match o.dir {
			Default => ""
			Up => " dir=up"
			Down => " dir=down"
			Left => " dir=left"
			Right => " dir=right"
		}
		{ spec: "row effect=slide${dir}" }
	}

	## The table opens a gap where the row comes (`.effectGap`). An insert only (`in:`).
	row_gap : {} -> MacAnim
	row_gap = |_| { spec: "row effect=gap" }

	## The edge of a container that the new content of a swap comes in from (`CATransition`'s
	## `subtype`: `.fromLeft`, `.fromRight`, `.fromTop`, `.fromBottom`).
	Edge : [Left, Right, Top, Bottom]

	## The motion of a swap (`CATransition`'s `type`): the old content fades out as the new
	## fades in (`.fade`); the new pushes the old out (`.push`); the new slides in over the old
	## (`.moveIn`); the old slides away and shows the new under it (`.reveal`).
	SwapKind : [Fade, Push(Edge), MoveIn(Edge), Reveal(Edge)]

	## The options of `swap`: the kind and the duration (ms).
	Swap := { kind : SwapKind ?? Fade, duration : U64 ?? 250 }

	## A content swap of a container (`transition:swap`): when a batch removes children of the
	## container and inserts others (an `{#if}`/`{:else}` branch changes, a `{#key}` changes), the
	## old children go and the new come as one `CATransition` on the container's layer. Only on a
	## stack element (`vstack`, `hstack`, `form`) that has a child that swaps branches: an `{#if}`
	## with an `{:else}`, a `{#match}` or a `{#key}` (boink checks the place: PLACE otherwise, also
	## for an `{#if}` with no `{:else}`). Under Reduce Motion a
	## push, a move-in or a reveal is a fade, unless `always`.
	## Wire: `swap kind=fade|push|movein|reveal [edge=left|right|top|bottom] duration=D [always] [global]`.
	swap : Swap -> MacAnim
	swap = |o| {
		(kind, edge) = match o.kind {
			Fade => ("fade", "")
			Push(e) => ("push", edge_word(e))
			MoveIn(e) => ("movein", edge_word(e))
			Reveal(e) => ("reveal", edge_word(e))
		}
		{ spec: "swap kind=${kind}${edge} duration=${o.duration.to_str()}" }
	}

	edge_word : Edge -> Str
	edge_word = |e|
		match e {
			Left => " edge=left"
			Right => " edge=right"
			Top => " edge=top"
			Bottom => " edge=bottom"
		}

	## The options of `disclose`: the duration (ms) of the stack's animated layout.
	Disclose := { duration : U64 ?? 250 }

	## A stack child that shows and hides with its stack's layout animated (`in:disclose`,
	## `out:disclose`, `transition:disclose`): the child's `isHidden` changes in an
	## `NSAnimationContext` group with `allowsImplicitAnimation`, and the stack lays out in it
	## (`layoutSubtreeIfNeeded`), so the `NSStackView` opens or closes the child's place and its
	## neighbours move. An outro keeps the child until its hide ends. Only on a direct child of a
	## `vstack` or `hstack` (boink checks the place). Under Reduce Motion the child shows and hides
	## at once, unless `always`. `slide` scales the layer and leaves the layout as it is; `disclose`
	## is the one that changes it.
	## Wire: `disclose duration=D [always] [global]`.
	disclose : Disclose -> MacAnim
	disclose = |o| { spec: "disclose duration=${o.duration.to_str()}" }

	## For `play:`: `n` passes, at least 1. A pass back (`alternate`) counts one. It replaces an
	## earlier `repeat` or `forever`.
	repeat : MacAnim, U64 -> MacAnim
	repeat = |a, n| { spec: put_word(a.spec, "repeat", if (n == 1) "" else n.to_str()) }

	## For `play:`: passes until the element goes.
	forever : MacAnim -> MacAnim
	forever = |a| { spec: put_word(a.spec, "repeat", "forever") }

	## For `play:`: each second pass plays back.
	alternate : MacAnim -> MacAnim
	alternate = |a| { spec: put_word(a.spec, "alternate", "1") }

	## The spec also plays under reduced motion. Once; before `global`.
	always : MacAnim -> MacAnim
	always = |a| { spec: AnimSpec.always(a.spec) }

	## The spec also plays when a parent block mounts or goes. Once; the last token.
	global : MacAnim -> MacAnim
	global = |a| { spec: AnimSpec.global(a.spec) }

	## The spec text.
	text : MacAnim -> Str
	text = |a| a.spec

	## The play in both directions (`transition:`): `data-boink-t`.
	transition : MacAnim -> Attr(s)
	transition = |a| Static("data-boink-t", a.spec)

	## The play when the node comes (`in:`): `data-boink-in`.
	intro : MacAnim -> Attr(s)
	intro = |a| Static("data-boink-in", a.spec)

	## The play when the node goes (`out:`): `data-boink-out`.
	outro : MacAnim -> Attr(s)
	outro = |a| Static("data-boink-out", a.spec)

	## The play when a keyed item moves (`animate:`, FLIP): `data-boink-animate`.
	animate : MacAnim -> Attr(s)
	animate = |a| Static("data-boink-animate", a.spec)

	## The play that begins with the element and ends with it (`play:`): `data-boink-play`. It also
	## plays at the first mount of the app, where `in:` does not.
	play : MacAnim -> Attr(s)
	play = |a| Static("data-boink-play", a.spec)

	# The fields that a call sets are before `frames=`, in one order for any order of the calls.
	put_word : Str, Str, Str -> Str
	put_word = |spec, name, value| {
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

	wire : U64, U64, Timing, List((Dec, Str)) -> Str
	wire = |duration, delay, timing, frames| "keyframes ${timing_wire(duration, delay, timing)} frames=${AnimSpec.encode(AnimSpec.frames(frames))}"

	bezier : Dec, Dec, Dec, Dec -> Str
	bezier = |x1, y1, x2, y2| "cubic-bezier(${num(x1)},${num(y1)},${num(x2)},${num(y2)})"

	num : Dec -> Str
	num = |d| AnimSpec.num(d)
}

# The built-ins, with their defaults.
expect MacAnim.fade({}).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}"
expect MacAnim.fly({ y: 20 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0;transform:translate(0,20)}"
expect MacAnim.slide({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:scale(1,0)}"
expect MacAnim.scale({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0;transform:scale(0,0)}"
expect MacAnim.flip({}).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:shift(1,1)}"

# The table row kinds: no timing; the direction only when given.
expect MacAnim.row_fade({}).text() == "row effect=fade"
expect MacAnim.row_slide({}).text() == "row effect=slide"
expect [Up, Down, Left, Right].map(|d| MacAnim.row_slide({ dir: d }).text()) == ["row effect=slide dir=up", "row effect=slide dir=down", "row effect=slide dir=left", "row effect=slide dir=right"]
expect MacAnim.row_gap({}).always().global().text() == "row effect=gap always global"

# The swap kinds: the edge for the moving kinds only; 250 ms by default.
expect MacAnim.swap({}).text() == "swap kind=fade duration=250"
expect MacAnim.swap({ kind: Push(Left) }).text() == "swap kind=push edge=left duration=250"
expect [MoveIn(Top), Reveal(Bottom), Push(Right)].map(|k| MacAnim.swap({ kind: k, duration: 400 }).text()) == ["swap kind=movein edge=top duration=400", "swap kind=reveal edge=bottom duration=400", "swap kind=push edge=right duration=400"]
expect MacAnim.swap({ kind: Fade }).always().text() == "swap kind=fade duration=250 always"

# disclose: the duration only; 250 ms by default.
expect MacAnim.disclose({}).text() == "disclose duration=250"
expect MacAnim.disclose({ duration: 400 }).always().global().text() == "disclose duration=400 always global"

# Spring timing: no duration (the host's settlingDuration), Core Animation's defaults, the
# closed frame only when the open one is the own state.
expect MacAnim.fly({ y: 20, opacity: 1, timing: Spring({}) }).text() == "keyframes delay=0 easing=spring(1,100,10) frames=0%25{transform:translate(0,20)}"
expect MacAnim.scale({ start: 0.5, delay: 30, duration: 900, timing: Spring({ mass: 2, stiffness: 300, damping: 25.5 }) }).text() == "keyframes delay=30 easing=spring(2,300,25.5) frames=0%25{opacity:0;transform:scale(0.5,0.5)}"
expect MacAnim.slide({ axis: X, timing: Spring({ damping: 20 }) }).always().text() == "keyframes delay=0 easing=spring(1,100,20) frames=0%25{transform:scale(0,1)} always"
expect MacAnim.between({ closed: { dx: 8 }, open: { opacity: 0.5 }, timing: Spring({ stiffness: 200 }) }).text() == "keyframes delay=0 easing=spring(1,200,10) frames=0%25{transform:translate(8,0)}100%25{opacity:0.5}"
expect MacAnim.timing_wire(250, 10, Curve(EaseOut)) == "duration=250 delay=10 easing=cubic-bezier(0,0,0.58,1)"

# The options of each built-in.
expect MacAnim.fade({ duration: 200, delay: 50, easing: InOutCubic }).text() == "keyframes duration=200 delay=50 easing=cubic-bezier(0.65,0,0.35,1) frames=0%25{opacity:0}"
expect MacAnim.fly({ x: -12.5, y: 20, opacity: 0.5, timing: Curve(Linear) }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0.5;transform:translate(-12.5,20)}"
expect MacAnim.fly({ opacity: 1 }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{}"
expect MacAnim.slide({ axis: X }).text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:scale(0,1)}"
expect MacAnim.scale({ start: 0.5, opacity: 0.25, duration: 100 }).text() == "keyframes duration=100 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0.25;transform:scale(0.5,0.5)}"
expect MacAnim.flip({ duration: 200, easing: Linear }).text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:shift(1,1)}"

# between: the open frame only when it is not the own state; the transform functions in their order.
expect MacAnim.between({ closed: { opacity: 0 }, open: { opacity: 0.5 } }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}100%25{opacity:0.5}"
expect MacAnim.between({ closed: { opacity: 0 }, open: {} }).text() == MacAnim.fade({}).text()
expect MacAnim.between({ closed: { rotate: 90, sy: 2, sx: 0.5, my: 2, mx: -1, dy: 3, dx: 4, opacity: 0.25 } }).text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0.25;transform:translate(4,3)%20shift(-1,2)%20scale(0.5,2)%20rotate(90)}"

# keyframes: the frames as given; custom: 26 samples, the last the own state here.
expect MacAnim.keyframes({ duration: 300, easing: OutBack, frames: [(0, { opacity: 0, dy: 10 }), (0.6, { opacity: 1 }), (1, {})] }).text() == "keyframes duration=300 delay=0 easing=cubic-bezier(0.34,1.56,0.64,1) frames=0%25{opacity:0;transform:translate(0,10)}60%25{}100%25{}"
expect MacAnim.custom({ frame: |t, _u| { opacity: t } }).text().ends_with("96%25{opacity:0.96}100%25{}")
expect MacAnim.custom({ duration: 200, delay: 10, easing: EaseIn, frame: |_t, u| { dx: u * 8 } }).text().starts_with("keyframes duration=200 delay=10 easing=cubic-bezier(0.42,0,1,1) frames=0%25{transform:translate(8,0)}4%25{transform:translate(7.68,0)}8%25{")
expect MacAnim.custom({ frame: |_t, _u| {} }).text().split_on("}").len() == 27

# Every easing, and a Bezier of your own.
expect {
	words = [Linear, EaseIn, EaseOut, EaseInOut, OutCubic, InOutCubic, OutBack, Bezier({ x1: 0.1, y1: 0.2, x2: 0.3, y2: 0.4 })].map(|e| MacAnim.easing_wire(e))
	words == ["linear", "cubic-bezier(0.42,0,1,1)", "cubic-bezier(0,0,0.58,1)", "cubic-bezier(0.42,0,0.58,1)", "cubic-bezier(0.33,1,0.68,1)", "cubic-bezier(0.65,0,0.35,1)", "cubic-bezier(0.34,1.56,0.64,1)", "cubic-bezier(0.1,0.2,0.3,0.4)"]
}

# The modifiers: once each, `always` before `global` in any order.
expect MacAnim.fade({ duration: 200 }).always().global().text() == "keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect MacAnim.fade({}).global().always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect MacAnim.fade({}).global().global().always().always().text() == "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always global"
expect MacAnim.flip({}).global().text() == "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:shift(1,1)} global"

# The attach functions: a static attribute with the spec.
static_of : Attr({}) -> Try((Str, Str), [NotStatic])
static_of = |a|
	match a {
		Static(n, v) => Ok((n, v))
		_ => Err(NotStatic)
	}

expect {
	spec = MacAnim.fade({}).text()
	got = [MacAnim.transition(MacAnim.fade({})), MacAnim.intro(MacAnim.fade({})), MacAnim.outro(MacAnim.fade({})), MacAnim.animate(MacAnim.fade({})), MacAnim.play(MacAnim.fade({}))].map(static_of)
	got == [Ok(("data-boink-t", spec)), Ok(("data-boink-in", spec)), Ok(("data-boink-out", spec)), Ok(("data-boink-animate", spec)), Ok(("data-boink-play", spec))]
}

# repeat, forever, alternate: before `frames=`, in one order; a second call replaces the first; `repeat(1)` writes nothing.
expect MacAnim.fade({ duration: 800 }).forever().alternate().text() == "keyframes duration=800 delay=0 easing=linear repeat=forever alternate=1 frames=0%25{opacity:0}"
expect MacAnim.fade({ duration: 800 }).alternate().repeat(3).always().text() == "keyframes duration=800 delay=0 easing=linear repeat=3 alternate=1 frames=0%25{opacity:0} always"
expect MacAnim.fade({}).forever().repeat(2).text() == MacAnim.fade({}).repeat(2).text()
expect MacAnim.fade({}).repeat(2).forever().text() == MacAnim.fade({}).forever().text()
expect MacAnim.fade({}).forever().repeat(1).text() == MacAnim.fade({}).text()
expect MacAnim.fade({}).alternate().alternate().text() == MacAnim.fade({}).alternate().text()
expect MacAnim.fly({ y: 4, timing: Spring({}) }).forever().text() == "keyframes delay=0 easing=spring(1,100,10) repeat=forever frames=0%25{opacity:0;transform:translate(0,4)}"

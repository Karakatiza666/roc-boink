## Pointer and wheel events, shared by every frontend (web, Blitz, DVUI, macOS): the
## parameter of `onpointerdown`, `onpointerup`, `onpointermove`, `onpointercancel`,
## `onclick`, `onauxclick`, `oncontextmenu` (`Input.PointerEvent`) and `onwheel`
## (`Input.WheelEvent`), their decoders from the host's event text, and multi-touch
## gestures (`Input.Pointers`). Points are in CSS px, as `F64`.
## Also the parameters that are not about a pointer: a table sort (`Input.SortEvent`),
## a drag of list rows (`Input.Reorder`, `Input.apply_reorder`), the size of an element
## (`Input.Size`), a text selection (`Input.TextSelection`) and row places (`Input.Places`).
##
## The wire (one line of whole numbers split by single spaces, `-` for a negative, a
## missing number is 0): `X Y LX LY LW LH MX MY B BS F K ID CL T P TP TX TY TW CW CH`.
## Points, sizes, movement and contact are hundredths of a px; `B` the button + 1; `BS`
## the W3C button bits (1 primary, 2 secondary, 4 middle, 8 back, 16 forward); `F` the
## modifier bits (1 primary, 2 shift, 4 alt, 8 secondary) and 16 for the primary pointer;
## `K` 0 mouse, 1 pen, 2 touch, 3 keyboard; `CL` the click count; `T` the time in
## microseconds; `P`, `TP` thousandths; `TX`, `TY`, `TW` hundredths of a degree. Then for
## a handler that reads the samples: `;` and six numbers per sample (`X Y LX LY P T`),
## then `|` and the predicted samples. A wheel: `X Y DX DY DZ Z F` (`Z` 1 for a zoom).
Input :: [].{

	## The modifier keys that are down. Caps Lock and Num Lock are not modifiers here.
	## `primary` is Command on Apple (macOS, iOS, iPadOS) and Control elsewhere;
	## `secondary` is Control on Apple and the Windows, Super or Meta key elsewhere;
	## `alt` is Option on Apple. Compare the whole set with `==`:
	## `e.mods == { ..Html.no_mods, primary: Bool.True }` is exactly Primary.
	Mods : { primary : Bool, shift : Bool, alt : Bool, secondary : Bool }

	## The button of a down, up or click; `NoButton` for a move.
	Button : [NoButton, Primary, Middle, Secondary, Back, Forward]

	## The buttons held (`e.buttons.primary` in a `pointermove`: a drag).
	Buttons : { primary : Bool, secondary : Bool, middle : Bool, back : Bool, forward : Bool }

	## `Keyboard`: a click or a context menu from a key or assistive technology; its point
	## is the centre of the element.
	PointerKind : [Mouse, Pen, Touch, Keyboard]

	## One sample of a move (`samples`, `predicted`): the point, the point in the
	## element's box, the pressure and the time in ms.
	Sample : { x : F64, y : F64, local_x : F64, local_y : F64, pressure : F64, time : F64 }

	## A pointer or click event. Points in CSS px. `local`: the point in the border box of
	## the element whose handler runs, and that box's size. No target value: read a field
	## with `bind:` or `onchange`.
	PointerEvent : {
		x : F64,
		y : F64,
		local : { x : F64, y : F64, width : F64, height : F64 },

		## The move since the last event of this pointer (also under a pointer lock).
		movement : { x : F64, y : F64 },
		button : Input.Button,
		buttons : Input.Buttons,
		mods : Input.Mods,
		kind : Input.PointerKind,
		id : U64,
		is_primary : Bool,

		## 1 on a click, 2 on the second click of a double click, 3 on a triple; 0 for
		## other events.
		clicks : U64,

		## ms on the host's monotonic clock (`performance.now()` on the web).
		time : F64,

		## 0 to 1 (0.5 for a mouse with a button down, 0 with none).
		pressure : F64,
		tangential_pressure : F64,

		## Degrees: `tilt` -90 to 90 on each axis, `twist` 0 to 359.
		tilt : { x : F64, y : F64 },
		twist : F64,

		## The contact's size in CSS px (1 x 1 for a mouse).
		contact : { width : F64, height : F64 },

		## `pointermove`: the samples since the last call, oldest first, the last one is
		## this event; `predicted`: the host's guess of the next ones. Empty elsewhere.
		samples : List(Input.Sample),
		predicted : List(Input.Sample),
	}

	## A wheel turn or a trackpad scroll in CSS px (a line is the target's line height, a
	## page the scroll box's height), positive right, down and away. `zoom`: a pinch on a
	## trackpad, or Control (the physical key, on every OS) with the wheel: a zoom request.
	WheelEvent : { x : F64, y : F64, dx : F64, dy : F64, dz : F64, zoom : Bool, mods : Input.Mods }

	## A pointer of `Input.Pointers`: its id and point.
	Point : { id : U64, x : F64, y : F64 }

	## A click on the header of a sortable column: the column, from 0, and the direction.
	SortEvent : { column : U64, direction : [Asc, Desc] }

	## A drag of list rows: the places dragged, from 0, and the place before which they
	## go, both in the list before the move.
	Reorder : { from : List(U64), to : U64 }

	## The size of an element in CSS px (web) or points (macOS).
	Size : { width : F64, height : F64 }

	## The selection of a text, in Unicode scalar values; `start == end` is a caret.
	TextSelection : { start : U64, end : U64 }

	## The places of the selected rows of a list, from 0 (`Lazy.pick` gives their items).
	Places : List(U64)

	## The list after the drag: the items at `from` go before `to`, in their list order.
	## A `from` place past the end moves nothing; a `to` past the end puts them last.
	apply_reorder : List(a), Input.Reorder -> List(a)
	apply_reorder = |list, r| {
		var $moved = []
		var $before = []
		var $after = []
		var $place = 0
		for item in list {
			if r.from.contains($place) {
				$moved = $moved.append(item)
			} else if $place < r.to {
				$before = $before.append(item)
			} else {
				$after = $after.append(item)
			}
			$place = $place + 1
		}
		$before.concat($moved).concat($after)
	}

	## The pointer event of the event text, without the samples (`samples` and `predicted`
	## are empty). boink uses `pointer_samples` for a handler that reads them.
	pointer : Str -> Input.PointerEvent
	pointer = |ev| event_of(wire_of(ev, Bool.False))

	## The pointer event of the event text with its samples and predicted samples.
	pointer_samples : Str -> Input.PointerEvent
	pointer_samples = |ev| {
		w = wire_of(ev, Bool.True)
		{ ..event_of(w), samples: samples_of(w.samples), predicted: samples_of(w.predicted) }
	}

	## The wheel event of the event text.
	wheel : Str -> Input.WheelEvent
	wheel = |ev| {
		w = wire_of(ev, Bool.False).main
		c = |i| hundredths(w, i)
		{ x: c(0), y: c(1), dx: c(2), dy: c(3), dz: c(4), zoom: num(w, 5) != 0, mods: mods_of(num(w, 6)) }
	}

	## The pen's tilt as altitude and azimuth in radians (Pointer Events 3, 4.1.3): the same
	## data as `tilt`. Altitude is pi/2 for a pen upright, azimuth 0 along the x axis.
	altitude_azimuth : Input.PointerEvent -> { altitude : F64, azimuth : F64 }
	altitude_azimuth = |e| {
		tx = e.tilt.x
		ty = e.tilt.y
		half = F64.pi / 2.0
		rx = tx * F64.pi / 180.0
		ry = ty * F64.pi / 180.0
		if tx.abs() == 90.0 or ty.abs() == 90.0 {
			{ altitude: 0.0, azimuth: 0.0 }
		} else if tx == 0.0 and ty == 0.0 {
			{ altitude: half, azimuth: 0.0 }
		} else if tx == 0.0 {
			{ altitude: half - ry.abs(), azimuth: if (ty > 0.0) half else 3.0 * half }
		} else if ty == 0.0 {
			{ altitude: half - rx.abs(), azimuth: if (tx < 0.0) F64.pi else 0.0 }
		} else {
			a = F64.atan2({ y: ry.tan(), x: rx.tan() })
			{ altitude: F64.atan(1.0 / F64.sqrt(rx.tan() * rx.tan() + ry.tan() * ry.tan())), azimuth: if (a < 0.0) a + 2.0 * F64.pi else a }
		}
	}

	## The pointers that are down on an element, and what they did since the gesture began
	## (a pointer that goes down or up starts a new one). Pure Roc: any host with pointer
	## events. Feed it from `onpointerdown|capture`, `onpointermove` and `onpointerup` /
	## `onpointercancel`.
	Pointers :: { now : List(Input.Point), start : List(Input.Point) }.{
		none : Input.Pointers
		none = { now: [], start: [] }

		## A pointer went down: it joins, and the gesture starts again.
		down : Input.Pointers, Input.PointerEvent -> Input.Pointers
		down = |p, e| {
			now = p.now.drop_if(|q| q.id == e.id).append({ id: e.id, x: e.x, y: e.y })
			{ now, start: now }
		}

		## A pointer moved.
		moved : Input.Pointers, Input.PointerEvent -> Input.Pointers
		moved = |p, e| { now: p.now.map(|q| if (q.id == e.id) { ..q, x: e.x, y: e.y } else q), start: p.start }

		## A pointer went up or was canceled: it leaves, and the gesture starts again.
		up : Input.Pointers, Input.PointerEvent -> Input.Pointers
		up = |p, e| {
			now = p.now.drop_if(|q| q.id == e.id)
			{ now, start: now }
		}

		## The number of pointers down.
		count : Input.Pointers -> U64
		count = |p| p.now.len()

		## Two pointers: the scale and rotation (radians) since both went down, and the
		## centre now.
		pinch : Input.Pointers -> Try({ scale : F64, rotation : F64, x : F64, y : F64 }, [NotTwo])
		pinch = |p|
			match (p.start, p.now) {
				([a0, b0], [a1, b1]) => {
					d0 = F64.sqrt((b0.x - a0.x) * (b0.x - a0.x) + (b0.y - a0.y) * (b0.y - a0.y))
					d1 = F64.sqrt((b1.x - a1.x) * (b1.x - a1.x) + (b1.y - a1.y) * (b1.y - a1.y))
					r = F64.atan2({ y: b1.y - a1.y, x: b1.x - a1.x }) - F64.atan2({ y: b0.y - a0.y, x: b0.x - a0.x })
					# The turn the short way round, in -pi to pi.
					rotation = if (r > F64.pi) r - 2.0 * F64.pi else if (r < -F64.pi) r + 2.0 * F64.pi else r
					Ok({ scale: if (d0 == 0.0) 1.0 else d1 / d0, rotation, x: (a1.x + b1.x) / 2.0, y: (a1.y + b1.y) / 2.0 })
				}
				_ => Err(NotTwo)
			}

		## Any number of pointers: the move of their centre since the gesture began (a
		## two-finger pan).
		pan : Input.Pointers -> { dx : F64, dy : F64 }
		pan = |p| {
			c0 = centre(p.start)
			c1 = centre(p.now)
			{ dx: c1.x - c0.x, dy: c1.y - c0.y }
		}
	}
}

# The whole numbers of an event text: the event's, then (with `groups`) the samples after
# `;` and the predicted samples after `|`. One pass over the bytes, no allocation of
# substrings (`iter_utf8`).
Wire : { main : List(I64), samples : List(I64), predicted : List(I64) }

wire_of : Str, Bool -> Wire
wire_of = |ev, groups| {
	var $main = []
	var $samples = []
	var $predicted = []
	var $part = 0
	var $n = 0
	var $neg = Bool.False
	var $has = Bool.False
	for b in ev.iter_utf8() {
		if b >= '0' and b <= '9' {
			$n = $n * 10 + (b - '0').to_i64()
			$has = Bool.True
		} else if b == '-' {
			$neg = Bool.True
		} else {
			if $has {
				v = if ($neg) -$n else $n
				if $part == 0 {
					$main = $main.append(v)
				} else if $part == 1 {
					$samples = $samples.append(v)
				} else {
					$predicted = $predicted.append(v)
				}
			}
			$n = 0
			$neg = Bool.False
			$has = Bool.False
			if b == ';' or b == '|' {
				if !groups {
					break
				}
				$part = if (b == ';') 1 else 2
			}
		}
	}
	if $has {
		v = if ($neg) -$n else $n
		if $part == 0 {
			$main = $main.append(v)
		} else if $part == 1 {
			$samples = $samples.append(v)
		} else {
			$predicted = $predicted.append(v)
		}
	}
	{ main: $main, samples: $samples, predicted: $predicted }
}

num : List(I64), U64 -> I64
num = |w, i| w.get(i) ?? 0

hundredths : List(I64), U64 -> F64
hundredths = |w, i| num(w, i).to_f64() / 100.0

thousandths : List(I64), U64 -> F64
thousandths = |w, i| num(w, i).to_f64() / 1000.0

bit : I64, I64 -> Bool
bit = |x, b| I64.bitwise_and(x, b) != 0

mods_of : I64 -> Input.Mods
mods_of = |f| { primary: bit(f, 1), shift: bit(f, 2), alt: bit(f, 4), secondary: bit(f, 8) }

event_of : Wire -> Input.PointerEvent
event_of = |wire| {
	w = wire.main
	c = |i| hundredths(w, i)
	bs = num(w, 9)
	f = num(w, 10)
	{
		x: c(0),
		y: c(1),
		local: { x: c(2), y: c(3), width: c(4), height: c(5) },
		movement: { x: c(6), y: c(7) },
		button: match num(w, 8) {
			1 => Primary
			2 => Middle
			3 => Secondary
			4 => Back
			5 => Forward
			_ => NoButton
		},
		buttons: { primary: bit(bs, 1), secondary: bit(bs, 2), middle: bit(bs, 4), back: bit(bs, 8), forward: bit(bs, 16) },
		mods: mods_of(f),
		kind: match num(w, 11) {
			1 => Pen
			2 => Touch
			3 => Keyboard
			_ => Mouse
		},
		id: num(w, 12).to_u64_wrap(),
		is_primary: bit(f, 16),
		clicks: num(w, 13).to_u64_wrap(),
		time: thousandths(w, 14),
		pressure: thousandths(w, 15),
		tangential_pressure: thousandths(w, 16),
		tilt: { x: c(17), y: c(18) },
		twist: c(19),
		contact: { width: c(20), height: c(21) },
		samples: [],
		predicted: [],
	}
}

samples_of : List(I64) -> List(Input.Sample)
samples_of = |w|
	w.chunks_of(6).map(|s| { x: hundredths(s, 0), y: hundredths(s, 1), local_x: hundredths(s, 2), local_y: hundredths(s, 3), pressure: thousandths(s, 4), time: thousandths(s, 5) })

centre : List(Input.Point) -> { x : F64, y : F64 }
centre = |ps| {
	n = ps.len().to_f64()
	if n == 0.0 {
		{ x: 0.0, y: 0.0 }
	} else {
		{ x: ps.fold(0.0, |a, q| a + q.x) / n, y: ps.fold(0.0, |a, q| a + q.y) / n }
	}
}

# The fixed point: hundredths of a px, negatives, and a missing number is 0.
expect {
	e = Input.pointer("12345 -250 100 200 3000 4000 -5 7 1 1 17 0 3 1 1500000 500 0 0 0 0 100 100")
	e.x == 123.45 and e.y == -2.5 and e.local == { x: 1.0, y: 2.0, width: 30.0, height: 40.0 } and e.movement == { x: -0.05, y: 0.07 }
}

expect {
	e = Input.pointer("12345 -250 100 200 3000 4000 -5 7 1 1 17 0 3 1 1500000 500 0 0 0 0 100 100")
	e.button == Primary and e.buttons.primary and !e.buttons.secondary and e.mods == { primary: Bool.True, shift: Bool.False, alt: Bool.False, secondary: Bool.False } and e.is_primary and e.kind == Mouse and e.id == 3 and e.clicks == 1 and e.time == 1500.0 and e.pressure == 0.5 and e.contact == { width: 1.0, height: 1.0 }
}

# Empty, and the old six-number wire (rounded px then): the rest is 0.
expect {
	e = Input.pointer("")
	e.x == 0.0 and e.button == NoButton and e.kind == Mouse and e.clicks == 0 and e.samples == [] and !e.is_primary
}

expect {
	e = Input.pointer("10 20 1 2 30 40")
	e.x == 0.1 and e.local.height == 0.4 and e.movement == { x: 0.0, y: 0.0 } and e.button == NoButton
}

# Every button and kind, the button bits, the pen fields.
expect [0, 1, 2, 3, 4, 5, 6].map(|b| Input.pointer("0 0 0 0 0 0 0 0 ${b.to_str()}").button) == [NoButton, Primary, Middle, Secondary, Back, Forward, NoButton]
expect [0, 1, 2, 3, 9].map(|k| Input.pointer("0 0 0 0 0 0 0 0 0 0 0 ${k.to_str()}").kind) == [Mouse, Pen, Touch, Keyboard, Mouse]
expect Input.pointer("0 0 0 0 0 0 0 0 0 30").buttons == { primary: Bool.False, secondary: Bool.True, middle: Bool.True, back: Bool.True, forward: Bool.True }
expect Input.pointer("0 0 0 0 0 0 0 0 0 0 14").mods == { primary: Bool.False, shift: Bool.True, alt: Bool.True, secondary: Bool.True }

expect {
	e = Input.pointer("0 0 0 0 0 0 0 0 0 0 0 1 7 0 0 750 -250 4500 -3000 18000 250 300")
	e.kind == Pen and e.pressure == 0.75 and e.tangential_pressure == -0.25 and e.tilt == { x: 45.0, y: -30.0 } and e.twist == 180.0 and e.contact == { width: 2.5, height: 3.0 }
}

# The sample groups: `pointer` stops at `;`, `pointer_samples` reads both lists.
expect Input.pointer("100 200 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0;1 2 3 4 500 1000").samples == []

expect {
	e = Input.pointer_samples("100 200 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0;100 200 0 0 500 1000 150 250 5 5 0 2000|175 275 0 0 0 3000")
	e.x == 1.0
		and e.samples == [{ x: 1.0, y: 2.0, local_x: 0.0, local_y: 0.0, pressure: 0.5, time: 1.0 }, { x: 1.5, y: 2.5, local_x: 0.05, local_y: 0.05, pressure: 0.0, time: 2.0 }]
		and e.predicted == [{ x: 1.75, y: 2.75, local_x: 0.0, local_y: 0.0, pressure: 0.0, time: 3.0 }]
}

expect Input.pointer_samples("0 0").samples == [] and Input.pointer_samples("0 0;|").predicted == []

# The wheel: sub-pixel deltas, the zoom flag, the mods.
expect Input.wheel("1000 2000 -50 125 0 1 1") == { x: 10.0, y: 20.0, dx: -0.5, dy: 1.25, dz: 0.0, zoom: Bool.True, mods: { primary: Bool.True, shift: Bool.False, alt: Bool.False, secondary: Bool.False } }
expect Input.wheel("").zoom == Bool.False

# Altitude and azimuth of the tilt.
expect Input.altitude_azimuth(Input.pointer("")) == { altitude: F64.pi / 2.0, azimuth: 0.0 }
expect Input.altitude_azimuth(Input.pointer("0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 9000 0")).altitude == 0.0

expect {
	a = Input.altitude_azimuth(Input.pointer("0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 4500"))
	(a.azimuth - F64.pi / 2.0).abs() < 0.000001 and (a.altitude - F64.pi / 4.0).abs() < 0.000001
}

expect {
	a = Input.altitude_azimuth(Input.pointer("0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 4500 4500"))
	(a.azimuth - F64.pi / 4.0).abs() < 0.000001 and a.altitude > 0.0 and a.altitude < F64.pi / 2.0
}

# Gestures: a pinch that doubles and turns a quarter, a pan, and a pointer that leaves.
expect {
	at = |id, x, y| { ..Input.pointer(""), id, x, y }
	p = Input.Pointers.none.down(at(1, 0.0, 0.0)).down(at(2, 10.0, 0.0)).moved(at(2, 0.0, 20.0))
	match p.pinch() {
		Ok(g) => (g.scale - 2.0).abs() < 0.000001 and (g.rotation - F64.pi / 2.0).abs() < 0.000001 and g.x == 0.0 and g.y == 10.0
		Err(_) => Bool.False
	}
}

expect {
	at = |id, x, y| { ..Input.pointer(""), id, x, y }
	p = Input.Pointers.none.down(at(1, 0.0, 0.0)).down(at(2, 10.0, 0.0)).moved(at(1, 4.0, 6.0)).moved(at(2, 14.0, 6.0))
	p.pan() == { dx: 4.0, dy: 6.0 } and p.count() == 2
}

expect {
	at = |id, x, y| { ..Input.pointer(""), id, x, y }
	p = Input.Pointers.none.down(at(1, 0.0, 0.0)).down(at(2, 10.0, 0.0)).up(at(1, 0.0, 0.0))
	p.count() == 1 and p.pinch() == Err(NotTwo) and p.pan() == { dx: 0.0, dy: 0.0 }
}

# One row down and up: `to` is a place of the list before the move.
expect Input.apply_reorder([1, 2, 3, 4], { from: [0], to: 3 }) == [2, 3, 1, 4] and Input.apply_reorder([1, 2, 3, 4], { from: [3], to: 0 }) == [4, 1, 2, 3]

# A row that goes before itself or before the next one does not move.
expect Input.apply_reorder([1, 2, 3], { from: [1], to: 1 }) == [1, 2, 3] and Input.apply_reorder([1, 2, 3], { from: [1], to: 2 }) == [1, 2, 3]

# Rows apart from each other keep their list order, whatever the order and repeats of `from`.
expect Input.apply_reorder([1, 2, 3, 4, 5], { from: [3, 1, 3], to: 3 }) == [1, 3, 2, 4, 5]
expect Input.apply_reorder([1, 2, 3, 4, 5], { from: [0, 4], to: 2 }) == [2, 1, 5, 3, 4]

# Past the end, nothing to move and an empty list.
expect Input.apply_reorder([1, 2, 3], { from: [0], to: 3 }) == [2, 3, 1] and Input.apply_reorder([1, 2, 3], { from: [0], to: 99 }) == [2, 3, 1]
expect Input.apply_reorder([1, 2, 3], { from: [3, 99], to: 0 }) == [1, 2, 3] and Input.apply_reorder([1, 2, 3], { from: [], to: 0 }) == [1, 2, 3]
expect {
	none : List(U64)
	none = []
	Input.apply_reorder(none, { from: [0], to: 0 }) == []
}

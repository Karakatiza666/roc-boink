## The two discs of the poster: where they are, and a drag of one. A place is the centre in percent of
## the poster, so it holds when the window changes its size. `Rest` is the place that app.css gives: the
## stored one (www/site.js), else that of the design.
import core.Input

Discs :: {}.{
	Place : [Rest, At({ x : F64, y : F64 })]

	## `dx` and `dy`: from the pointer to the centre of the disc that it holds, in px.
	State : { one : Place, two : Place, held : [None, One({ dx : F64, dy : F64 }), Two({ dx : F64, dy : F64 })] }

	rest : State
	rest = { one: Rest, two: Rest, held: None }

	## A press on a disc. The event's `local` is the point in the disc's own box.
	grab : Input.PointerEvent -> { dx : F64, dy : F64 }
	grab = |e| { dx: e.local.width / 2 - e.local.x, dy: e.local.height / 2 - e.local.y }

	## A move over the poster, whose box is the event's `local`. The centre stays in the poster.
	move : State, Input.PointerEvent -> State
	move = |s, e|
		match s.held {
			None => s
			One(d) => { ..s, one: at(e, d) }
			Two(d) => { ..s, two: at(e, d) }
		}

	## The style of the poster: the places that are not `Rest`.
	style : State -> Str
	style = |s| "${place(s.one, "1")}${place(s.two, "2")}"
}

at : Input.PointerEvent, { dx : F64, dy : F64 } -> Discs.Place
at = |e, d| At({ x: percent(e.local.x + d.dx, e.local.width), y: percent(e.local.y + d.dy, e.local.height) })

percent : F64, F64 -> F64
percent = |v, size| if (size <= 0 or v <= 0) 0 else if (v >= size) 100 else v / size * 100

place : Discs.Place, Str -> Str
place = |p, n|
	match p {
		Rest => ""
		At({ x, y }) => "--x${n}: ${x.to_str()}%; --y${n}: ${y.to_str()}%;"
	}

expect percent(50, 200) == 25
expect percent(-3, 200) == 0
expect Discs.style(Discs.rest) == ""

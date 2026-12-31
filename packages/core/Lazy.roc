## The options of a lazy `{#each}` (`Lazy.{}` for the defaults). A lazy each mounts only
## the rows in view: the host owns the window (it finds the scroll box, measures the rows,
## sizes the spacers and keeps the focus pin), and the engine mounts the rows at places
## `[start, end)` of the list, plus the row that holds the focus. A host with no layout
## (TestHost, the native specs, SSR) mounts places `[0, initial)`.
Lazy(s) := {
	## Rows mounted before the host knows the layout, and on hosts with no layout.
	initial : U64 ?? 50,

	## Rows mounted past each edge of the view.
	overscan : U64 ?? 4,

	## The host keeps `:nth-child(An+B)` true for each `A` that divides `stripe`.
	stripe : U64 ?? 2,

	## L3 only: the range handler (the rows in view, `Lazy.Shown`). A template uses `onrange=` (with write labels).
	on_range ?: (Lazy.Shown, s -> s),

	## L3 only, a paged list (`Lift.each_paged`): the number of places, of which the app holds one
	## page. A template writes `lazy={{ count: total, offset: first, placeholder: blank }}`.
	count ?: (s -> U64),

	## L3 only, a paged list: the place of the first item of the page the app holds (default 0).
	offset ?: (s -> U64),
}.{

	## The rows in view: places `start` to `end` (exclusive) of `len`. `pinned` is the
	## place of the row that holds the focus.
	Shown : { start : U64, end : U64, len : U64, pinned : Try(U64, [None]) }

	## The items at `places` of a list, in the order of `places` (the rows that a
	## selection names, mounted or not). A place past the end is left out.
	pick : List(a), List(U64) -> List(a)
	pick = |list, places| places.keep_oks(|place| list.get(place))

	## The items at `places` of a paged list whose page `list` starts at place `offset`, in the
	## order of `places`. A place outside the page is left out.
	pick_paged : List(a), U64, List(U64) -> List(a)
	pick_paged = |list, offset, places| places.keep_oks(|place| if (place < offset) Err(OutOfBounds) else list.get(place - offset))

	## The static options text of a lazy each (`View.EachBy` kind 3): "<initial> <overscan> <stripe> <flags>".
	## Flag 1: the items read outer fields (as an `each_with`); flag 2: a selection.
	options : Lazy(s), U64 -> Str
	options = |o, flags| "${o.initial.to_str()} ${o.overscan.to_str()} ${o.stripe.to_str()} ${flags.to_str()}"

	## The numbers of an options text (`options`), in its order; 0 for a missing one.
	numbers : Str -> { initial : U64, overscan : U64, stripe : U64, flags : U64 }
	numbers = |text| {
		ns = text.split_on(" ").map(|w| U64.from_str(w) ?? 0)
		{ initial: ns.get(0) ?? 50, overscan: ns.get(1) ?? 4, stripe: ns.get(2) ?? 2, flags: ns.get(3) ?? 0 }
	}

	## The event data of a range: "<start> <end> <len> <pinned or ->".
	data : Lazy.Shown -> Str
	data = |r| {
		pin = match r.pinned {
			Ok(p) => p.to_str()
			Err(None) => "-"
		}
		"${r.start.to_str()} ${r.end.to_str()} ${r.len.to_str()} ${pin}"
	}

	## The rows in view of event data (`data`). Data that does not parse is an empty range.
	shown : Str -> Lazy.Shown
	shown = |ev|
		match ev.split_on(" ") {
			[a, b, c, p] =>
				match (U64.from_str(a), U64.from_str(b), U64.from_str(c)) {
					(Ok(start), Ok(end), Ok(len)) => { start, end, len, pinned: U64.from_str(p).map_err(|_| None) }
					_ => empty
				}
			_ => empty
		}
}

empty : Lazy.Shown
empty = { start: 0, end: 0, len: 0, pinned: Err(None) }

expect {
	d : Lazy({})
	d = Lazy.{}
	d.initial == 50 and d.overscan == 4 and d.stripe == 2 and d.options(0) == "50 4 2 0"
}

expect {
	o : Lazy({})
	o = Lazy.{ initial: 7 }
	o.initial == 7 and o.overscan == 4 and Lazy.numbers(o.options(2)) == { initial: 7, overscan: 4, stripe: 2, flags: 2 }
}

expect {
	r = { start: 3, end: 9, len: 40, pinned: Ok(1) }
	Lazy.shown(Lazy.data(r)) == r and Lazy.shown("3 9 40 -") == { ..r, pinned: Err(None) } and Lazy.shown("x 9 40 -") == empty and Lazy.shown("") == empty
}

expect Lazy.pick(["a", "b", "c"], [0, 2]) == ["a", "c"] and Lazy.pick(["a", "b", "c"], [2, 0]) == ["c", "a"]
expect Lazy.pick(["a", "b"], [1, 2, 99]) == ["b"] and Lazy.pick(["a"], []) == []
expect {
	none : List(Str)
	none = []
	Lazy.pick(none, [0]) == []
}
expect Lazy.pick_paged(["a", "b", "c"], 10, [9, 10, 12, 13]) == ["a", "c"] and Lazy.pick_paged(["a", "b"], 0, [1, 0]) == ["b", "a"]

import Ref

## A box with a size, and the boxes that it owns.
Thing(k) :: { name : Str, size : I64, kind : [Plain, Kind(k)], rows : List(Thing.Row(k)) }.{

	## `line`: the line of the item. `depth`: how many things own it.
	Row(k) : { line : U32, depth : U64, name : Str, size : I64, kind : [Plain, Kind(k)] }

	box : I64 -> Thing(k)
	box = |size| { name: "", size, kind: Plain, rows: [] }

	is : Thing(k), k -> Thing(k)
	is = |t, kind| { ..t, kind: Kind(kind) }

	named : Thing(k), Ref -> Thing(k)
	named = |t, ref| { ..t, name: ref.show() }

	own : Thing(k), U32, Thing(k) -> Thing(k)
	own = |t, line, kid| { ..t, rows: t.rows.concat(Thing.rows(kid, line)) }

	## The thing at `line`, then those that it owns.
	rows : Thing(k), U32 -> List(Thing.Row(k))
	rows = |t, line|
		if t.size > 0 {
			[{ line, depth: 0, name: t.name, size: t.size, kind: t.kind }].concat(t.rows.map(|row| { ..row, depth: row.depth + 1 }))
		} else {
			crash "the thing ${t.name} (line ${line.to_str()}): the size of a box is above 0"
		}
}

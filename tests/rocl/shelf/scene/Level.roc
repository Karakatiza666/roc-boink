import Thing

## A list of things, and the value that an app reads.
Level(k) :: { rows : List(Thing.Row(k)) }.{

	Built(k) :: { rows : List(Thing.Row(k)) }.{
		rows : Level.Built(k) -> List(Thing.Row(k))
		rows = |b| b.rows
	}

	new : {} -> Level(k)
	new = |_| { rows: [] }

	own : Level(k), U32, Thing(k) -> Level(k)
	own = |level, line, thing| { rows: level.rows.concat(Thing.rows(thing, line)) }

	build : Level(k) -> Level.Built(k)
	build = |level| { rows: level.rows }
}

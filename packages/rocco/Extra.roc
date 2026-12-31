import debug.Debug
import terrain.Terrain
import troops.Troops

## The state of the optional parts of `Kit`, all in one list. A field of its own for each part would
## make `Kit` and `Show` wider, and the wasm of each game about 3 KB larger, also of a game that does
## not have the part: a turn moves these records many times. So the state of a new part goes into
## `Extra.Parts`.
##
## The list is empty for a game with no such part. Each field of `Parts` has one item, or none for a
## part that the spec does not have.
Extra :: { place : List(Extra.Parts) }.{
	Parts : { grounds : List(Terrain), crowds : List(Troops), panels : List(Debug.State) }

	none : Extra
	none = { place: [] }

	new : Extra.Parts -> Extra
	new = |parts| if (parts.grounds.is_empty() and parts.crowds.is_empty() and parts.panels.is_empty()) Extra.none else { place: [parts] }

	## The parts for a look at them. Use `take` for a change: the place still has these lists, so a
	## change would copy them.
	get : Extra -> Extra.Parts
	get = |{ place }| place.first() ?? no_parts

	## The parts, and their empty place for `put`. The lists have one owner then, so a change is in
	## place and allocates nothing.
	take : Extra -> (Extra.Parts, Extra)
	take = |{ place }|
		match place.replace(0, no_parts) {
			Ok({ list, prev }) => (prev, { place: list })
			Err(_) => (no_parts, Extra.none)
		}

	put : Extra, Extra.Parts -> Extra
	put = |{ place }, parts| if (place.is_empty()) Extra.new(parts) else { place: place.set(0, parts) ?? [] }

	edit : Extra, (Extra.Parts -> Extra.Parts) -> Extra
	edit = |extra, f| {
		(parts, place) = extra.take()
		place.put(f(parts))
	}
}

no_parts : Extra.Parts
no_parts = { grounds: [], crowds: [], panels: [] }

# A part goes into an empty place, and `take` leaves the place that it got as it was.
expect {
	one = Extra.none.edit(|p| { ..p, panels: [Debug.none] })
	(parts, place) = one.take()
	one.get().panels.len() == 1 and place.get().panels.is_empty() and place.put(parts).get().panels.len() == 1
}

# A game with no part has an empty list, also after a change.
expect Extra.new(no_parts).place.is_empty() and Extra.none.edit(|p| p).place.is_empty()

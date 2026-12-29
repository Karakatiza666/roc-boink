## A value in a place of its own, so that a turn of the frame loop does not copy its bytes into the
## new model. The model holds the list with the one item. A turn takes the value out, changes it,
## and puts it back into the same list, which allocates nothing.
##
## ```roc
## (stage, place) = play.stage.take()
## { ..play, stage: place.put(stage.turn()) }
## ```
##
## A function that ends early gives back the value it got, and there the place is still full: `take`
## empties the place in its answer only. So nothing is lost by an error, or by a crash in the write
## of a task, for which the host keeps the old model.
Held(a) :: { item : List([In(a), Out]) }.{

	## This allocates the place: call it in `init!` or in a load task.
	new : a -> Held(a)
	new = |value| { item: [In(value)] }

	## The value, for a look at it. Use `take` for a change: a value from `get` still belongs to
	## the place, so a change copies its lists.
	get : Held(a) -> a
	get = |held|
		match held.item.first() {
			Ok(In(value)) => value
			_ => crash "Held.get: the value is taken out"
		}

	## The value, and its empty place for `put`.
	take : Held(a) -> (a, Held(a))
	take = |{ item }| {
		# After `first` the list would still hold the value, and the next change would copy it.
		match List.replace(item, 0, Out) {
			Ok({ list, prev }) =>
				match prev {
					In(value) => (value, { item: list })
					Out => crash "Held.take: the value is taken out already"
				}
			Err(_) => crash "Held.take: no place"
		}
	}

	put : Held(a), a -> Held(a)
	put = |{ item }, value| { item: item.set(0, In(value)) ?? [] }

	## Change the value in its place.
	edit : Held(a), (a -> a) -> Held(a)
	edit = |held, f| {
		(value, place) = held.take()
		place.put(f(value))
	}
}

expect Held.new([1.U8]).edit(|l| l.append(2)).get() == [1, 2]

expect {
	(value, place) = Held.new(7.U8).take()
	value == 7 and place.put(8).get() == 8
}

# `take` leaves the place that it got as it was.
expect {
	full = Held.new([1.U8, 2])
	(value, place) = full.take()
	place.put(value.append(3)).get() == [1, 2, 3] and full.get() == [1, 2]
}

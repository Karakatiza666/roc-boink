## Spike: generic hosted functions. A type variable appears only inside a Box.
Host :: [].{
	## Start a child fiber. The host calls the boxed function on the child's
	## fiber; it gives the result as a thunk, which the host keeps (erased).
	spawn! : Box(({} => Box(({} -> a)))) => U64

	## Wait for a child. 3: done, 2: crashed.
	join! : U64 => U16

	## The result thunk of a done child (the host adds a reference).
	take! : U64 => Box(({} -> a))

	## Variant B: the child gives a plain Box(a). The host cannot drop it.
	spawn_box! : Box(({} => Box(a))) => U64

	## Variant B: move the Box(a) out (once).
	take_box! : U64 => Box(a)

	sleep! : U64 => {}

	log! : Str => {}
}

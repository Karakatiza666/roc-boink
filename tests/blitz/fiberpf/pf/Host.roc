## Spike: generic hosted functions. A type variable appears only inside a Box.
Host :: [].{
	## A child id, typed by its result (Roc nightly-2026-12-24 and later need a typed
	## handle for a type variable in a hosted result).
	Child(a) := [Child(U64)]

	## Start a child fiber. The host calls the boxed function on the child's
	## fiber; it gives the result as a thunk, which the host keeps (erased).
	spawn! : Box(({} => Box(({} -> a)))) => U64

	## Wait for a child. 3: done, 2: crashed.
	join! : U64 => U16

	## The result thunk of a done child (the host adds a reference).
	take! : Host.Child(a) => Box(({} -> a))

	## Variant B: the child gives a plain Box(a). The host cannot drop it.
	spawn_box! : Box(({} => Box(a))) => U64

	## Variant B: move the Box(a) out (once).
	take_box! : Host.Child(a) => Box(a)

	sleep! : U64 => {}

	log! : Str => {}
}

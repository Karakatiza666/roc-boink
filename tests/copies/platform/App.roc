## The app of the copy check (tests/copies): `cases` cases, `init(case, n)` makes the model of
## case `case` with `n` entities, `turn(model, case)` is one turn of the frame loop.
App(model) := {
	cases : U64,
	init : U64, U64 -> model,
	turn : model, U64, List(U8) -> model,
}

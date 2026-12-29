## The app of the copy check with a turn that has effects: `App` with `turn!`.
Acts(model) := {
	cases : U64,
	init : U64, U64 -> model,
	turn! : model, U64, List(U8) => model,
}

## The state of the live parts of the pages: one record for all of them, a field of the page's
## model. It starts again when a page opens. A page with a live part has `Binds : { demo : Demo.State }`.
Demo :: {}.{
	State : { count : I64, todos : List({ id : U64, text : Str }) }

	start : State
	start = {
		count: 0,
		todos: [{ id: 1, text: "Read about keys" }, { id: 2, text: "Drop this item" }, { id: 3, text: "Empty the list" }],
	}
}

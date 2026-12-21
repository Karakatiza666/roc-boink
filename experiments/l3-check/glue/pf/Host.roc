## L0 (b): the L3 TodoMVC Model, its type lines copied from examples/todomvc_l3/app.roc.
## `Extra` tests the shapes TodoMVC does not have. A `left ?: U64` field is refused:
## "host boundary forbids optional fields".
Host :: [].{
	Todo : { id : Str, title : Str, done : Bool, editing : Bool, draft : Str }
	Model : { todos : List(Todo), draft : Str, filter : Str, next_id : U64 }

	Mode := [All, Active, Done(U64)]
	Extra : { mode : Mode, inline : [On, Off(Str)], pair : (Str, U64), nest : { a : { b : List(List(Str)) } } }

	dump! : Model => {}
	dump_extra! : Extra => {}
}

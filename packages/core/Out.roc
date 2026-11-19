## The shapes of holes and handlers, lifted to the root model. The host calls
## them with the root model, the env and depth 0. Each kind has its own type,
## so a call site only dispatches over the functions of its kind
## (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.4).
Out :: [].{

	## Index path of the `each` items around a hole, outermost first.
	Env : List(U64)

	## Text of a text node, a hole of any kind (property, live widget state,
	## flag, style), a `show` flag ("" is false), or a `switch` key.
	Text(s) : (s, List(U64), U64 -> Str)

	## Item keys of an `each`.
	Keys(s) : (s, List(U64), U64 -> List(Str))

	## A handler: model, env, depth, event data. It gives the new model.
	Fn(s) : (s, List(U64), U64, Str -> s)

	## An effect reply: model, env, depth. Its own type, so a reply call does
	## not dispatch over the handlers.
	Reply(s) : (s, List(U64), U64 -> s)

	## The gate of a scope (`Lift.each_eq`, `Lift.focus_eq`): the model before and
	## after a full write, the env, the depth, and for each new item of an `each`
	## the index of its key in the old list (`U64.highest` for a new key). It
	## gives one Bool for each new item: True when that item changed and must
	## refresh. With no indexes (a `focus`, or the first call for an `each`) it
	## gives [] when the part is equal and [True] when it is not.
	Diff(s) : (s, s, List(U64), U64, List(U64) -> List(Bool))

	## The test of a `remove_if`: model, env, depth, event data.
	Pred(s) : (s, List(U64), U64, Str -> Bool)

	## Call a text hole at the root.
	str : Out.Text(s), s, List(U64) -> Str
	str = |f, s, env| f(s, env, 0)

	keys : Out.Keys(s), s, List(U64) -> List(Str)
	keys = |f, s, env| f(s, env, 0)

	## A text hole that is a flag (a boolean attribute, a `show`): "" is false.
	flag : Out.Text(s), s, List(U64) -> Bool
	flag = |f, s, env| f(s, env, 0) != ""

	## Run a handler at the root.
	new : Out.Fn(s), s, List(U64), Str -> s
	new = |f, s, env, ev| f(s, env, 0, ev)
}

## The shapes of holes and handlers, lifted to the root model. The host calls
## them with the root model, the env and depth 0. Each kind has its own type,
## so a call site only dispatches over the functions of its kind
## (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.4).
Out :: [].{

	## Index path of the `each` items around a hole, outermost first.
	Env : List(U64)

	## Text of a text node, attribute, property, style, or `switch` key.
	Text(s) : (s, List(U64), U64 -> Str)

	## Value of a boolean attribute, a `show` or a `focus_try`.
	Flag(s) : (s, List(U64), U64 -> Bool)

	## Item keys of an `each`.
	Keys(s) : (s, List(U64), U64 -> List(Str))

	## A handler: model, env, depth, event data. It gives the new model.
	Fn(s) : (s, List(U64), U64, Str -> s)

	## An effect reply: model, env, depth. Its own type, so a reply call does
	## not dispatch over the handlers.
	Reply(s) : (s, List(U64), U64 -> s)

	## The test of a `remove_if`: model, env, depth, event data.
	Pred(s) : (s, List(U64), U64, Str -> Bool)

	## Call a text hole at the root.
	str : Out.Text(s), s, List(U64) -> Str
	str = |f, s, env| f(s, env, 0)

	keys : Out.Keys(s), s, List(U64) -> List(Str)
	keys = |f, s, env| f(s, env, 0)

	flag : Out.Flag(s), s, List(U64) -> Bool
	flag = |f, s, env| f(s, env, 0)

	## Run a handler at the root.
	new : Out.Fn(s), s, List(U64), Str -> s
	new = |f, s, env, ev| f(s, env, 0, ev)
}

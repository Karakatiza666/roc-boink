import pf.Effect
import html.Html

## A Shpadoinkle continuation: how one event changes the state `a`.
##
## Use `Cont(Model)` as the app's `Msg`, and `run` as its `update`.
Cont(a) := [
	## A pure state change.
	Pure(a -> a),
	## A state change that also asks for effects. Each effect reply is again a
	## continuation, applied to the state at the time the reply arrives.
	Io(a -> (a, List(Effect.Effect(Cont(a))))),
].{
	pure : (a -> a) -> Cont(a)
	pure = |f| Pure(f)

	io : (a -> (a, List(Effect.Effect(Cont(a))))) -> Cont(a)
	io = |f| Io(f)

	## Replace the state with `value`.
	set : a -> Cont(a)
	set = |value| Pure(|_| value)

	## Leave the state as it is.
	keep : {} -> Cont(a)
	keep = |{}| Pure(|state| state)

	## Apply a continuation to the state. This is the whole `update` function.
	run : Cont(a), a -> (a, List(Effect.Effect(Cont(a))))
	run = |cont, state|
		match cont {
			Pure(f) => (f(state), [])
			Io(f) => f(state)
		}

	## liftC for one continuation: make a continuation on the part `a` work on
	## the whole `b`, through a lens (`set`, `get`).
	lift : Cont(a), (a, b -> b), (b -> a) -> Cont(b)
	lift = |cont, set_part, get_part|
		match cont {
			Pure(f) => Pure(|whole| set_part(f(get_part(whole)), whole))
			Io(f) =>
				Io(
					|whole| {
						(part, effects) = f(get_part(whole))
						(set_part(part, whole), effects.map(|e| e.map(|reply| Cont.lift(reply, set_part, get_part))))
					},
				)
		}

	## liftC for a view: a view of the part `a` becomes a view of the whole `b`.
	lift_html : Html(Cont(a)), (a, b -> b), (b -> a) -> Html(Cont(b))
	lift_html = |view, set_part, get_part| view.map(|cont| Cont.lift(cont, set_part, get_part))
}

expect {
	(state, effects) = Cont.pure(|n| n + 1).run(41)
	state == 42 and effects.len() == 0
}

expect {
	lens_set = |l, (_, b)| (l, b)
	lens_get = |(a, _)| a
	(state, _) = Cont.set(7).lift(lens_set, lens_get).run((1, "kept"))
	state == (7, "kept")
}

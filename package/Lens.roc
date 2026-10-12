## A lens with a modify function. It has no `set`: `get` then `set` copies the
## model, `over` writes in place (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 5.1).
Lens(s, a) := { get : s -> a, over : s, (a -> a) -> s }.{
	new : (s -> a), (s, (a -> a) -> s) -> Lens(s, a)
	new = |get, over| { get, over }

	## Read the part.
	read : Lens(s, a), s -> a
	read = |lens, s| (lens.get)(s)

	## Change the part in place.
	modify : Lens(s, a), s, (a -> a) -> s
	modify = |lens, s, f| (lens.over)(s, f)

	## A lens to a part of a part.
	compose : Lens(s, a), Lens(a, b) -> Lens(s, b)
	compose = |outer, inner| {
		get: |s| (inner.get)((outer.get)(s)),
		over: |s, f| (outer.over)(s, |a| (inner.over)(a, f)),
	}
}

expect {
	pair = Lens.new(|(a, _)| a, |(a, b), f| (f(a), b))
	inner = Lens.new(|r| r.n, |r, f| { ..r, n: f(r.n) })
	l = pair.compose(inner)
	l.read(({ n: 1 }, "x")) == 1 and l.modify(({ n: 1 }, "x"), |n| n + 1) == ({ n: 2 }, "x")
}

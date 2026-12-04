View(s) := [
	TextOf((s -> Str)),
	El(List(View.Attr(s)), List(View(s))),
	Each((s -> List(Str)), View(s)),
	Switch((s -> Str), (Str -> View(s))),
	Sub(View.Attr(s)),
].{
	Ctx(s) := {
		send! : ({} => (s -> s)) => {},
		access! : (s -> s) => s,
	}
	Attr(s) := [With((s, View.Ctx(s) => s))]
	Zoom(s, a) : {
		get : s -> a,
		over : s, (a -> a) -> s,
		take! : s, (s, a => s) => s,
		put : s, a -> s,
	}

	each : (s -> List(a)), (s, (List(a) -> List(a)) -> s), (a -> Str), View(a) -> View(s)
	each = |get, over, key, item| Each(|s| get(s).map(key), lift(item, item_zoom(get, over)))

	text_of : (s -> Str) -> View(s)
	text_of = |f| TextOf(f)

	render : View(s), s -> Str
	render = |node, s|
		match node {
			TextOf(h) => h(s)
			El(_, cs) => Str.join_with(cs.map(|c| View.render(c, s)), "")
			Each(keys, item) => Str.join_with(keys(s).map(|_| View.render(item, s)), "")
			Switch(k, br) => View.render(br(k(s)), s)
			Sub(_) => ""
		}
}

first : List(a) -> a
first = |xs|
	match xs {
		[x, ..] => x
		_ => crash "empty"
	}

ctx_zoom : View.Ctx(s), View.Zoom(s, a) -> View.Ctx(a)
ctx_zoom = |ctx, z| {
	send!: |t!| (ctx.send!)(|n| lift_reply(t!(n), z)),
	access!: |r| (z.get)((ctx.access!)(lift_reply(r, z))),
}

lift_reply : (a -> a), View.Zoom(s, a) -> (s -> s)
lift_reply = |f, z| |s| (z.over)(s, f)

lift_act : (a, View.Ctx(a) => a), View.Zoom(s, a) -> (s, View.Ctx(s) => s)
lift_act = |k, z| |s, ctx| (z.take!)(s, |s1, part| (z.put)(s1, k(part, ctx_zoom(ctx, z))))

lift_attr : View.Attr(a), View.Zoom(s, a) -> View.Attr(s)
lift_attr = |attr, z|
	match attr {
		With(k) => With(lift_act(k, z))
	}

lift : View(a), View.Zoom(s, a) -> View(s)
lift = |node, z|
	match node {
		TextOf(h) => TextOf(|s| h((z.get)(s)))
		El(attrs, cs) => El(attrs.map(|a| lift_attr(a, z)), cs.map(|c| lift(c, z)))
		Each(keys, item) => Each(|s| keys((z.get)(s)), lift(item, z))
		Switch(k, branch) => Switch(|s| k((z.get)(s)), |key| lift(branch(key), z))
		Sub(a) => Sub(lift_attr(a, z))
	}

item_zoom : (s -> List(a)), (s, (List(a) -> List(a)) -> s) -> View.Zoom(s, a)
item_zoom = |get_list, over_list| {
	get: |s| first(get_list(s)),
	over: |s, f| over_list(s, |xs| xs.map(f)),
	take!: |s, k!| k!(s, first(get_list(s))),
	put: |s, a| over_list(s, |xs| xs.map(|_| a)),
}

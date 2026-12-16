import Query

main! = |_args| {
	q0 : Query(Str, [Oops])
	q0 = Query.empty(10)
	a = q0.started("u/1", 5)
	b = a.finished("u/1", Ok("ann"), 10)
	echo!("A ${Str.inspect(a.get("u/1"))}\n")
	echo!("B ${Str.inspect(b.get("u/1"))}\n")
	echo!("M ${b.marker("u/1")}\n")
	c = b.invalidate("u/1")
	echo!("C ${Str.inspect(c.get("u/1"))} ${c.marker("u/1")}\n")
	d = c.started("u/1", 20)
	echo!("D ${Str.inspect(d.get("u/1"))}\n")
	e = d.finished("u/1", Ok("ann 2"), 30)
	echo!("E ${Str.inspect(e.get("u/1"))}\n")
	Ok({})
}

struct Toggle_s {
	n : u32,
	on : u32,
}
struct Toggle {
	n : u32,
	on : bool,
}
fn Toggle_load(s : Toggle_s) -> Toggle {
	return Toggle(s.n, s.on != 0u);
}
fn Toggle_store(v : Toggle) -> Toggle_s {
	return Toggle_s(v.n, select(0u, 1u, v.on));
}
fn flip_on(p0 : Toggle, p1 : u32) -> Toggle {
	let n0 = p0;
	let n1 = n0.n;
	let n2 = (n1 + p1);
	let n3 = n0.on;
	let n4 = !(n3);
	let n5 = Toggle(n2, n4);
	let n6 = n5;
	return n6;
}

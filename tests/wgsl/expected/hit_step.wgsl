struct Id {
	index : u32,
}
struct Hit_s {
	at : u32,
	live : u32,
}
struct Hit {
	at : u32,
	live : bool,
}
fn Hit_load(s : Hit_s) -> Hit {
	return Hit(s.at, s.live != 0u);
}
fn Hit_store(v : Hit) -> Hit_s {
	return Hit_s(v.at, select(0u, 1u, v.live));
}
struct Seen_s {
	odd : u32,
}
struct Seen {
	odd : bool,
}
fn Seen_load(s : Seen_s) -> Seen {
	return Seen(s.odd != 0u);
}
fn Seen_store(v : Seen) -> Seen_s {
	return Seen_s(select(0u, 1u, v.odd));
}
struct S_12fa97d7_s {
	hit : Hit_s,
	seen : Seen_s,
}
struct S_12fa97d7 {
	hit : Hit,
	seen : Seen,
}
fn S_12fa97d7_load(s : S_12fa97d7_s) -> S_12fa97d7 {
	return S_12fa97d7(Hit_load(s.hit), Seen_load(s.seen));
}
fn S_12fa97d7_store(v : S_12fa97d7) -> S_12fa97d7_s {
	return S_12fa97d7_s(Hit_store(v.hit), Seen_store(v.seen));
}

@group(0) @binding(0) var<storage, read> in_xs : array<u32>;
@group(0) @binding(1) var<storage, read_write> out_hit : array<Hit_s>;
@group(0) @binding(2) var<storage, read_write> out_seen : array<Seen_s>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&out_hit)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_xs[n2];
	let n4 = 1u;
	let n5 = (n4 < n3);
	let n6 = Hit(n3, n5);
	let n7 = n6;
	let n8 = n7;
	let n9 = 2u;
	let n10 = (n3 % n9);
	let n11 = (n10 == n4);
	let n12 = Seen(n11);
	let n13 = n12;
	let n14 = n13;
	let n15 = S_12fa97d7(n8, n14);
	let o = n15;
	out_hit[item] = Hit_store(o.hit);
	out_seen[item] = Seen_store(o.seen);
	return;
}

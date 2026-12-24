struct Id {
	index : u32,
}
struct S_0ec58878_s {
	t0 : u32,
	t1 : u32,
}
struct S_0ec58878 {
	t0 : u32,
	t1 : bool,
}
fn S_0ec58878_load(s : S_0ec58878_s) -> S_0ec58878 {
	return S_0ec58878(s.t0, s.t1 != 0u);
}
fn S_0ec58878_store(v : S_0ec58878) -> S_0ec58878_s {
	return S_0ec58878_s(v.t0, select(0u, 1u, v.t1));
}
struct Vec2 {
	x : f32,
	y : f32,
}
struct Point_s {
	at : Vec2,
	live : u32,
	w : f32,
}
struct Point {
	at : Vec2,
	live : bool,
	w : f32,
}
fn Point_load(s : Point_s) -> Point {
	return Point(s.at, s.live != 0u, s.w);
}
fn Point_store(v : Point) -> Point_s {
	return Point_s(v.at, select(0u, 1u, v.live), v.w);
}
struct Wrapped_s {
	pair : S_0ec58878_s,
	point : Point_s,
	seen : u32,
}
struct Wrapped {
	pair : S_0ec58878,
	point : Point,
	seen : bool,
}
fn Wrapped_load(s : Wrapped_s) -> Wrapped {
	return Wrapped(S_0ec58878_load(s.pair), Point_load(s.point), s.seen != 0u);
}
fn Wrapped_store(v : Wrapped) -> Wrapped_s {
	return Wrapped_s(S_0ec58878_store(v.pair), Point_store(v.point), select(0u, 1u, v.seen));
}
struct S_773b626f_s {
	t0 : f32,
	t1 : u32,
}
struct S_773b626f {
	t0 : f32,
	t1 : bool,
}
fn S_773b626f_load(s : S_773b626f_s) -> S_773b626f {
	return S_773b626f(s.t0, s.t1 != 0u);
}
fn S_773b626f_store(v : S_773b626f) -> S_773b626f_s {
	return S_773b626f_s(v.t0, select(0u, 1u, v.t1));
}

@group(0) @binding(0) var<storage, read> in_extra : array<S_773b626f_s>;
@group(0) @binding(1) var<storage, read> in_items : array<Wrapped_s>;
@group(0) @binding(2) var<storage, read_write> result : array<Wrapped_s>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = Wrapped_load(in_items[n2]);
	let n4 = n3;
	let n5 = n4.pair;
	let n6 = n5.t0;
	let n7 = 1u;
	let n8 = (n6 + n7);
	let n9 = n5.t1;
	let n10 = !(n9);
	let n11 = S_0ec58878(n8, n10);
	let n12 = n4.point;
	let n13 = n12;
	let n14 = n13.at;
	let n15 = n14;
	let n16 = n15.y;
	let n17 = n15.x;
	let n18 = Vec2(n16, n17);
	let n19 = n18;
	let n20 = n13.live;
	let n21 = !(n20);
	let n23 = S_773b626f_load(in_extra[n2]);
	let n24 = n23.t1;
	let n25 = n13.w;
	var n28_0 : f32;
	if (n24) {
		let n26 = n23.t0;
		let n27 = (n25 + n26);
		let n28_t0 = n27;
		n28_0 = n28_t0;
	} else {
		let n28_t0 = n25;
		n28_0 = n28_t0;
	}
	let n29 = Point(n19, n21, n28_0);
	let n30 = n29;
	let n31 = n4.seen;
	var n32_0 : bool = n31;
	if (!n32_0) {
		let n32_t0 = n24;
		n32_0 = n32_t0;
	}
	let n33 = Wrapped(n11, n30, n32_0);
	let n34 = n33;
	result[item] = Wrapped_store(n34);
	return;
}

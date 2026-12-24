struct S0 {
	index : u32,
}
struct S1 {
	h : u32,
	w : u32,
}
struct S2 {
	x : u32,
	y : u32,
	z : u32,
}

@group(0) @binding(0) var<storage, read> in_params : array<S1>;
@group(0) @binding(1) var<storage, read_write> result : array<S2>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = S0(item);
	let n0 = p0;
	let n1 = n0.index;
	let n3 = 0u;
	let n4 = in_params[n3];
	let n5 = n4.w;
	let n6 = (n1 % n5);
	let n7 = (n1 / n5);
	let n8 = n4.h;
	let n9 = (n7 % n8);
	let n10 = (n5 * n8);
	let n11 = (n1 / n10);
	let n12 = S2(n6, n9, n11);
	result[item] = n12;
	return;
}

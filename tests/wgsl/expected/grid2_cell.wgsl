struct Id {
	index : u32,
}
struct S_3d132d3a {
	h : u32,
	w : u32,
}
struct S_716943cc {
	x : u32,
	y : u32,
}

@group(0) @binding(0) var<storage, read> in_params : array<S_3d132d3a>;
@group(0) @binding(1) var<storage, read_write> result : array<S_716943cc>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n0 = p0;
	let n1 = n0.index;
	let n3 = 0u;
	let n4 = in_params[n3];
	let n5 = n4.w;
	let n6 = (n1 % n5);
	let n7 = (n1 / n5);
	let n8 = S_716943cc(n6, n7);
	result[item] = n8;
	return;
}

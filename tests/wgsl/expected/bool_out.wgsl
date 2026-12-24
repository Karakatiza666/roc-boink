struct Id {
	index : u32,
}
struct S_9658b68e_s {
	hit : u32,
}
struct S_9658b68e {
	hit : bool,
}
fn S_9658b68e_load(s : S_9658b68e_s) -> S_9658b68e {
	return S_9658b68e(s.hit != 0u);
}
fn S_9658b68e_store(v : S_9658b68e) -> S_9658b68e_s {
	return S_9658b68e_s(select(0u, 1u, v.hit));
}

@group(0) @binding(0) var<storage, read> in_xs : array<f32>;
@group(0) @binding(1) var<storage, read_write> result : array<S_9658b68e_s>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n0 = 0f;
	let n2 = p0;
	let n3 = n2.index;
	let n4 = in_xs[n3];
	let n5 = (n0 < n4);
	let n6 = S_9658b68e(n5);
	result[item] = S_9658b68e_store(n6);
	return;
}

struct S0 {
	index : u32,
}

@group(0) @binding(0) var<storage, read> in_xs : array<f32>;
@group(0) @binding(1) var<storage, read_write> result : array<f32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>) {
	if (gid.x >= arrayLength(&result)) {
		return;
	}
	let p0 = S0(gid.x);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_xs[n2];
	let n4 = 2f;
	let n5 = (n3 * n4);
	result[gid.x] = n5;
	return;
}

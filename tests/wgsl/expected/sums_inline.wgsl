struct S0 {
	index : u32,
}

@group(0) @binding(0) var<storage, read> in_xs : array<f32>;
@group(0) @binding(1) var<storage, read_write> result : array<f32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = S0(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_xs[n2];
	let n4 = 1u;
	let n5 = (n2 + n4);
	let n6 = in_xs[n5];
	let n7 = (n3 + n6);
	let n8 = 2u;
	let n9 = (n2 + n8);
	let n10 = in_xs[n9];
	let n11 = 3u;
	let n12 = (n2 + n11);
	let n13 = in_xs[n12];
	let n14 = (n10 + n13);
	let n15 = (n7 + n14);
	result[item] = n15;
	return;
}

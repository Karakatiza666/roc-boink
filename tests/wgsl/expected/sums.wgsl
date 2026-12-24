struct Id {
	index : u32,
}

@group(0) @binding(0) var<storage, read> in_xs : array<f32>;
@group(0) @binding(1) var<storage, read_write> result : array<f32>;

fn r1_in_xs(p1 : u32) -> f32 {
	let n0 = in_xs[p1];
	let n1 = 1u;
	let n2 = (p1 + n1);
	let n3 = in_xs[n2];
	let n4 = (n0 + n3);
	return n4;
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = r1_in_xs(n2);
	let n4 = 2u;
	let n5 = (n2 + n4);
	let n6 = r1_in_xs(n5);
	let n7 = (n3 + n6);
	result[item] = n7;
	return;
}

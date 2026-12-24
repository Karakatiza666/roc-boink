struct Id {
	index : u32,
}
struct Vec2 {
	x : f32,
	y : f32,
}
struct S_82c4f1ad {
	at : Vec2,
	w : f32,
}

@group(0) @binding(0) var<storage, read> in_points : array<S_82c4f1ad>;
@group(0) @binding(1) var<storage, read_write> result : array<f32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_points[n2];
	let n4 = n3.at;
	let n5 = n4;
	let n6 = n5.x;
	let n7 = n3.w;
	let n8 = (n6 * n7);
	result[item] = n8;
	return;
}

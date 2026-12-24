struct Id {
	index : u32,
}
struct S_88e4a1d2 {
	a : f32,
	b : f32,
	c : f32,
}

@group(0) @binding(0) var<storage, read> in_far : array<u32>;
@group(0) @binding(1) var<storage, read> in_masses : array<f32>;
@group(0) @binding(2) var<storage, read> in_near : array<u32>;
@group(0) @binding(3) var<storage, read> in_weights : array<f32>;
@group(0) @binding(4) var<storage, read_write> result : array<S_88e4a1d2>;

fn r1_in_weights_in_near(p0 : u32) -> f32 {
	let n0 = 3u;
	let n1 = (p0 + n0);
	let n2 = 0f;
	let n3 = 8u;
	var a10_0 : u32 = p0;
	var a10_1 : f32 = n2;
	var n10_0 : f32;
	loop {
		if (!(a10_0 < n1)) {
			n10_0 = a10_1;
			break;
		}
		let n4 = (a10_0 % n3);
		let n5 = in_near[n4];
		let n6 = r2_in_weights(n5);
		let n7 = (a10_1 + n6);
		let n8 = r2_in_weights(a10_0);
		let n9 = (n7 + n8);
		let a10_t0 = n9;
		a10_1 = a10_t0;
		a10_0 = a10_0 + 1;
		continue;
	}
	return n10_0;
}

fn r1_in_masses_in_far(p0 : u32) -> f32 {
	let n0 = 3u;
	let n1 = (p0 + n0);
	let n2 = 0f;
	let n3 = 8u;
	var a10_0 : u32 = p0;
	var a10_1 : f32 = n2;
	var n10_0 : f32;
	loop {
		if (!(a10_0 < n1)) {
			n10_0 = a10_1;
			break;
		}
		let n4 = (a10_0 % n3);
		let n5 = in_far[n4];
		let n6 = r2_in_masses(n5);
		let n7 = (a10_1 + n6);
		let n8 = r2_in_masses(a10_0);
		let n9 = (n7 + n8);
		let a10_t0 = n9;
		a10_1 = a10_t0;
		a10_0 = a10_0 + 1;
		continue;
	}
	return n10_0;
}

fn r2_in_masses(p1 : u32) -> f32 {
	let n0 = 4u;
	let n1 = (p1 % n0);
	let n2 = in_masses[n1];
	return n2;
}

fn r2_in_weights(p1 : u32) -> f32 {
	let n0 = 4u;
	let n1 = (p1 % n0);
	let n2 = in_weights[n1];
	return n2;
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n0 = p0;
	let n1 = n0.index;
	let n4 = r1_in_weights_in_near(n1);
	let n7 = r1_in_masses_in_far(n1);
	let n8 = 5u;
	let n9 = (n1 + n8);
	let n10 = r1_in_weights_in_near(n9);
	let n11 = r2_in_masses(n1);
	let n12 = (n10 + n11);
	let n13 = S_88e4a1d2(n4, n7, n12);
	result[item] = n13;
	return;
}

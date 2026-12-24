struct Id {
	index : u32,
}
struct S_84cafc7e {
	n : u32,
	v : f32,
}
struct S_4e914bf8 {
	limit : u32,
}
struct S_4642ed6b {
	i : u32,
	out : f32,
}

@group(0) @binding(0) var<storage, read> in_params : array<S_4e914bf8>;
@group(0) @binding(1) var<storage, read> in_xs : array<S_84cafc7e>;
@group(0) @binding(2) var<storage, read_write> result : array<S_4642ed6b>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_xs[n2];
	let n4 = n3.v;
	let n5 = 0u;
	let n7 = in_params[n5];
	let n8 = n7.limit;
	let n10 = 4f;
	let n12 = 0.25f;
	let n15 = 1u;
	var a19_0 : f32 = n4;
	var a19_1 : u32 = n5;
	var n19_0 : f32;
	var n19_1 : u32;
	loop {
		let n9 = (a19_1 < n8);
		if (n9) {
			let n11 = (a19_0 * a19_0);
			let n13 = (n11 + n12);
			let n14 = (n10 < n13);
			if (n14) {
				let n19_t0 = n13;
				let n19_t1 = a19_1;
				n19_0 = n19_t0;
				n19_1 = n19_t1;
				break;
			} else {
				let n16 = (a19_1 + n15);
				let a19_t0 = n13;
				let a19_t1 = n16;
				a19_0 = a19_t0;
				a19_1 = a19_t1;
				continue;
			}
		} else {
			let n19_t0 = a19_0;
			let n19_t1 = a19_1;
			n19_0 = n19_t0;
			n19_1 = n19_t1;
			break;
		}
	}
	let n20 = S_4642ed6b(n19_1, n19_0);
	result[item] = n20;
	return;
}

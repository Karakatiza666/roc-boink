struct Id {
	index : u32,
}
struct S_e85c6cc2 {
	kind : u32,
	sum : i32,
}

@group(0) @binding(0) var<storage, read> in_xs : array<i32>;
@group(0) @binding(1) var<storage, read_write> result : array<S_e85c6cc2>;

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
	var n8_0 : u32;
	if (n3 == (-1i)) {
		let n4 = 12u;
		let n8_t0 = n4;
		n8_0 = n8_t0;
	} else if (n3 == 0i) {
		let n5 = 10u;
		let n8_t0 = n5;
		n8_0 = n8_t0;
	} else if (n3 == 1i) {
		let n6 = 11u;
		let n8_t0 = n6;
		n8_0 = n8_t0;
	} else {
		let n7 = 13u;
		let n8_t0 = n7;
		n8_0 = n8_t0;
	}
	let n9 = 0i;
	let n10 = 8i;
	var a14_0 : i32 = n9;
	var a14_1 : i32 = n9;
	var n14_0 : i32;
	loop {
		if (!(a14_0 < n10)) {
			n14_0 = a14_1;
			break;
		}
		let n11 = (n3 * a14_0);
		let n12 = (a14_1 + n11);
		let n13 = (n12 ^ a14_0);
		let a14_t0 = n13;
		a14_1 = a14_t0;
		a14_0 = a14_0 + 1;
		continue;
	}
	let n15 = S_e85c6cc2(n8_0, n14_0);
	result[item] = n15;
	return;
}

struct Id {
	index : u32,
}
struct S_1a769bf7 {
	n : u32,
}
struct Write_u32 {
	tag : u32,
	at : u32,
	value : u32,
}
struct S_39667548 {
	key : u32,
	rank : u32,
}

@group(0) @binding(0) var<storage, read> in_params : array<S_1a769bf7>;
@group(0) @binding(1) var<storage, read> in_ranked : array<S_39667548>;
@group(0) @binding(2) var<storage, read_write> result : array<u32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	let p0 = Id(item);
	let n0 = p0;
	let n1 = n0.index;
	let n3 = 0u;
	let n4 = in_params[n3];
	let n5 = n4.n;
	let n6 = (n1 < n5);
	var n13_0 : Write_u32;
	if (n6) {
		let n9 = in_ranked[n1];
		let n10 = n9.rank;
		let n11 = n9.key;
		let n12 = Write_u32(1u, n10, n11);
		let n13_t0 = n12;
		n13_0 = n13_t0;
	} else {
		let n7 = Write_u32(0u, 0u, u32());
		let n13_t0 = n7;
		n13_0 = n13_t0;
	}
	let n14 = n13_0;
	let e = n14;
	if (e.tag == 1u && e.at < arrayLength(&result)) {
		result[e.at] = e.value;
	}
	return;
}

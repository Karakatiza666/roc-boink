struct Id {
	index : u32,
}
struct S_50b72f56 {
	floor : f32,
	n : u32,
}
struct Touch_s {
	body : u32,
	deep : u32,
	depth : f32,
}
struct Touch {
	body : u32,
	deep : bool,
	depth : f32,
}
fn Touch_load(s : Touch_s) -> Touch {
	return Touch(s.body, s.deep != 0u, s.depth);
}
fn Touch_store(v : Touch) -> Touch_s {
	return Touch_s(v.body, select(0u, 1u, v.deep), v.depth);
}
struct Push_Touch {
	tag : u32,
	value : Touch,
}
struct S_c8d5351a {
	r : f32,
	y : f32,
}

@group(0) @binding(0) var<storage, read> in_balls : array<S_c8d5351a>;
@group(0) @binding(1) var<storage, read> in_params : array<S_50b72f56>;
@group(0) @binding(2) var<storage, read_write> count : array<atomic<u32>>;
@group(0) @binding(3) var<storage, read_write> result : array<Touch_s>;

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
	var n24_0 : Push_Touch;
	if (n6) {
		let n8 = 0f;
		let n9 = n4.floor;
		let n11 = in_balls[n1];
		let n12 = n11.y;
		let n13 = n11.r;
		let n14 = (n12 - n13);
		let n15 = (n9 - n14);
		let n16 = (n8 < n15);
		var n23_0 : Push_Touch;
		if (n16) {
			let n18 = 1f;
			let n19 = (n18 < n15);
			let n20 = Touch(n1, n19, n15);
			let n21 = n20;
			let n22 = Push_Touch(1u, n21);
			let n23_t0 = n22;
			n23_0 = n23_t0;
		} else {
			let n17 = Push_Touch(0u, Touch());
			let n23_t0 = n17;
			n23_0 = n23_t0;
		}
		let n24_t0 = n23_0;
		n24_0 = n24_t0;
	} else {
		let n7 = Push_Touch(0u, Touch());
		let n24_t0 = n7;
		n24_0 = n24_t0;
	}
	let n25 = n24_0;
	let e = n25;
	if (e.tag == 1u) {
		let slot = atomicAdd(&count[0], 1u);
		if (slot < arrayLength(&result)) {
			result[slot] = Touch_store(e.value);
		}
	}
	return;
}

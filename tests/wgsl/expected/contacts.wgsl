struct Id {
	index : u32,
}
struct S_50b72f56 {
	floor : f32,
	n : u32,
}
struct Bin_u32 {
	tag : u32,
	at : u32,
	value : u32,
}
struct Push_u32 {
	tag : u32,
	value : u32,
}
struct Write_f32 {
	tag : u32,
	at : u32,
	value : f32,
}
struct S_82bfa8f0 {
	deep : Bin_u32,
	hits : Push_u32,
	marks : Write_f32,
}
struct S_c8d5351a {
	r : f32,
	y : f32,
}

@group(0) @binding(0) var<storage, read> in_balls : array<S_c8d5351a>;
@group(0) @binding(1) var<storage, read> in_params : array<S_50b72f56>;
@group(0) @binding(2) var<storage, read_write> out_deep : array<atomic<u32>>;
@group(0) @binding(3) var<storage, read_write> out_hits_count : array<atomic<u32>>;
@group(0) @binding(4) var<storage, read_write> out_hits : array<u32>;
@group(0) @binding(5) var<storage, read_write> out_marks : array<f32>;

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
	var n39_0 : S_82bfa8f0;
	if (n6) {
		let n14 = 1f;
		let n15 = n4.floor;
		let n17 = in_balls[n1];
		let n18 = n17.y;
		let n19 = n17.r;
		let n20 = (n18 - n19);
		let n21 = (n15 - n20);
		let n22 = (n14 < n21);
		let n24 = 1u;
		var n26_0 : Bin_u32;
		if (n22) {
			let n25 = Bin_u32(1u, n3, n24);
			let n26_t0 = n25;
			n26_0 = n26_t0;
		} else {
			let n23 = Bin_u32(0u, 0u, u32());
			let n26_t0 = n23;
			n26_0 = n26_t0;
		}
		let n27 = n26_0;
		let n28 = 0f;
		let n29 = (n28 < n21);
		var n32_0 : Push_u32;
		if (n29) {
			let n31 = Push_u32(1u, n1);
			let n32_t0 = n31;
			n32_0 = n32_t0;
		} else {
			let n30 = Push_u32(0u, u32());
			let n32_t0 = n30;
			n32_0 = n32_t0;
		}
		let n33 = n32_0;
		let n34 = (n5 - n24);
		let n35 = (n34 - n1);
		let n36 = Write_f32(1u, n35, n21);
		let n37 = n36;
		let n38 = S_82bfa8f0(n27, n33, n37);
		let n39_t0 = n38;
		n39_0 = n39_t0;
	} else {
		let n7 = Bin_u32(0u, 0u, u32());
		let n8 = n7;
		let n9 = Push_u32(0u, u32());
		let n10 = n9;
		let n11 = Write_f32(0u, 0u, f32());
		let n12 = n11;
		let n13 = S_82bfa8f0(n8, n10, n12);
		let n39_t0 = n13;
		n39_0 = n39_t0;
	}
	let o = n39_0;
	if (o.deep.tag == 1u && o.deep.at < arrayLength(&out_deep)) {
		atomicAdd(&out_deep[o.deep.at], o.deep.value);
	}
	if (o.hits.tag == 1u) {
		let slot = atomicAdd(&out_hits_count[0], 1u);
		if (slot < arrayLength(&out_hits)) {
			out_hits[slot] = o.hits.value;
		}
	}
	if (o.marks.tag == 1u && o.marks.at < arrayLength(&out_marks)) {
		out_marks[o.marks.at] = o.marks.value;
	}
	return;
}

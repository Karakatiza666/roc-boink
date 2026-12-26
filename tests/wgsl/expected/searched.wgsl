struct S_2cba6ce5 {
	found : u32,
	turns : u32,
}
struct Id {
	index : u32,
}

@group(0) @binding(0) var<storage, read> in_xs : array<u32>;
@group(0) @binding(1) var<storage, read_write> out_found : array<u32>;
@group(0) @binding(2) var<storage, read_write> out_turns : array<u32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&out_found)) {
		return;
	}
	let p0 = Id(item);
	let n0 = 0u;
	let n1 = n0;
	let n2 = 4u;
	let n3 = n2;
	let n4 = S_2cba6ce5(n1, n3);
	let n6 = p0;
	let n7 = n6.index;
	let n8 = in_xs[n7];
	let n10 = 1u;
	var a15_0 : u32 = n0;
	loop {
		if (!(a15_0 < n2)) {
			break;
		}
		let n9 = (n8 == a15_0);
		if (n9) {
			let n11 = n10;
			let n12 = a15_0;
			let n13 = S_2cba6ce5(n11, n12);
			let o = n13;
			out_found[item] = o.found;
			out_turns[item] = o.turns;
			return;
		} else {
			a15_0 = a15_0 + 1;
			continue;
		}
	}
	let o = n4;
	out_found[item] = o.found;
	out_turns[item] = o.turns;
	return;
}

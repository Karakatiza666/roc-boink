struct Id {
	index : u32,
}
struct Bin_u32 {
	tag : u32,
	at : u32,
	value : u32,
}
struct Bin_i32 {
	tag : u32,
	at : u32,
	value : i32,
}
struct S_12a29e34 {
	count : Bin_u32,
	high : Bin_i32,
	low : Bin_i32,
	mask : Bin_u32,
	seen : u32,
	total : Bin_u32,
}

@group(0) @binding(0) var<storage, read> in_xs : array<i32>;
@group(0) @binding(1) var<storage, read_write> out_count : array<atomic<u32>>;
@group(0) @binding(2) var<storage, read_write> out_high : array<atomic<i32>>;
@group(0) @binding(3) var<storage, read_write> out_low : array<atomic<i32>>;
@group(0) @binding(4) var<storage, read_write> out_mask : array<atomic<u32>>;
@group(0) @binding(5) var<storage, read_write> out_seen : array<u32>;
@group(0) @binding(6) var<storage, read_write> out_total : array<atomic<u32>>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&out_seen)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_xs[n2];
	let n4 = bitcast<u32>(n3);
	let n5 = 3u;
	let n6 = (n4 & n5);
	let n7 = 1u;
	let n8 = Bin_u32(1u, n6, n7);
	let n9 = n8;
	let n10 = Bin_i32(1u, n6, n3);
	let n11 = n10;
	var n13_0 : Bin_i32;
	if (n3 == 0i) {
		let n12 = Bin_i32(0u, 0u, i32());
		let n13_t0 = n12;
		n13_0 = n13_t0;
	} else {
		let n13_t0 = n10;
		n13_0 = n13_t0;
	}
	let n14 = n13_0;
	let n15 = Bin_u32(1u, n6, n4);
	let n16 = n15;
	let n17 = n6;
	let n18 = 0u;
	let n19 = Bin_u32(1u, n18, n4);
	let n20 = n19;
	let n21 = S_12a29e34(n9, n11, n14, n16, n17, n20);
	let o = n21;
	if (o.count.tag == 1u && o.count.at < arrayLength(&out_count)) {
		atomicAdd(&out_count[o.count.at], o.count.value);
	}
	if (o.high.tag == 1u && o.high.at < arrayLength(&out_high)) {
		atomicMax(&out_high[o.high.at], o.high.value);
	}
	if (o.low.tag == 1u && o.low.at < arrayLength(&out_low)) {
		atomicMin(&out_low[o.low.at], o.low.value);
	}
	if (o.mask.tag == 1u && o.mask.at < arrayLength(&out_mask)) {
		atomicOr(&out_mask[o.mask.at], o.mask.value);
	}
	out_seen[item] = o.seen;
	if (o.total.tag == 1u && o.total.at < arrayLength(&out_total)) {
		atomicAdd(&out_total[o.total.at], o.total.value);
	}
	return;
}

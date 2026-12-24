struct Id {
	index : u32,
}
struct S_1a769bf7 {
	n : u32,
}
struct Event {
	impulse : f32,
	other : u32,
}
struct Pose {
	x : f32,
	y : f32,
}
struct S_b9e5ec57 {
	event : Event,
	hits : u32,
	pose : Pose,
}

@group(0) @binding(0) var<storage, read> in_params : array<S_1a769bf7>;
@group(0) @binding(1) var<storage, read> in_poses : array<Pose>;
@group(0) @binding(2) var<storage, read_write> out_event : array<Event>;
@group(0) @binding(3) var<storage, read_write> out_hits : array<u32>;
@group(0) @binding(4) var<storage, read_write> out_pose : array<Pose>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&out_event)) {
		return;
	}
	let p0 = Id(item);
	let n0 = p0;
	let n1 = n0.index;
	let n3 = 0u;
	let n4 = in_params[n3];
	let n5 = n4.n;
	let n6 = (n1 < n5);
	let n7 = 0f;
	let n13 = in_poses[n1];
	var n33_0 : S_b9e5ec57;
	if (n6) {
		let n16 = n13;
		let n17 = n16.y;
		let n18 = 1f;
		let n19 = (n17 - n18);
		let n20 = (n19 < n7);
		var n21_0 : f32;
		if (n20) {
			let n21_t0 = n18;
			n21_0 = n21_t0;
		} else {
			let n21_t0 = n7;
			n21_0 = n21_t0;
		}
		let n22 = Event(n21_0, n1);
		let n23 = n22;
		let n24 = n23;
		var n26_0 : u32;
		if (n20) {
			let n25 = 1u;
			let n26_t0 = n25;
			n26_0 = n26_t0;
		} else {
			let n26_t0 = n3;
			n26_0 = n26_t0;
		}
		let n27 = n26_0;
		let n28 = n16.x;
		let n29 = Pose(n28, n19);
		let n30 = n29;
		let n31 = n30;
		let n32 = S_b9e5ec57(n24, n27, n31);
		let n33_t0 = n32;
		n33_0 = n33_t0;
	} else {
		let n8 = Event(n7, n3);
		let n9 = n8;
		let n10 = n9;
		let n11 = n3;
		let n14 = n13;
		let n15 = S_b9e5ec57(n10, n11, n14);
		let n33_t0 = n15;
		n33_0 = n33_t0;
	}
	let o = n33_0;
	out_event[item] = o.event;
	out_hits[item] = o.hits;
	out_pose[item] = o.pose;
	return;
}

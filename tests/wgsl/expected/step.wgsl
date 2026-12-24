struct Id {
	index : u32,
}
struct S_be27edfc {
	done : u32,
	dze : i32,
	dzi : f32,
	dzr : f32,
	k : u32,
	n : u32,
}
struct S_00ad3e4f {
	chunk : u32,
	limit : u32,
	orbit_len : u32,
}
struct S_f39841c5 {
	ze : i32,
	zi : f32,
	zr : f32,
}
struct S_f31a498c {
	ce : i32,
	ci : f32,
	cr : f32,
}

@group(0) @binding(0) var<storage, read> in_dc : array<S_f31a498c>;
@group(0) @binding(1) var<storage, read> in_orbit : array<S_f39841c5>;
@group(0) @binding(2) var<storage, read> in_params : array<S_00ad3e4f>;
@group(0) @binding(3) var<storage, read> in_pixels : array<S_be27edfc>;
@group(0) @binding(4) var<storage, read_write> result : array<S_be27edfc>;

fn r1(p0 : f32, p1 : i32) -> f32 {
	let n0 = 1u;
	let n1 = (p1 >> u32(n0));
	let n2 = r2(n1);
	let n3 = (p0 * n2);
	let n4 = (p1 - n1);
	let n5 = r2(n4);
	let n6 = (n3 * n5);
	return n6;
}

fn r2(p0 : i32) -> f32 {
	let n0 = (-126i);
	let n1 = max(p0, n0);
	let n2 = 127i;
	let n3 = min(n1, n2);
	let n4 = (n3 + n2);
	let n5 = bitcast<u32>(n4);
	let n6 = 23u;
	let n7 = (n5 << u32(n6));
	let n8 = bitcast<f32>(n7);
	return n8;
}

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	if (item >= arrayLength(&result)) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_pixels[n2];
	let n4 = n3.done;
	var n86_0 : S_be27edfc;
	if (n4 == 1u) {
		let n86_t0 = n3;
		n86_0 = n86_t0;
	} else {
		let n5 = n3.dzr;
		let n6 = n3.dze;
		let n7 = r1(n5, n6);
		let n8 = n3.dzi;
		let n9 = r1(n8, n6);
		let n10 = n3.k;
		let n11 = n3.n;
		let n12 = 0u;
		let n14 = in_params[n12];
		let n15 = n14.chunk;
		let n17 = 4f;
		let n19 = 1u;
		let n21 = n14.orbit_len;
		let n28 = 2f;
		let n44 = in_dc[n2];
		let n45 = n44.cr;
		let n46 = n44.ce;
		let n47 = r1(n45, n46);
		let n60 = n44.ci;
		let n61 = r1(n60, n46);
		let n67 = n14.limit;
		let n75 = 2u;
		var a83_0 : f32 = n7;
		var a83_1 : f32 = n9;
		var a83_2 : u32 = n10;
		var a83_3 : u32 = n11;
		var a83_4 : u32 = n12;
		var n83_0 : f32;
		var n83_1 : f32;
		var n83_2 : u32;
		var n83_3 : u32;
		var n83_4 : u32;
		loop {
			let n16 = (a83_4 < n15);
			if (n16) {
				let n20 = (a83_2 + n19);
				let n22 = (n21 - n19);
				let n23 = min(n20, n22);
				let n24 = in_orbit[n23];
				let n25 = n24.zr;
				let n26 = n24.ze;
				let n27 = r1(n25, n26);
				let n29 = in_orbit[a83_2];
				let n30 = n29.zr;
				let n31 = n29.ze;
				let n32 = r1(n30, n31);
				let n33 = (n32 * a83_0);
				let n34 = n29.zi;
				let n35 = r1(n34, n31);
				let n36 = (n35 * a83_1);
				let n37 = (n33 - n36);
				let n38 = (n28 * n37);
				let n39 = (a83_0 * a83_0);
				let n40 = (a83_1 * a83_1);
				let n41 = (n39 - n40);
				let n42 = (n38 + n41);
				let n48 = (n42 + n47);
				let n49 = (n27 + n48);
				let n50 = (n49 * n49);
				let n51 = n24.zi;
				let n52 = r1(n51, n26);
				let n53 = (n32 * a83_1);
				let n54 = (n35 * a83_0);
				let n55 = (n53 + n54);
				let n56 = (n28 * n55);
				let n57 = (n28 * a83_0);
				let n58 = (n57 * a83_1);
				let n59 = (n56 + n58);
				let n62 = (n59 + n61);
				let n63 = (n52 + n62);
				let n64 = (n63 * n63);
				let n65 = (n50 + n64);
				let n66 = (n17 < n65);
				let n68 = (a83_3 + n19);
				var n70_0 : bool = n66;
				if (!n70_0) {
					let n69 = (n67 <= n68);
					let n70_t0 = n69;
					n70_0 = n70_t0;
				}
				if (n70_0) {
					let n83_t0 = n48;
					let n83_t1 = n62;
					let n83_t2 = n20;
					let n83_t3 = n68;
					let n83_t4 = n19;
					n83_0 = n83_t0;
					n83_1 = n83_t1;
					n83_2 = n83_t2;
					n83_3 = n83_t3;
					n83_4 = n83_t4;
					break;
				} else {
					let n71 = (n48 * n48);
					let n72 = (n62 * n62);
					let n73 = (n71 + n72);
					let n74 = (n65 < n73);
					var n78_0 : bool = n74;
					if (!n78_0) {
						let n76 = (a83_2 + n75);
						let n77 = (n21 <= n76);
						let n78_t0 = n77;
						n78_0 = n78_t0;
					}
					var n79_0 : f32;
					var n79_1 : f32;
					var n79_2 : u32;
					if (n78_0) {
						let n79_t0 = n49;
						let n79_t1 = n63;
						let n79_t2 = n12;
						n79_0 = n79_t0;
						n79_1 = n79_t1;
						n79_2 = n79_t2;
					} else {
						let n79_t0 = n48;
						let n79_t1 = n62;
						let n79_t2 = n20;
						n79_0 = n79_t0;
						n79_1 = n79_t1;
						n79_2 = n79_t2;
					}
					let n80 = (a83_4 + n19);
					let a83_t0 = n79_0;
					let a83_t1 = n79_1;
					let a83_t2 = n79_2;
					let a83_t3 = n68;
					let a83_t4 = n80;
					a83_0 = a83_t0;
					a83_1 = a83_t1;
					a83_2 = a83_t2;
					a83_3 = a83_t3;
					a83_4 = a83_t4;
					continue;
				}
			} else {
				let n83_t0 = a83_0;
				let n83_t1 = a83_1;
				let n83_t2 = a83_2;
				let n83_t3 = a83_3;
				let n83_t4 = n12;
				n83_0 = n83_t0;
				n83_1 = n83_t1;
				n83_2 = n83_t2;
				n83_3 = n83_t3;
				n83_4 = n83_t4;
				break;
			}
		}
		let n84 = 0i;
		let n85 = S_be27edfc(n83_4, n84, n83_1, n83_0, n83_2, n83_3);
		let n86_t0 = n85;
		n86_0 = n86_t0;
	}
	result[item] = n86_0;
	return;
}

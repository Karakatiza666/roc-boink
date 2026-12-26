struct Id {
	index : u32,
}
struct Complex {
	e : i32,
	im : f32,
	re : f32,
}
struct FloatExp {
	e : i32,
	m : f32,
}

@group(0) @binding(0) var<storage, read> in_cs : array<Complex>;
@group(0) @binding(1) var<storage, read> in_zs : array<Complex>;
@group(0) @binding(2) var<storage, read_write> result : array<Complex>;

fn r1(p0 : i32, p1 : f32, p2 : f32) -> Complex {
	let n0 = Complex(p0, p1, p2);
	let n1 = n0;
	let n2 = r2(n1);
	return n2;
}

fn r2(p0 : Complex) -> Complex {
	let n0 = p0;
	let n1 = n0.im;
	let n2 = abs(n1);
	let n3 = n0.re;
	let n4 = abs(n3);
	let n5 = (n2 < n4);
	var n6_0 : f32;
	if (n5) {
		let n6_t0 = n4;
		n6_0 = n6_t0;
	} else {
		let n6_t0 = n2;
		n6_0 = n6_t0;
	}
	let n7 = 0f;
	let n8 = (n6_0 == n7);
	let n10 = 0i;
	var n62_0 : Complex;
	if (n8) {
		let n61 = Complex(n10, n7, n7);
		let n62_t0 = n61;
		n62_0 = n62_t0;
	} else {
		let n9 = n0.e;
		let n11 = FloatExp(n10, n6_0);
		let n12 = n11;
		let n16 = 23u;
		let n18 = 255u;
		let n22 = 24i;
		let n24 = 16777216f;
		let n28 = FloatExp(n10, n7);
		let n29 = n28;
		let n36 = 127i;
		let n38 = 2155872255u;
		let n40 = 1065353216u;
		var a46_0 : FloatExp = n12;
		var n46_0 : FloatExp;
		loop {
			let n13 = a46_0;
			let n14 = n13.m;
			let n15 = bitcast<u32>(n14);
			let n17 = (n15 >> u32(n16));
			let n19 = (n17 & n18);
			if (n19 == 0u) {
				let n20 = (n14 == n7);
				if (n20) {
					let n46_t0 = n29;
					n46_0 = n46_t0;
					break;
				} else {
					let n21 = n13.e;
					let n23 = (n21 - n22);
					let n25 = (n14 * n24);
					let n26 = FloatExp(n23, n25);
					let n27 = n26;
					let a46_t0 = n27;
					a46_0 = a46_t0;
					continue;
				}
			} else if (n19 == 255u) {
				let n31 = FloatExp(n10, n14);
				let n32 = n31;
				let n46_t0 = n32;
				n46_0 = n46_t0;
				break;
			} else {
				let n33 = n13.e;
				let n34 = bitcast<i32>(n19);
				let n35 = (n33 + n34);
				let n37 = (n35 - n36);
				let n39 = (n15 & n38);
				let n41 = (n39 | n40);
				let n42 = bitcast<f32>(n41);
				let n43 = FloatExp(n37, n42);
				let n44 = n43;
				let n46_t0 = n44;
				n46_0 = n46_t0;
				break;
			}
		}
		let n47 = n46_0;
		let n48 = n47.e;
		let n49 = (n9 + n48);
		let n50 = (n10 - n48);
		let n51 = 2i;
		let n52 = (n50 / n51);
		let n53 = r3(n52);
		let n54 = (n1 * n53);
		let n55 = (n50 - n52);
		let n56 = r3(n55);
		let n57 = (n54 * n56);
		let n58 = (n3 * n53);
		let n59 = (n58 * n56);
		let n60 = Complex(n49, n57, n59);
		let n62_t0 = n60;
		n62_0 = n62_t0;
	}
	let n63 = n62_0;
	return n63;
}

fn r3(p0 : i32) -> f32 {
	let n0 = 127i;
	let n1 = (p0 + n0);
	let n2 = bitcast<u32>(n1);
	let n3 = 23u;
	let n4 = (n2 << u32(n3));
	let n5 = bitcast<f32>(n4);
	return n5;
}

fn r4(p0 : Complex) -> bool {
	let n0 = p0;
	let n1 = n0.re;
	let n2 = 0f;
	let n3 = (n1 == n2);
	var n6_0 : bool = n3;
	if (n6_0) {
		let n4 = n0.im;
		let n5 = (n4 == n2);
		let n6_t0 = n5;
		n6_0 = n6_t0;
	}
	return n6_0;
}

fn r5(p0 : Complex, p1 : Complex) -> Complex {
	let n0 = 126i;
	let n1 = p0;
	let n2 = n1.e;
	let n3 = p1;
	let n4 = n3.e;
	let n5 = (n2 - n4);
	let n6 = (n0 < n5);
	var n21_0 : Complex;
	if (n6) {
		let n21_t0 = p0;
		n21_0 = n21_t0;
	} else {
		let n7 = n1.im;
		let n8 = n3.im;
		let n9 = 0i;
		let n10 = (n9 - n5);
		let n11 = r3(n10);
		let n12 = (n8 * n11);
		let n13 = (n7 + n12);
		let n14 = n1.re;
		let n15 = n3.re;
		let n16 = (n15 * n11);
		let n17 = (n14 + n16);
		let n18 = Complex(n2, n13, n17);
		let n19 = n18;
		let n20 = r2(n19);
		let n21_t0 = n20;
		n21_0 = n21_t0;
	}
	return n21_0;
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
	let n3 = in_zs[n2];
	let n4 = n3.e;
	let n5 = n3.im;
	let n6 = n3.re;
	let n7 = r1(n4, n5, n6);
	let n8 = n7;
	let n9 = n8.e;
	let n10 = (n9 + n9);
	let n11 = 2f;
	let n12 = n8.re;
	let n13 = (n11 * n12);
	let n14 = n8.im;
	let n15 = (n13 * n14);
	let n16 = (n12 - n14);
	let n17 = (n12 + n14);
	let n18 = (n16 * n17);
	let n19 = Complex(n10, n15, n18);
	let n20 = n19;
	let n21 = r2(n20);
	let n22 = r4(n21);
	let n24 = in_cs[n2];
	let n25 = n24.e;
	let n26 = n24.im;
	let n27 = n24.re;
	let n28 = r1(n25, n26, n27);
	var n39_0 : Complex;
	if (n22) {
		let n39_t0 = n28;
		n39_0 = n39_t0;
	} else {
		let n29 = r4(n28);
		var n38_0 : Complex;
		if (n29) {
			let n38_t0 = n21;
			n38_0 = n38_t0;
		} else {
			let n30 = n21;
			let n31 = n30.e;
			let n32 = n28;
			let n33 = n32.e;
			let n34 = (n31 < n33);
			var n37_0 : Complex;
			if (n34) {
				let n36 = r5(n28, n21);
				let n37_t0 = n36;
				n37_0 = n37_t0;
			} else {
				let n35 = r5(n21, n28);
				let n37_t0 = n35;
				n37_0 = n37_t0;
			}
			let n38_t0 = n37_0;
			n38_0 = n38_t0;
		}
		let n39_t0 = n38_0;
		n39_0 = n39_t0;
	}
	let n40 = n39_0;
	let n41 = n40.e;
	let n42 = n40.im;
	let n43 = n40.re;
	let n44 = Complex(n41, n42, n43);
	result[item] = n44;
	return;
}

struct Id {
	index : u32,
}
struct S_4e914bf8 {
	limit : u32,
}
struct Rgba {
	a : f32,
	b : f32,
	g : f32,
	r : f32,
}

@group(0) @binding(0) var<storage, read> in_counts : array<u32>;
@group(0) @binding(1) var<storage, read> in_params : array<S_4e914bf8>;
@group(0) @binding(2) var surface : texture_storage_2d<rgba8unorm, write>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {
	let item = gid.x + gid.y * (groups.x * 64u);
	let size = textureDimensions(surface);
	if (item >= size.x * size.y) {
		return;
	}
	let p0 = Id(item);
	let n1 = p0;
	let n2 = n1.index;
	let n3 = in_counts[n2];
	let n5 = 0u;
	let n6 = in_params[n5];
	let n7 = n6.limit;
	let n8 = (n3 < n7);
	let n9 = 1f;
	var n21_0 : Rgba;
	if (n8) {
		let n12 = f32(n3);
		let n13 = f32(n7);
		let n14 = (n12 / n13);
		let n15 = (n9 - n14);
		let n16 = 3.14159f;
		let n17 = (n14 * n16);
		let n18 = sin(n17);
		let n19 = abs(n18);
		let n20 = Rgba(n9, n15, n19, n14);
		let n21_t0 = n20;
		n21_0 = n21_t0;
	} else {
		let n10 = 0f;
		let n11 = Rgba(n9, n10, n10, n10);
		let n21_t0 = n11;
		n21_0 = n21_t0;
	}
	let n22 = n21_0;
	let px = n22;
	textureStore(surface, vec2<u32>(item % size.x, item / size.x), vec4<f32>(px.r, px.g, px.b, px.a));
	return;
}

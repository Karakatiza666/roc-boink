# Kernels for the wgsl package: each is an ordinary Roc function, translated to WGSL at
# build time. The expects compare a direct call with `Interp` on the same description (the
# differential test) and check the refusals. `main!` prints each kernel for
# tests/wgsl/run.sh, which compares it with its golden and validates it with naga.
app [main!] { fe: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst", wgsl: "../../packages/wgsl/main.roc", scan: "skeleton/main.roc" }

import wgsl.Wgsl
import wgsl.Interp
import fe.Complex
import scan.Scan

Value : Interp.Value

## The numbers from 0 to `n - 1`.
ids : U64 -> List(U32)
ids = |n| List.repeat(0, n).map_with_index(|_, i| i.to_u32_wrap())

# ---- double: one buffer in, one out ----

DoubleIn : { xs : Wgsl.Buffer(F32) }

double : Wgsl.Id, DoubleIn -> F32
double = |id, inputs| inputs.xs.at(id.index) * 2

double_xs : List(F32)
double_xs = [0, 1.5, -2.25, 1e-30, 3.4e38]

expect {
	inputs = { xs: Wgsl.Buffer.from_list(double_xs) }
	direct = ids(double_xs.len()).map(|i| Value.F32(double(Wgsl.Id.at(i), inputs)))
	interp = Interp.dispatch(Wgsl.describe(double), [{ name: "xs", items: double_xs.map(|x| Value.F32(x)) }], double_xs.len().to_u32_wrap())
	interp == Ok(direct)
}

# ---- escape: a while loop with break and a wrapping counter ----

EscapeIn : { xs : Wgsl.Buffer({ v : F32, n : U32 }), params : Wgsl.Buffer({ limit : U32 }) }

escape : Wgsl.Id, EscapeIn -> { out : F32, i : U32 }
escape = |id, inputs| {
	x = inputs.xs.at(id.index)
	limit = inputs.params.at(0).limit
	var $z = x.v
	var $i = 0
	while $i < limit {
		$z = $z * $z + 0.25
		if $z > 4.0 {
			break
		}
		$i = $i.plus_wrap(1)
	}
	{ out: $z, i: $i }
}

escape_xs : List({ v : F32, n : U32 })
escape_xs = [{ v: 0, n: 0 }, { v: 0.4, n: 1 }, { v: 0.6, n: 2 }, { v: 1.5, n: 3 }, { v: -2.5, n: 4 }]

expect {
	inputs = { xs: Wgsl.Buffer.from_list(escape_xs), params: Wgsl.Buffer.from_list([{ limit: 50 }]) }
	direct = ids(escape_xs.len()).map(|i| escape_value(escape(Wgsl.Id.at(i), inputs)))
	buffers = [
		{ name: "xs", items: escape_xs.map(|x| Value.Fields([{ name: "n", value: Value.U32(x.n) }, { name: "v", value: Value.F32(x.v) }])) },
		{ name: "params", items: [Value.Fields([{ name: "limit", value: Value.U32(50) }])] },
	]
	Interp.dispatch(Wgsl.describe(escape), buffers, 5) == Ok(direct)
}

escape_value : { out : F32, i : U32 } -> Value
escape_value = |r| Value.Fields([{ name: "i", value: Value.U32(r.i) }, { name: "out", value: Value.F32(r.out) }])

# ---- step: one chunk of perturbation iterations with rebasing (design 8.3) ----

Pixel : { dzr : F32, dzi : F32, dze : I32, n : U32, k : U32, done : U32 }

StepIn : {
	orbit : Wgsl.Buffer({ zr : F32, zi : F32, ze : I32 }),
	pixels : Wgsl.Buffer(Pixel),
	dc : Wgsl.Buffer({ cr : F32, ci : F32, ce : I32 }),
	params : Wgsl.Buffer({ chunk : U32, limit : U32, orbit_len : U32 }),
}

## `x * 2^e`, in two steps of at most 2^126 each, as FloatExp.pow2 does.
scaled : F32, I32 -> F32
scaled = |x, e| {
	half = e.shr_wrap(1)
	x * pow2(half) * pow2(e.minus_wrap(half))
}

## `2^e` for e in [-126, 127], built from its bits; clamped outside.
pow2 : I32 -> F32
pow2 = |e| {
	clamped = e.max(-126).min(127)
	F32.from_bits(clamped.plus_wrap(127).to_u32_wrap().shl_wrap(23))
}

## Run at most `chunk` iterations for one pixel, with rebasing.
step : Wgsl.Id, StepIn -> Pixel
step = |id, inputs| {
	params = inputs.params.at(0)
	start = inputs.pixels.at(id.index)
	c = inputs.dc.at(id.index)
	cr = scaled(c.cr, c.ce)
	ci = scaled(c.ci, c.ce)
	if start.done == 1 {
		return start
	}
	var $dzr = scaled(start.dzr, start.dze)
	var $dzi = scaled(start.dzi, start.dze)
	var $n = start.n
	var $k = start.k
	var $done = 0
	var $turn = 0
	while $turn < params.chunk {
		z = inputs.orbit.at($k)
		zr = scaled(z.zr, z.ze)
		zi = scaled(z.zi, z.ze)
		# dz' = 2 Z dz + dz^2 + dc
		nr = 2 * (zr * $dzr - zi * $dzi) + ($dzr * $dzr - $dzi * $dzi) + cr
		ni = 2 * (zr * $dzi + zi * $dzr) + 2 * $dzr * $dzi + ci
		$dzr = nr
		$dzi = ni
		$k = $k.plus_wrap(1)
		$n = $n.plus_wrap(1)
		next = inputs.orbit.at($k.min(params.orbit_len.minus_wrap(1)))
		fr = scaled(next.zr, next.ze) + $dzr
		fi = scaled(next.zi, next.ze) + $dzi
		full = fr * fr + fi * fi
		if full > 4 or $n >= params.limit {
			$done = 1
			break
		}
		# Zhuoran rebasing: restart at Z_0 when |Z + dz| < |dz| or the orbit ends.
		if full < $dzr * $dzr + $dzi * $dzi or $k.plus_wrap(1) >= params.orbit_len {
			$dzr = fr
			$dzi = fi
			$k = 0
		}
		$turn = $turn.plus_wrap(1)
	}
	{ dzr: $dzr, dzi: $dzi, dze: 0, n: $n, k: $k, done: $done }
}

step_orbit : List({ zr : F32, zi : F32, ze : I32 })
step_orbit = orbit_of(-0.1, 0.1, 64)

## A reference orbit Z_{n+1} = Z_n^2 + c in F32, stored as mantissa and exponent 0.
orbit_of : F32, F32, U64 -> List({ zr : F32, zi : F32, ze : I32 })
orbit_of = |cr, ci, len| {
	var $zr = 0
	var $zi = 0
	var $out = []
	for _ in ids(len) {
		$out = $out.append({ zr: $zr, zi: $zi, ze: 0 })
		r = $zr * $zr - $zi * $zi + cr
		$zi = 2 * $zr * $zi + ci
		$zr = r
	}
	$out
}

step_pixels : List(Pixel)
step_pixels = [
	{ dzr: 0, dzi: 0, dze: 0, n: 0, k: 0, done: 0 },
	{ dzr: 0, dzi: 0, dze: 0, n: 0, k: 0, done: 0 },
	{ dzr: 0, dzi: 0, dze: 0, n: 0, k: 0, done: 0 },
	{ dzr: 0.5, dzi: -0.25, dze: -3, n: 5, k: 5, done: 0 },
	{ dzr: 1, dzi: 1, dze: 0, n: 7, k: 7, done: 1 },
]

step_dc : List({ cr : F32, ci : F32, ce : I32 })
step_dc = [{ cr: 0, ci: 0, ce: 0 }, { cr: 1, ci: 1, ce: -12 }, { cr: 1.5, ci: -1, ce: 1 }, { cr: -1, ci: 0.5, ce: -20 }, { cr: 0, ci: 0, ce: 0 }]

step_params : { chunk : U32, limit : U32, orbit_len : U32 }
step_params = { chunk: 40, limit: 200, orbit_len: 64 }

pixel_value : Pixel -> Value
pixel_value = |p| Value.Fields([
	{ name: "done", value: Value.U32(p.done) },
	{ name: "dze", value: Value.I32(p.dze) },
	{ name: "dzi", value: Value.F32(p.dzi) },
	{ name: "dzr", value: Value.F32(p.dzr) },
	{ name: "k", value: Value.U32(p.k) },
	{ name: "n", value: Value.U32(p.n) },
])

step_buffers : Interp.Buffers
step_buffers = [
	{ name: "dc", items: step_dc.map(|c| Value.Fields([{ name: "ce", value: Value.I32(c.ce) }, { name: "ci", value: Value.F32(c.ci) }, { name: "cr", value: Value.F32(c.cr) }])) },
	{ name: "orbit", items: step_orbit.map(|z| Value.Fields([{ name: "ze", value: Value.I32(z.ze) }, { name: "zi", value: Value.F32(z.zi) }, { name: "zr", value: Value.F32(z.zr) }])) },
	{ name: "params", items: [Value.Fields([{ name: "chunk", value: Value.U32(step_params.chunk) }, { name: "limit", value: Value.U32(step_params.limit) }, { name: "orbit_len", value: Value.U32(step_params.orbit_len) }])] },
	{ name: "pixels", items: step_pixels.map(pixel_value) },
]

expect {
	inputs = {
		orbit: Wgsl.Buffer.from_list(step_orbit),
		pixels: Wgsl.Buffer.from_list(step_pixels),
		dc: Wgsl.Buffer.from_list(step_dc),
		params: Wgsl.Buffer.from_list([step_params]),
	}
	direct = ids(step_pixels.len()).map(|i| pixel_value(step(Wgsl.Id.at(i), inputs)))
	Interp.dispatch(Wgsl.describe(step), step_buffers, 5) == Ok(direct)
}

# The first pixel (dc = 0) follows the reference orbit, which stays bounded for 40 turns.
expect {
	inputs = {
		orbit: Wgsl.Buffer.from_list(step_orbit),
		pixels: Wgsl.Buffer.from_list(step_pixels),
		dc: Wgsl.Buffer.from_list(step_dc),
		params: Wgsl.Buffer.from_list([step_params]),
	}
	p = step(Wgsl.Id.at(0), inputs)
	p.n == 40 and p.done == 0 and p.dzr == 0
}

# A pixel far out escapes at once; a finished pixel is returned as it is.
expect {
	inputs = {
		orbit: Wgsl.Buffer.from_list(step_orbit),
		pixels: Wgsl.Buffer.from_list(step_pixels),
		dc: Wgsl.Buffer.from_list(step_dc),
		params: Wgsl.Buffer.from_list([step_params]),
	}
	far = step(Wgsl.Id.at(2), inputs)
	kept = step(Wgsl.Id.at(4), inputs)
	far.done == 1 and far.n < 5 and kept == { dzr: 1, dzi: 1, dze: 0, n: 7, k: 7, done: 1 }
}

# ---- colour: a surface kernel ----

ColourIn : { counts : Wgsl.Buffer(U32), params : Wgsl.Buffer({ limit : U32 }) }

colour : Wgsl.Id, ColourIn -> Wgsl.Rgba
colour = |id, inputs| {
	n = inputs.counts.at(id.index)
	limit = inputs.params.at(0).limit
	if n >= limit {
		Wgsl.Rgba.({ r: 0, g: 0, b: 0, a: 1 })
	} else {
		t = n.to_f32() / limit.to_f32()
		Wgsl.Rgba.({ r: t, g: (t * 3.14159).sin().abs(), b: 1 - t, a: 1 })
	}
}

expect {
	counts = [0, 5, 10, 99, 100]
	inputs = { counts: Wgsl.Buffer.from_list(counts), params: Wgsl.Buffer.from_list([{ limit: 100 }]) }
	direct = ids(counts.len()).map(|i| rgba_value(colour(Wgsl.Id.at(i), inputs)))
	buffers = [{ name: "counts", items: counts.map(|n| Value.U32(n)) }, { name: "params", items: [Value.Fields([{ name: "limit", value: Value.U32(100) }])] }]
	Interp.dispatch(Wgsl.describe(colour), buffers, 5) == Ok(direct)
}

rgba_value : Wgsl.Rgba -> Value
rgba_value = |Wgsl.Rgba.(c)| Value.Fields([{ name: "a", value: Value.F32(c.a) }, { name: "b", value: Value.F32(c.b) }, { name: "g", value: Value.F32(c.g) }, { name: "r", value: Value.F32(c.r) }])

# ---- counted: a for loop over a range, an I32 match, records out ----

CountedIn : { xs : Wgsl.Buffer(I32) }

counted : Wgsl.Id, CountedIn -> { sum : I32, kind : U32 }
counted = |id, inputs| {
	x = inputs.xs.at(id.index)
	var $sum = 0
	for j in 0.I32..<8 {
		$sum = $sum.plus_wrap(x.times_wrap(j)).bitwise_xor(j)
	}
	kind = match x {
		0 => 10
		1 => 11
		-1 => 12
		_ => 13
	}
	{ sum: $sum, kind }
}

expect {
	xs = [0, 1, -1, 7, -2147483648]
	direct = ids(xs.len()).map(
		|i| {
			r = counted(Wgsl.Id.at(i), { xs: Wgsl.Buffer.from_list(xs) })
			Value.Fields([{ name: "kind", value: Value.U32(r.kind) }, { name: "sum", value: Value.I32(r.sum) }])
		},
	)
	Interp.dispatch(Wgsl.describe(counted), [{ name: "xs", items: xs.map(|x| Value.I32(x)) }], 5) == Ok(direct)
}

# ---- a helper that takes a buffer: one WGSL function for each binding ----

SumIn : { xs : Wgsl.Buffer(F32) }

pair_sum : Wgsl.Buffer(F32), U32 -> F32
pair_sum = |xs, i| xs.at(i) + xs.at(i.plus_wrap(1))

sums : Wgsl.Id, SumIn -> F32
sums = |id, inputs| pair_sum(inputs.xs, id.index) + pair_sum(inputs.xs, id.index.plus_wrap(2))

sums_xs : List(F32)
sums_xs = [1, 2, 4, 8, 16, 32, 64, 128]

expect {
	inputs = { xs: Wgsl.Buffer.from_list(sums_xs) }
	direct = ids(5).map(|i| Value.F32(sums(Wgsl.Id.at(i), inputs)))
	Interp.dispatch(Wgsl.describe(sums), [{ name: "xs", items: sums_xs.map(|x| Value.F32(x)) }], 5) == Ok(direct)
}

# ---- gather: two buffers per helper, a buffer handed on in a loop, two sets of bindings ----

GatherIn : { near : Wgsl.Buffer(U32), far : Wgsl.Buffer(U32), weights : Wgsl.Buffer(F32), masses : Wgsl.Buffer(F32) }

weight_of : Wgsl.Buffer(F32), U32 -> F32
weight_of = |weights, k| weights.at(k.rem_by(4))

gather : U32, Wgsl.Buffer(U32), Wgsl.Buffer(F32) -> F32
gather = |start, links, weights| {
	var $sum = 0.F32
	for k in start..<start.plus_wrap(3) {
		other = links.at(k.rem_by(8))
		$sum = $sum + weight_of(weights, other) + weight_of(weights, k)
	}
	$sum
}

gathered : Wgsl.Id, GatherIn -> { a : F32, b : F32, c : F32 }
gathered = |id, inputs| {
	a = gather(id.index, inputs.near, inputs.weights)
	b = gather(id.index, inputs.far, inputs.masses)
	c = gather(id.index.plus_wrap(5), inputs.near, inputs.weights) + weight_of(inputs.masses, id.index)
	{ a, b, c }
}

gather_near : List(U32)
gather_near = [1, 3, 0, 2, 5, 7, 4, 6]

gather_far : List(U32)
gather_far = [7, 6, 5, 4, 3, 2, 1, 0]

gather_weights : List(F32)
gather_weights = [1, 10, 100, 1000]

gather_masses : List(F32)
gather_masses = [0.5, 0.25, 2, 4]

expect {
	inputs = {
		near: Wgsl.Buffer.from_list(gather_near),
		far: Wgsl.Buffer.from_list(gather_far),
		weights: Wgsl.Buffer.from_list(gather_weights),
		masses: Wgsl.Buffer.from_list(gather_masses),
	}
	direct = ids(8).map(
		|i| {
			r = gathered(Wgsl.Id.at(i), inputs)
			Value.Fields([{ name: "a", value: Value.F32(r.a) }, { name: "b", value: Value.F32(r.b) }, { name: "c", value: Value.F32(r.c) }])
		},
	)
	buffers = [
		{ name: "far", items: gather_far.map(|x| Value.U32(x)) },
		{ name: "masses", items: gather_masses.map(|x| Value.F32(x)) },
		{ name: "near", items: gather_near.map(|x| Value.U32(x)) },
		{ name: "weights", items: gather_weights.map(|x| Value.F32(x)) },
	]
	Interp.dispatch(Wgsl.describe(gathered), buffers, 8) == Ok(direct)
}

# One function for each set of bindings: `gather` twice, `weight_of` for two buffers.
expect
	match Wgsl.compile(gathered) {
		Ok(compiled) => {
			source = compiled.kernel.source
			defines = |name| source.contains("fn ${name}(")
			# The parameters of a row are in the order the compiler gives them: weights first.
			defines("r1_in_weights_in_near") and defines("r1_in_masses_in_far") and defines("r2_in_weights") and defines("r2_in_masses") and !source.contains("_in_weights_in_far")
		}
		Err(_) => Bool.False
	}

# ---- buffers a helper cannot take ----

PickIn : { a : Wgsl.Buffer(F32), b : Wgsl.Buffer(F32) }

picked : Wgsl.Id, PickIn -> F32
picked = |id, inputs| {
	chosen = if (id.index == 0) inputs.a else inputs.b
	pair_sum(chosen, id.index) + pair_sum(inputs.a, 0)
}

ClashIn : { a : Wgsl.Buffer(F32), a_in_b : Wgsl.Buffer(F32), b_in_c : Wgsl.Buffer(F32), c : Wgsl.Buffer(F32) }

both : Wgsl.Buffer(F32), Wgsl.Buffer(F32) -> F32
both = |x, y| x.at(0) + y.at(0)

clash : Wgsl.Id, ClashIn -> F32
clash = |_id, inputs| both(inputs.a, inputs.b_in_c) + both(inputs.a_in_b, inputs.c)

# ---- floatexp's Complex in a kernel ----

Parts : { re : F32, im : F32, e : I32 }

FeIn : { zs : Wgsl.Buffer(Parts), cs : Wgsl.Buffer(Parts) }

## One step `z^2 + c` in floatexp, with its checked I32 exponent math as it is.
fe_step : Wgsl.Id, FeIn -> Parts
fe_step = |id, inputs| {
	z = Complex.from_parts(inputs.zs.at(id.index))
	c = Complex.from_parts(inputs.cs.at(id.index))
	w = z.square().plus(c)
	{ re: w.re, im: w.im, e: w.e }
}

fe_zs : List(Parts)
fe_zs = [{ re: 1.5, im: 0.25, e: 3 }, { re: 0, im: 0, e: 0 }, { re: 1, im: -1, e: -40 }, { re: 1.25, im: 1.75, e: 100 }, { re: -1.5, im: 0.5, e: -3 }, { re: 3, im: 0, e: -70 }]

fe_cs : List(Parts)
fe_cs = [{ re: 1, im: 1, e: 0 }, { re: 1.5, im: 0, e: 2 }, { re: 1, im: 1, e: -1 }, { re: 1, im: 0, e: -10 }, { re: 0, im: 0, e: 0 }, { re: -1, im: 0.5, e: -139 }]

parts_value : Parts -> Value
parts_value = |p| Value.Fields([{ name: "e", value: Value.I32(p.e) }, { name: "im", value: Value.F32(p.im) }, { name: "re", value: Value.F32(p.re) }])

expect {
	inputs = { zs: Wgsl.Buffer.from_list(fe_zs), cs: Wgsl.Buffer.from_list(fe_cs) }
	direct = ids(fe_zs.len()).map(|i| parts_value(fe_step(Wgsl.Id.at(i), inputs)))
	buffers = [{ name: "cs", items: fe_cs.map(parts_value) }, { name: "zs", items: fe_zs.map(parts_value) }]
	Interp.dispatch(Wgsl.describe(fe_step), buffers, 6) == Ok(direct)
}

# The CPU result itself: (1.5 + 0.25i)^2 * 2^6 + (1 + i) = 141 + 49i.
expect {
	inputs = { zs: Wgsl.Buffer.from_list(fe_zs), cs: Wgsl.Buffer.from_list(fe_cs) }
	w = fe_step(Wgsl.Id.at(0), inputs)
	w.re * 128 == 141 and w.im * 128 == 49 and w.e == 7
}

# ---- refusals ----

fact : U32 -> U32
fact = |n| if (n == 0) 1 else n.times_wrap(fact(n.minus_wrap(1)))

RecIn : { xs : Wgsl.Buffer(U32) }

recursive : Wgsl.Id, RecIn -> U32
recursive = |id, inputs| fact(inputs.xs.at(id.index))

wide : Wgsl.Id, RecIn -> U32
wide = |id, inputs| inputs.xs.at(id.index).to_f64().to_u32_wrap()

checked : Wgsl.Id, RecIn -> U32
checked = |id, inputs| inputs.xs.at(id.index) + 1

tagged : Wgsl.Id, RecIn -> U32
tagged = |id, inputs| match inputs.xs.at(id.index).to_i32_try() {
	Ok(n) => n.to_u32_wrap()
	Err(_) => 0
}

NotBuffers : { xs : List(U32) }

listed : Wgsl.Id, NotBuffers -> U32
listed = |_id, inputs| inputs.xs.len().to_u32_wrap()

no_id : U32, RecIn -> U32
no_id = |i, inputs| inputs.xs.at(i)

# A Bool is a field of an item, not an item; a list is not a field.
BoolItems : { xs : Wgsl.Buffer(Bool) }

bool_item : Wgsl.Id, BoolItems -> U32
bool_item = |id, inputs| if (inputs.xs.at(id.index)) 1 else 0

ListItems : { xs : Wgsl.Buffer({ at : { x : F32, ys : List(F32) } }) }

list_item : Wgsl.Id, ListItems -> F32
list_item = |id, inputs| inputs.xs.at(id.index).at.x

refusal : Try(Wgsl.Compiled, Wgsl.Error) -> Str
refusal = |result| match result {
	Ok(_) => "translated"
	Err(error) => error.to_str()
}

expect refusal(Wgsl.compile(recursive)).contains("WGSL has no recursion")
expect refusal(Wgsl.compile(wide)).contains("F64")
# Checked integer math translates to WGSL's wrapping operators.
expect
	match Wgsl.compile(checked) {
		Ok(compiled) => compiled.kernel.source.contains(" + ")
		Err(_) => Bool.False
	}
expect refusal(Wgsl.compile(tagged)).contains("tag union")
expect refusal(Wgsl.compile(listed)).contains("Wgsl.Buffer")
expect refusal(Wgsl.compile(no_id)).contains("Wgsl.Id")
expect refusal(Wgsl.compile(bool_item)).contains("record or tuple of them and of Bools; this one is `Bool`")
expect refusal(Wgsl.compile(list_item)).contains("the field `at.ys` of an item of `xs` is `List(F32)`")
expect refusal(Wgsl.compile(sums)) == "translated"
expect refusal(Wgsl.compile(picked)).contains("chosen at run time")
expect refusal(Wgsl.compile(clash)).contains("rename an input")

# The length of a buffer, in the kernel and in a helper.
sized : Wgsl.Id, RecIn -> U32
sized = |id, inputs| id.index.plus_wrap(inputs.xs.len())

past_end : Wgsl.Buffer(U32), U32 -> U32
past_end = |xs, i| xs.len().plus_wrap(i)

sized_twice : Wgsl.Id, RecIn -> U32
sized_twice = |id, inputs| past_end(inputs.xs, id.index).plus_wrap(past_end(inputs.xs, 1))

no_len : Str
no_len = "unsupported: `Wgsl.Buffer.len` has no WGSL form; pass the count in a params buffer, and read it with `at`"

expect refusal(Wgsl.compile(sized)) == no_len
expect refusal(Wgsl.compile(sized_twice)) == no_len

# ---- grid: the 2D and 3D position of an id, the width and height in a buffer ----

GridIn : { params : Wgsl.Buffer({ w : U32, h : U32 }) }

grid2_cell : Wgsl.Id, GridIn -> { x : U32, y : U32 }
grid2_cell = |id, inputs| id.grid2(inputs.params.at(0).w)

grid3_cell : Wgsl.Id, GridIn -> { x : U32, y : U32, z : U32 }
grid3_cell = |id, inputs| {
	p = inputs.params.at(0)
	id.grid3(p.w, p.h)
}

grid_params : List({ w : U32, h : U32 })
grid_params = [{ w: 3, h: 2 }]

grid_value : { x : U32, y : U32, z : U32 } -> Value
grid_value = |c| Value.Fields([{ name: "x", value: Value.U32(c.x) }, { name: "y", value: Value.U32(c.y) }, { name: "z", value: Value.U32(c.z) }])

expect {
	inputs = { params: Wgsl.Buffer.from_list(grid_params) }
	direct = ids(14).map(
		|i| {
			c = grid2_cell(Wgsl.Id.at(i), inputs)
			Value.Fields([{ name: "x", value: Value.U32(c.x) }, { name: "y", value: Value.U32(c.y) }])
		},
	)
	buffers = [{ name: "params", items: grid_params.map(|p| Value.Fields([{ name: "h", value: Value.U32(p.h) }, { name: "w", value: Value.U32(p.w) }])) }]
	Interp.dispatch(Wgsl.describe(grid2_cell), buffers, 14) == Ok(direct)
}

expect {
	inputs = { params: Wgsl.Buffer.from_list(grid_params) }
	direct = ids(14).map(|i| grid_value(grid3_cell(Wgsl.Id.at(i), inputs)))
	buffers = [{ name: "params", items: grid_params.map(|p| Value.Fields([{ name: "h", value: Value.U32(p.h) }, { name: "w", value: Value.U32(p.w) }])) }]
	Interp.dispatch(Wgsl.describe(grid3_cell), buffers, 14) == Ok(direct)
}

expect {
	c = grid3_cell(Wgsl.Id.at(13), { params: Wgsl.Buffer.from_list(grid_params) })
	c == { x: 1, y: 0, z: 2 }
}

expect {
	c = grid2_cell(Wgsl.Id.at(13), { params: Wgsl.Buffer.from_list(grid_params) })
	c == { x: 1, y: 4 }
}

expect refusal(Wgsl.compile_with(double, { ..Wgsl.default_options, workgroup: 48 })).contains("multiple of 32")
expect refusal(Wgsl.compile_with(double, { ..Wgsl.default_options, workgroup: 512 })).contains("32 to 256")

expect {
	match Wgsl.compile_with(double, { ..Wgsl.default_options, workgroup: 128 }) {
		Ok(compiled) => compiled.kernel.workgroup == 128 and compiled.kernel.source.contains("@compute @workgroup_size(128)") and compiled.kernel.source.contains("gid.y * (groups.x * 128u)")
		Err(_) => Bool.False
	}
}

expect {
	match Wgsl.compile_with(double, { ..Wgsl.default_options, workgroup: 64 }) {
		Ok(compiled) => match Wgsl.compile(double) {
			Ok(default) => compiled.kernel.source == default.kernel.source
			Err(_) => Bool.False
		}
		Err(_) => Bool.False
	}
}

# ---- layout and bytes ----

expect {
	layout = match Wgsl.compile(step) {
		Ok(compiled) => compiled.layout
		Err(_) => []
	}
	strides = layout.map(|slot| (slot.name, slot.slot, slot.stride))
	strides == [("in_dc", 0, 12), ("in_orbit", 1, 12), ("in_params", 2, 12), ("in_pixels", 3, 24), ("result", 4, 24)]
}

expect {
	layout = match Wgsl.compile(step) {
		Ok(compiled) => compiled.layout
		Err(_) => []
	}
	match List.get(layout, 3) {
		Ok(slot) => {
			items = step_pixels.map(pixel_value)
			bytes = Interp.pack(slot, items) ?? []
			bytes.len() == 120 and Interp.unpack(slot, bytes) == Ok(items)
		}
		Err(_) => Bool.False
	}
}

expect {
	match Wgsl.map(double) {
		Ok(kernel) => kernel.contract == 1 and kernel.entry == "main" and kernel.workgroup == 64 and kernel.bindings == [{ slot: 0, access: Read, stride: 4 }, { slot: 1, access: ReadWrite, stride: 4 }]
		Err(_) => Bool.False
	}
}

# ---- layout: name order, struct names, struct text ----

## Declared z, a, m: the layout is by name.
Zam := { z : F32, a : F32, m : U32 }

zam_proxy : Code.Proxy(Zam)
zam_proxy = Code.proxy()

zam_layout : Try(Wgsl.Slot, Wgsl.Error)
zam_layout = Wgsl.layout_of(Code.ty_of(zam_proxy))

expect
	match zam_layout {
		Ok(slot) =>
			slot.slot == 0 and slot.name == "" and slot.stride == 12 and slot.type_name == "Zam" and slot.role == Input and !slot.scalar
				and slot.fields == [{ path: "a", kind: F32, offset: 0 }, { path: "m", kind: U32, offset: 4 }, { path: "z", kind: F32, offset: 8 }]
		Err(_) => Bool.False
	}

# `pack` and `unpack` follow the offsets of the layout.
expect
	match zam_layout {
		Ok(slot) => {
			item = Value.Fields([{ name: "a", value: Value.U32(1) }, { name: "b", value: Value.U32(2) }])
			swapped = { ..slot, stride: 8, fields: [{ path: "a", kind: U32, offset: 4 }, { path: "b", kind: U32, offset: 0 }] }
			Interp.pack(swapped, [item]) == Ok([2, 0, 0, 0, 1, 0, 0, 0]) and Interp.unpack(swapped, [2, 0, 0, 0, 1, 0, 0, 0]) == Ok([item])
		}
		Err(_) => Bool.False
	}

float_proxy : Code.Proxy(F32)
float_proxy = Code.proxy()

expect
	match Wgsl.layout_of(Code.ty_of(float_proxy)) {
		Ok(slot) => slot.type_name == "f32" and slot.stride == 4 and slot.fields == [{ path: "value", kind: F32, offset: 0 }]
		Err(_) => Bool.False
	}

## A record with no nominal: its struct is named by the hash of `{a:u32,b:f32}`.
Pair : { b : F32, a : U32 }

pair_proxy : Code.Proxy(Pair)
pair_proxy = Code.proxy()

Left :: {}.{
	Body := { x : F32 }
}

Right :: {}.{
	Body := { y : U32 }
}

left_proxy : Code.Proxy(Left.Body)
left_proxy = Code.proxy()

right_proxy : Code.Proxy(Right.Body)
right_proxy = Code.proxy()

text_of : List(Code.Ty) -> Str
text_of = |tys| Wgsl.struct_text(tys) ?? "refused"

expect text_of([Code.ty_of(zam_proxy), Code.ty_of(pair_proxy), Code.ty_of(float_proxy)]) == "struct Zam {\n\ta : f32,\n\tm : u32,\n\tz : f32,\n}\nstruct S_fa18e445 {\n\ta : u32,\n\tb : f32,\n}\n"

# Only buffer items have a struct text.
bool_proxy : Code.Proxy(Bool)
bool_proxy = Code.proxy()

expect text_of([Code.ty_of(bool_proxy)]) == "refused"

# A struct with a Bool: the buffer form, the value form and the two functions.
Flag := { on : Bool }

flag_proxy : Code.Proxy(Flag)
flag_proxy = Code.proxy()

expect text_of([Code.ty_of(flag_proxy)]) == "struct Flag_s {\n\ton : u32,\n}\nstruct Flag {\n\ton : bool,\n}\nfn Flag_load(s : Flag_s) -> Flag {\n\treturn Flag(s.on != 0u);\n}\nfn Flag_store(v : Flag) -> Flag_s {\n\treturn Flag_s(select(0u, 1u, v.on));\n}\n"

expect
	match Wgsl.layout_of(Code.ty_of(flag_proxy)) {
		Ok(slot) => slot.type_name == "Flag_s" and slot.stride == 4 and slot.fields == [{ path: "on", kind: Bool, offset: 0 }]
		Err(_) => Bool.False
	}

# The names that a Bool struct adds are not free for another type.
Flag_s := { n : U32 }

flag_s_proxy : Code.Proxy(Flag_s)
flag_s_proxy = Code.proxy()

expect
	match Wgsl.struct_text([Code.ty_of(flag_proxy), Code.ty_of(flag_s_proxy)]) {
		Err(error) => error.to_str().contains("`Flag_s`")
		Ok(_) => Bool.False
	}

# ---- nested records, tuples and Bool in items ----

Vec2 := { x : F32, y : F32 }

Point := { at : Vec2, w : F32, live : Bool }

nested_item : Wgsl.Id, { points : Wgsl.Buffer({ at : Vec2, w : F32 }) } -> F32
nested_item = |id, inputs| {
	q = inputs.points.at(id.index)
	q.at.x * q.w
}

bool_out : Wgsl.Id, { xs : Wgsl.Buffer(F32) } -> { hit : Bool }
bool_out = |id, inputs| { hit: inputs.xs.at(id.index) > 0 }

## A record around a struct with a Bool: the outer struct has two forms too.
Wrapped := { point : Point, pair : (U32, Bool), seen : Bool }

flip : Point -> Point
flip = |p| { at: { x: p.at.y, y: p.at.x }, w: p.w, live: !p.live }

flags : Wgsl.Id, { items : Wgsl.Buffer(Wrapped), extra : Wgsl.Buffer((F32, Bool)) } -> Wrapped
flags = |id, inputs| {
	item = inputs.items.at(id.index)
	(add, take) = inputs.extra.at(id.index)
	(count, odd) = item.pair
	moved = flip(item.point)
	w = if (take) moved.w + add else moved.w
	point = { at: moved.at, w, live: moved.live }
	{ point, pair: (count.plus_wrap(1), !odd), seen: item.seen or take }
}

vec2 : F32, F32 -> Vec2
vec2 = |x, y| { x, y }

vec2_value : Vec2 -> Value
vec2_value = |v| Value.Fields([{ name: "x", value: Value.F32(v.x) }, { name: "y", value: Value.F32(v.y) }])

point_value : Point -> Value
point_value = |p| Value.Fields([{ name: "at", value: vec2_value(p.at) }, { name: "live", value: Value.Boolean(p.live) }, { name: "w", value: Value.F32(p.w) }])

pair_value : (U32, Bool) -> Value
pair_value = |(n, flag)| Value.Tuple([Value.U32(n), Value.Boolean(flag)])

wrapped_value : Wrapped -> Value
wrapped_value = |r| Value.Fields([{ name: "pair", value: pair_value(r.pair) }, { name: "point", value: point_value(r.point) }, { name: "seen", value: Value.Boolean(r.seen) }])

extra_value : (F32, Bool) -> Value
extra_value = |(x, flag)| Value.Tuple([Value.F32(x), Value.Boolean(flag)])

flag_items : List(Wrapped)
flag_items = [
	{ point: { at: vec2(1, 2), w: 3, live: Bool.True }, pair: (4, Bool.False), seen: Bool.False },
	{ point: { at: vec2(-1, 0.5), w: 0, live: Bool.False }, pair: (0, Bool.True), seen: Bool.True },
	{ point: { at: vec2(8, -8), w: 2, live: Bool.True }, pair: (7, Bool.True), seen: Bool.False },
]

flag_extra : List((F32, Bool))
flag_extra = [(10, Bool.True), (20, Bool.False), (30, Bool.False)]

expect {
	inputs = { items: Wgsl.Buffer.from_list(flag_items), extra: Wgsl.Buffer.from_list(flag_extra) }
	direct = ids(3).map(|i| wrapped_value(flags(Wgsl.Id.at(i), inputs)))
	buffers = [{ name: "extra", items: flag_extra.map(extra_value) }, { name: "items", items: flag_items.map(wrapped_value) }]
	Interp.dispatch(Wgsl.describe(flags), buffers, 3) == Ok(direct)
}

expect {
	points = [{ at: vec2(1.5, 0), w: 2 }, { at: vec2(-3, 1), w: 0.5 }]
	direct = ids(2).map(|i| Value.F32(nested_item(Wgsl.Id.at(i), { points: Wgsl.Buffer.from_list(points) })))
	items = points.map(|p| Value.Fields([{ name: "at", value: vec2_value(p.at) }, { name: "w", value: Value.F32(p.w) }]))
	Interp.dispatch(Wgsl.describe(nested_item), [{ name: "points", items }], 2) == Ok(direct)
}

expect {
	xs = [1, -1, 0]
	Interp.dispatch(Wgsl.describe(bool_out), [{ name: "xs", items: xs.map(|x| Value.F32(x)) }], 3) == Ok([Value.Boolean(Bool.True), Value.Boolean(Bool.False), Value.Boolean(Bool.False)].map(|hit| Value.Fields([{ name: "hit", value: hit }])))
}

flags_layout : List(Wgsl.Slot)
flags_layout = match Wgsl.compile(flags) {
	Ok(compiled) => compiled.layout
	Err(_) => []
}

# Leaves depth first in name order, a tuple by index; the type of a binding is the buffer form.
expect
	flags_layout.map(|slot| (slot.name, slot.stride, slot.type_name)) == [("in_extra", 8, "S_773b626f_s"), ("in_items", 28, "Wrapped_s"), ("result", 28, "Wrapped_s")]
		and (List.get(flags_layout, 1).map_ok(|slot| slot.fields) ?? []) == [
			{ path: "pair.0", kind: U32, offset: 0 },
			{ path: "pair.1", kind: Bool, offset: 4 },
			{ path: "point.at.x", kind: F32, offset: 8 },
			{ path: "point.at.y", kind: F32, offset: 12 },
			{ path: "point.live", kind: Bool, offset: 16 },
			{ path: "point.w", kind: F32, offset: 20 },
			{ path: "seen", kind: Bool, offset: 24 },
		]

# The kernel reads through the load, writes through the store, and a struct in a struct
# takes its own two forms.
expect
	match Wgsl.compile(flags) {
		Ok(compiled) => [
			"struct Wrapped_s {\n\tpair : S_0ec58878_s,\n\tpoint : Point_s,\n\tseen : u32,\n}",
			"return Wrapped(S_0ec58878_load(s.pair), Point_load(s.point), s.seen != 0u);",
			"return Wrapped_s(S_0ec58878_store(v.pair), Point_store(v.point), select(0u, 1u, v.seen));",
			"= Wrapped_load(in_items[n2]);",
			"result[item] = Wrapped_store(n34);",
		].all(|text| compiled.kernel.source.contains(text))
		Err(_) => Bool.False
	}

# `pack` writes a Bool as 1 or 0 and `unpack` reads any other word as True.
expect
	match List.get(flags_layout, 1) {
		Ok(slot) => {
			items = flag_items.map(wrapped_value)
			bytes = Interp.pack(slot, items) ?? []
			seven = List.set(bytes, 4, 7) ?? []
			bytes.len() == 84 and bytes.sublist({ start: 16, len: 4 }) == [1, 0, 0, 0] and Interp.unpack(slot, bytes) == Ok(items)
				and Interp.unpack(slot, seven) == Ok(List.set(items, 0, wrapped_value({ point: { at: vec2(1, 2), w: 3, live: Bool.True }, pair: (4, Bool.True), seen: Bool.False })) ?? [])
		}
		Err(_) => Bool.False
	}

# Two nominals with one short name get their module; alone, the short name.
expect text_of([Code.ty_of(left_proxy), Code.ty_of(right_proxy)]) == "struct Left_Body {\n\tx : f32,\n}\nstruct Right_Body {\n\ty : u32,\n}\n"
expect text_of([Code.ty_of(right_proxy)]) == "struct Body {\n\ty : u32,\n}\n"

# One struct for two types with the same fields: the nominal names it, in either order.
Same := { b : F32, a : U32 }

same_proxy : Code.Proxy(Same)
same_proxy = Code.proxy()

expect {
	wanted = "struct Same {\n\ta : u32,\n\tb : f32,\n}\n"
	text_of([Code.ty_of(pair_proxy), Code.ty_of(same_proxy)]) == wanted and text_of([Code.ty_of(same_proxy), Code.ty_of(pair_proxy)]) == wanted
}

# Two kernels that meet their types in different orders give them the same names.
ZamIn : { zams : Wgsl.Buffer(Zam), pairs : Wgsl.Buffer(Pair) }

first_names : Wgsl.Id, ZamIn -> Pair
first_names = |id, inputs| {
	zam = inputs.zams.at(id.index)
	{ a: zam.m, b: zam.a }
}

second_names : Wgsl.Id, { pairs : Wgsl.Buffer(Pair) } -> Pair
second_names = |id, inputs| inputs.pairs.at(id.index)

declares : Try(Wgsl.Compiled, Wgsl.Error), Str -> Bool
declares = |result, text| match result {
	Ok(compiled) => compiled.kernel.source.contains(text)
	Err(_) => Bool.False
}

expect {
	pair = text_of([Code.ty_of(pair_proxy)])
	zam = text_of([Code.ty_of(zam_proxy)])
	first = Wgsl.compile(first_names)
	second = Wgsl.compile(second_names)
	declares(first, pair) and declares(second, pair) and declares(first, zam) and declares(first, "struct Id {") and declares(second, "struct Id {")
}

expect
	match Wgsl.compile(first_names) {
		Ok(compiled) => compiled.layout.map(|slot| (slot.name, slot.role, slot.type_name)) == [("in_pairs", Input, "S_fa18e445"), ("in_zams", Input, "Zam"), ("result", Own, "S_fa18e445")]
		Err(_) => Bool.False
	}

# ---- function: one Roc function for a hand-written skeleton ----

latest : Try(Wgsl.Function, Wgsl.Error)
latest = Wgsl.function(Scan.latest, "op")

expect
	match latest {
		Ok(f) => f.params == ["u32", "u32"] and f.result == "u32" and f.structs == "" and f.source.starts_with("fn op(p0 : u32, p1 : u32) -> u32 {\n") and f.source.ends_with("}\n")
		Err(_) => Bool.False
	}

# The description of `op` gives what a direct call gives, and the twin folds from the left.
expect {
	graph = Wgsl.describe(Scan.latest)
	call = |a, b| Interp.call_row(graph, graph.root_row(), [Value.U32(a), Value.U32(b)], [])
	call(3, 0) == Ok(Value.U32(Scan.latest(3, 0))) and call(3, 4) == Ok(Value.U32(Scan.latest(3, 4)))
}

expect Scan.exclusive([0, 7, 0, 9, 0], Scan.latest, 0) == [0, 0, 7, 7, 9]
expect Scan.exclusive([1, 2, 3], |a, b| a.plus_wrap(b), 10) == [10, 11, 13]

scan_source : Try(Str, Wgsl.Error)
scan_source = Scan.source(latest, "0u")

# Every marker of the skeleton is replaced, and `op` comes before its first use.
expect
	match scan_source {
		Ok(text) => !text.contains("//@splice") and !text.contains("/*@") and text.contains("alias Item = u32;") and text.contains("const IDENTITY : Item = 0u;") and Str.split_on(text, "fn op(").len() == 2
		Err(_) => Bool.False
	}

## A helper called twice is a WGSL function named after the spliced one.
double_up : U32 -> U32
double_up = |x| {
	var $out = x
	for _ in 0.U32..<2 {
		$out = $out.plus_wrap($out)
	}
	$out
}

twice_each : U32, U32 -> U32
twice_each = |a, b| double_up(a).plus_wrap(double_up(b))

expect
	match Wgsl.function(twice_each, "key") {
		Ok(f) => f.source.contains("fn key_r1(") and f.source.contains("= key_r1(p0);") and f.source.contains("= key_r1(p1);") and f.source.contains("fn key(p0 : u32, p1 : u32) -> u32 {")
		Err(_) => Bool.False
	}

## Records: the structs of the function's own types, in the names `struct_text` gives them.
shift_pair : Pair, U32 -> Pair
shift_pair = |p, by| { a: p.a.plus_wrap(by), b: p.b }

expect
	match Wgsl.function(shift_pair, "shift") {
		Ok(f) => f.params == ["S_fa18e445", "u32"] and f.result == "S_fa18e445" and f.structs == text_of([Code.ty_of(pair_proxy)])
		Err(_) => Bool.False
	}

## A record with a Bool: both struct forms come with the function.
Toggle := { on : Bool, n : U32 }

toggle : Toggle, U32 -> Toggle
toggle = |t, by| { on: !t.on, n: t.n.plus_wrap(by) }

toggle_proxy : Code.Proxy(Toggle)
toggle_proxy = Code.proxy()

toggled : Try(Wgsl.Function, Wgsl.Error)
toggled = Wgsl.function(toggle, "flip_on")

expect
	match toggled {
		Ok(f) => f.params == ["Toggle", "u32"] and f.result == "Toggle" and f.structs == text_of([Code.ty_of(toggle_proxy)]) and f.structs.contains("fn Toggle_load(s : Toggle_s) -> Toggle {") and f.source.starts_with("fn flip_on(p0 : Toggle, p1 : u32) -> Toggle {\n")
		Err(_) => Bool.False
	}

expect {
	graph = Wgsl.describe(toggle)
	input = Value.Fields([{ name: "n", value: Value.U32(4) }, { name: "on", value: Value.Boolean(Bool.False) }])
	Interp.call_row(graph, graph.root_row(), [input, Value.U32(3)], []) == Ok(Value.Fields([{ name: "n", value: Value.U32(7) }, { name: "on", value: Value.Boolean(Bool.True) }]))
}

# The struct of an output kind is a value: it has no buffer form, also with a Bool below it.
push_toggle : Toggle -> Wgsl.Append(Toggle)
push_toggle = |t| if (t.on) Push(t) else Skip

expect
	match Wgsl.function(push_toggle, "keep") {
		Ok(f) => f.structs.contains("struct Toggle_s {") and !f.structs.contains("struct Push_Toggle_s")
		Err(_) => Bool.False
	}

function_refusal : Try(Wgsl.Function, Wgsl.Error) -> Str
function_refusal = |result| match result {
	Ok(_) => "translated"
	Err(error) => error.to_str()
}

first_of : Wgsl.Buffer(U32), U32 -> U32
first_of = |xs, i| xs.at(i)

boxed_op : U32, U32 -> U32
boxed_op = |a, b| Box.unbox(Box.box(a)).plus_wrap(b)

expect function_refusal(Wgsl.function(Scan.latest, "2op")).contains("is not a name for a WGSL function")
expect function_refusal(Wgsl.function(Scan.latest, "loop")).contains("is not a name for a WGSL function")
expect function_refusal(Wgsl.function(first_of, "op")).contains("takes values, not a Wgsl.Buffer")
expect function_refusal(Wgsl.function(fact, "op")).contains("a spliced function cannot call a function that reaches itself")
expect function_refusal(Wgsl.function(boxed_op, "op")).contains("(in the function: `Box.box`)")

# ---- several outputs (row XL4) ----

Pose := { x : F32, y : F32 }

Event := { other : U32, impulse : F32 }

MoveIn : { poses : Wgsl.Buffer(Pose), params : Wgsl.Buffer({ n : U32 }) }

MoveOut : { pose : Wgsl.Own(Pose), event : Wgsl.Own(Event), hits : Wgsl.Own(U32) }

## Two records and a scalar, with an early return.
fallen : Wgsl.Id, MoveIn -> MoveOut
fallen = |id, inputs| {
	b = inputs.poses.at(id.index)
	if id.index >= inputs.params.at(0).n {
		return { pose: Wgsl.own(b), event: Wgsl.own(Event.({ other: 0, impulse: 0 })), hits: Wgsl.own(0) }
	}
	next = Pose.({ x: b.x, y: b.y - 1 })
	hit = next.y < 0
	{
		pose: Wgsl.own(next),
		event: Wgsl.own(Event.({ other: id.index, impulse: if (hit) 1 else 0 })),
		hits: Wgsl.own(if (hit) 1 else 0),
	}
}

move_poses : List({ x : F32, y : F32 })
move_poses = [{ x: 0, y: 2 }, { x: 1, y: 0.5 }, { x: 2, y: -3 }, { x: 3, y: 5 }]

pose_value : Pose -> Value
pose_value = |p| Value.Fields([{ name: "x", value: Value.F32(p.x) }, { name: "y", value: Value.F32(p.y) }])

event_value : Event -> Value
event_value = |e| Value.Fields([{ name: "impulse", value: Value.F32(e.impulse) }, { name: "other", value: Value.U32(e.other) }])

## A run of `count` invocations, not padded, of outputs that are all `Own`.
owns : U32, List(Str) -> { count : U32, padded : Bool, outputs : List({ name : Str, init : Interp.Init }) }
owns = |count, names| { count, padded: Bool.False, outputs: names.map(|name| { name, init: Own }) }

# `run_outputs` gives each output, in name order, as the direct call does; index 3 is past `n`.
expect {
	poses = move_poses.map(|p| Pose.(p))
	inputs = { poses: Wgsl.Buffer.from_list(poses), params: Wgsl.Buffer.from_list([{ n: 3 }]) }
	direct = ids(4).map(|i| fallen(Wgsl.Id.at(i), inputs))
	buffers = [{ name: "params", items: [Value.Fields([{ name: "n", value: Value.U32(3) }])] }, { name: "poses", items: poses.map(pose_value) }]
	Interp.run_outputs(Wgsl.describe(fallen), buffers, owns(4, ["event", "hits", "pose"]))
		== Ok([
			{ name: "event", got: Own(direct.map(|r| event_value(r.event.value))) },
			{ name: "hits", got: Own(direct.map(|r| Value.U32(r.hits.value))) },
			{ name: "pose", got: Own(direct.map(|r| pose_value(r.pose.value))) },
		])
}

expect
	match Wgsl.compile(fallen) {
		Ok(compiled) => {
			slots = compiled.layout.map(|slot| (slot.name, slot.slot, slot.stride, slot.role))
			source = compiled.kernel.source
			(
				slots == [("in_params", 0, 4, Input), ("in_poses", 1, 8, Input), ("out_event", 2, 8, Own), ("out_hits", 3, 4, Own), ("out_pose", 4, 8, Own)]
					and source.contains("arrayLength(&out_event)")
					and source.contains("out_event[item] = o.event;")
					and source.contains("out_hits[item] = o.hits;")
					and source.contains("out_pose[item] = o.pose;")
			)
		}
		Err(_) => Bool.False
	}

TwinIn : { xs : Wgsl.Buffer(U32) }

## A `return` inside a loop writes every output, as the end does.
searched : Wgsl.Id, TwinIn -> { found : Wgsl.Own(U32), turns : Wgsl.Own(U32) }
searched = |id, inputs| {
	x = inputs.xs.at(id.index)
	for k in 0.U32..<4 {
		if x == k {
			return { found: Wgsl.own(1), turns: Wgsl.own(k) }
		}
	}
	{ found: Wgsl.own(0), turns: Wgsl.own(4) }
}

search_xs : List(U32)
search_xs = [0, 2, 3, 9]

expect {
	inputs = { xs: Wgsl.Buffer.from_list(search_xs) }
	direct = ids(4).map(|i| searched(Wgsl.Id.at(i), inputs))
	Interp.run_outputs(Wgsl.describe(searched), [{ name: "xs", items: search_xs.map(|x| Value.U32(x)) }], owns(4, ["found", "turns"]))
		== Ok([
			{ name: "found", got: Own(direct.map(|r| Value.U32(r.found.value))) },
			{ name: "turns", got: Own(direct.map(|r| Value.U32(r.turns.value))) },
		])
}

expect
	match Wgsl.compile(searched) {
		Ok(compiled) => {
			source = compiled.kernel.source
			source.split_on("out_found[item] = o.found;").len() == 3 and source.split_on("out_turns[item] = o.turns;").len() == 3
		}
		Err(_) => Bool.False
	}

# `Own` as the whole result is the item, bound as `result`.
owned : Wgsl.Id, DoubleIn -> Wgsl.Own(F32)
owned = |id, inputs| Wgsl.own(inputs.xs.at(id.index) * 2)

expect
	match (Wgsl.compile(owned), Wgsl.compile(double)) {
		(Ok(a), Ok(b)) => a.layout == b.layout and a.kernel.source.contains("result[item] = ")
		_ => Bool.False
	}

expect {
	inputs = [{ name: "xs", items: double_xs.map(|x| Value.F32(x)) }]
	match Interp.dispatch(Wgsl.describe(double), inputs, 5) {
		Ok(items) => Interp.run_outputs(Wgsl.describe(owned), inputs, owns(5, ["result"])) == Ok([{ name: "result", got: Own(items) }])
		Err(_) => Bool.False
	}
}

# A field that is not an output kind.
half_owned : Wgsl.Id, DoubleIn -> { a : Wgsl.Own(F32), pose : F32 }
half_owned = |id, inputs| {
	x = inputs.xs.at(id.index)
	{ a: Wgsl.own(x), pose: x }
}

expect refusal(Wgsl.compile(half_owned)) == "bad interface: the field `pose` of a kernel with several outputs is `F32`; write Wgsl.Own(F32)"

OwnItems : { xs : Wgsl.Buffer(Wgsl.Own(F32)) }

own_input : Wgsl.Id, OwnItems -> U32
own_input = |id, _inputs| id.index

expect refusal(Wgsl.compile(own_input)).contains("Own is a whole output")

# An Own is erased, so a kernel that opens or builds one by hand is refused.
wrapped : F32 -> Wgsl.Own(F32)
wrapped = |x| Wgsl.own(x * 3)

opened : Wgsl.Id, DoubleIn -> F32
opened = |id, inputs| wrapped(inputs.xs.at(id.index)).value

built : Wgsl.Id, DoubleIn -> Wgsl.Own(F32)
built = |id, inputs| Wgsl.Own.({ value: inputs.xs.at(id.index) })

expect refusal(Wgsl.compile(opened)).contains("a Wgsl.Own is an output")
expect refusal(Wgsl.compile(built)).contains("a Wgsl.Own is an output")

## Two outputs with a Bool, each stored by its own struct.
Hit := { live : Bool, at : U32 }

Seen := { odd : Bool }

hit_step : Wgsl.Id, TwinIn -> { hit : Wgsl.Own(Hit), seen : Wgsl.Own(Seen) }
hit_step = |id, inputs| {
	x = inputs.xs.at(id.index)
	big = x > 1
	odd = x.rem_by(2) == 1
	{ hit: Wgsl.own(Hit.({ live: big, at: x })), seen: Wgsl.own(Seen.({ odd: odd })) }
}

expect
	match Wgsl.compile(hit_step) {
		Ok(compiled) => {
			source = compiled.kernel.source
			(
				compiled.layout.map(|slot| (slot.name, slot.type_name)) == [("in_xs", "u32"), ("out_hit", "Hit_s"), ("out_seen", "Seen_s")]
					and source.contains("out_hit[item] = Hit_store(o.hit);")
					and source.contains("out_seen[item] = Seen_store(o.seen);")
			)
		}
		Err(_) => Bool.False
	}

expect {
	inputs = { xs: Wgsl.Buffer.from_list(search_xs) }
	direct = ids(4).map(|i| hit_step(Wgsl.Id.at(i), inputs))
	Interp.run_outputs(Wgsl.describe(hit_step), [{ name: "xs", items: search_xs.map(|x| Value.U32(x)) }], owns(4, ["hit", "seen"]))
		== Ok([
			{ name: "hit", got: Own(direct.map(|r| Value.Fields([{ name: "at", value: Value.U32(r.hit.value.at) }, { name: "live", value: Value.Boolean(r.hit.value.live) }]))) },
			{ name: "seen", got: Own(direct.map(|r| Value.Fields([{ name: "odd", value: Value.Boolean(r.seen.value.odd) }]))) },
		])
}

# An Own inside an item is no field.
NestedOwn : { xs : Wgsl.Buffer({ a : Wgsl.Own(F32) }) }

nested_own : Wgsl.Id, NestedOwn -> U32
nested_own = |id, _inputs| id.index

expect refusal(Wgsl.compile(nested_own)).contains("the field `a` of an item of `xs`")

# The binding limit counts inputs and outputs: `fallen` binds 5.
expect {
	message = refusal(Wgsl.compile_with(fallen, { ..Wgsl.default_options, max_bindings: 4 }))
	message.contains("5 bindings, and a kernel binds at most 4 (Wgsl.Options.max_bindings): in_params, in_poses, out_event, out_hits, out_pose") and message.contains("(in the kernel: its bindings)")
}

expect refusal(Wgsl.compile_with(fallen, { ..Wgsl.default_options, max_bindings: 5 })) == "translated"

# The default limit is 8.
Wide : { a : Wgsl.Own(U32), b : Wgsl.Own(U32), c : Wgsl.Own(U32), d : Wgsl.Own(U32), e : Wgsl.Own(U32), f : Wgsl.Own(U32), g : Wgsl.Own(U32), h : Wgsl.Own(U32) }

nine : Wgsl.Id, RecIn -> Wide
nine = |id, inputs| {
	n = Wgsl.own(inputs.xs.at(id.index))
	{ a: n, b: n, c: n, d: n, e: n, f: n, g: n, h: n }
}

expect refusal(Wgsl.compile(nine)).contains("9 bindings, and a kernel binds at most 8")

# ---- output kinds: Scatter, Append and bins (row XL5) ----

Ranked : { key : U32, rank : U32 }

PlaceIn : { ranked : Wgsl.Buffer(Ranked), params : Wgsl.Buffer({ n : U32 }) }

## A permutation: entry `i` goes to its rank, so no two invocations write one index.
place : Wgsl.Id, PlaceIn -> Wgsl.Scatter(U32)
place = |id, inputs| {
	if id.index >= inputs.params.at(0).n {
		return Skip
	}
	e = inputs.ranked.at(id.index)
	Write(e.rank, e.key)
}

## Two entries write the index `key % 4`.
collide : Wgsl.Id, PlaceIn -> Wgsl.Scatter(U32)
collide = |id, inputs| {
	e = inputs.ranked.at(id.index)
	Write(e.key.rem_by(4), id.index)
}

## No guard: a padded run reads past the end of `xs`.
unguarded : Wgsl.Id, TwinIn -> Wgsl.Scatter(U32)
unguarded = |id, inputs| Write(id.index, inputs.xs.at(id.index))

place_ranked : List(Ranked)
place_ranked = [{ key: 10, rank: 3 }, { key: 11, rank: 0 }, { key: 12, rank: 5 }, { key: 13, rank: 1 }, { key: 14, rank: 2 }, { key: 99, rank: 4 }]

ranked_value : Ranked -> Value
ranked_value = |e| Value.Fields([{ name: "key", value: Value.U32(e.key) }, { name: "rank", value: Value.U32(e.rank) }])

place_buffers : Interp.Buffers
place_buffers = [{ name: "params", items: [Value.Fields([{ name: "n", value: Value.U32(5) }])] }, { name: "ranked", items: place_ranked.map(ranked_value) }]

scatter_value : Wgsl.Scatter(U32) -> Value
scatter_value = |e| match e {
	Write(at, x) => Value.Tagged("Write", [Value.U32(at), Value.U32(x)])
	Skip => Value.Tagged("Skip", [])
}

## One output of a run of `count` invocations.
one : U32, Bool, Str, Interp.Init -> { count : U32, padded : Bool, outputs : List({ name : Str, init : Interp.Init }) }
one = |count, padded, name, init| { count, padded, outputs: [{ name, init }] }

u32s : List(U32) -> List(Value)
u32s = |xs| xs.map(|x| Value.U32(x))

i32s : List(I32) -> List(Value)
i32s = |xs| xs.map(|x| Value.I32(x))

# The description gives each emit as the direct call does.
expect {
	inputs = { ranked: Wgsl.Buffer.from_list(place_ranked), params: Wgsl.Buffer.from_list([{ n: 5 }]) }
	direct = ids(6).map(|i| scatter_value(place(Wgsl.Id.at(i), inputs)))
	Interp.dispatch(Wgsl.describe(place), place_buffers, 6) == Ok(direct)
}

# Entry 5 is past `n`, so index 4 keeps its item; the guard holds in the padded run too.
expect {
	want = Ok([{ name: "result", got: Scatter(u32s([11, 13, 14, 10, 7, 12])) }])
	target = Scatter(u32s(List.repeat(7, 6)))
	Interp.run_outputs(Wgsl.describe(place), place_buffers, one(6, Bool.False, "result", target)) == want
		and Interp.run_outputs(Wgsl.describe(place), place_buffers, one(6, Bool.True, "result", target)) == want
}

expect Interp.run_outputs(Wgsl.describe(collide), place_buffers, one(6, Bool.False, "result", Scatter(u32s(List.repeat(0, 6))))) == Err(Race("invocations 0 and 4 both write index 2 of result"))
expect Interp.run_outputs(Wgsl.describe(place), place_buffers, one(6, Bool.False, "result", Scatter(u32s([0, 0, 0])))) == Err(OutOfRange("invocation 0 writes index 3 of 3 of result"))

# 5 items need no guard in a run of 5; the padded run of 64 reads `xs[5]`.
expect {
	inputs = [{ name: "xs", items: u32s([4, 3, 2, 1, 0]) }]
	target = Scatter(u32s(List.repeat(9, 5)))
	Interp.run_outputs(Wgsl.describe(unguarded), inputs, one(5, Bool.False, "result", target)) == Ok([{ name: "result", got: Scatter(u32s([4, 3, 2, 1, 0])) }])
		and Interp.run_outputs(Wgsl.describe(unguarded), inputs, one(5, Bool.True, "result", target)) == Err(OutOfRange("xs[5]"))
}

## A push from every invocation, with no guard and no read.
every : Wgsl.Id, TwinIn -> Wgsl.Append(U32)
every = |id, _inputs| Push(id.index)

# The padded run is whole workgroups of 64: 5 and 64 invocations push 64, 65 push 128.
expect {
	pushes = |count| match Interp.run_outputs(Wgsl.describe(every), [], one(count, Bool.True, "result", Append({ start: 0, capacity: 0 }))) {
		Ok([{ name: _, got: Append(list) }]) => list.count
		_ => 0
	}
	(pushes(5), pushes(64), pushes(65)) == (64, 64, 128)
}

# A run of 64 has no padding.
expect {
	inputs = [{ name: "xs", items: u32s(ids(64)) }]
	Interp.run_outputs(Wgsl.describe(unguarded), inputs, one(64, Bool.True, "result", Scatter(u32s(List.repeat(0, 64))))) == Ok([{ name: "result", got: Scatter(u32s(ids(64))) }])
}

expect
	match Wgsl.compile(place) {
		Ok(compiled) => {
			source = compiled.kernel.source
			(
				compiled.layout.map(|slot| (slot.name, slot.role, slot.atomic, slot.type_name)) == [("in_params", Input, NotAtomic, "S_1a769bf7"), ("in_ranked", Input, NotAtomic, "S_39667548"), ("result", Scatter, NotAtomic, "u32")]
					and !source.contains("arrayLength(&result)) {\n\t\treturn;")
					and source.contains("Write_u32(0u, 0u, u32())")
					and source.contains("if (e.tag == 1u && e.at < arrayLength(&result)) {\n\t\tresult[e.at] = e.value;\n\t}")
			)
		}
		Err(_) => Bool.False
	}

Touch := { body : U32, deep : Bool, depth : F32 }

Ball : { y : F32, r : F32 }

TouchIn : { balls : Wgsl.Buffer(Ball), params : Wgsl.Buffer({ n : U32, floor : F32 }) }

## A touch for each ball below the floor, in an append list.
touches : Wgsl.Id, TouchIn -> Wgsl.Append(Touch)
touches = |id, inputs| {
	p = inputs.params.at(0)
	if id.index >= p.n {
		return Skip
	}
	b = inputs.balls.at(id.index)
	depth = p.floor - (b.y - b.r)
	if (depth > 0) Push(Touch.({ body: id.index, deep: depth > 1, depth })) else Skip
}

touch_ys : List(F32)
touch_ys = [0, 2, 0.25, 3, 1, 1.4, 0.2, 5, -1, 2.5]

touch_buffers : Interp.Buffers
touch_buffers = [
	{ name: "balls", items: touch_ys.map(|y| Value.Fields([{ name: "r", value: Value.F32(0.5) }, { name: "y", value: Value.F32(y) }])) },
	{ name: "params", items: [Value.Fields([{ name: "floor", value: Value.F32(1) }, { name: "n", value: Value.U32(10) }])] },
]

touch_value : Touch -> Value
touch_value = |t| Value.Fields([{ name: "body", value: Value.U32(t.body) }, { name: "deep", value: Value.Boolean(t.deep) }, { name: "depth", value: Value.F32(t.depth) }])

## The pushes of the direct calls, in invocation order.
touch_pushes : List(Value)
touch_pushes = {
	inputs = { balls: Wgsl.Buffer.from_list(touch_ys.map(|y| { y, r: 0.5 })), params: Wgsl.Buffer.from_list([{ n: 10, floor: 1 }]) }
	ids(12).fold(
		[],
		|acc, i| match touches(Wgsl.Id.at(i), inputs) {
			Push(t) => acc.append(touch_value(t))
			Skip => acc
		},
	)
}

append_of : U32, U32 -> { count : U32, padded : Bool, outputs : List({ name : Str, init : Interp.Init }) }
append_of = |start, capacity| one(10, Bool.True, "result", Append({ start, capacity }))

# Six pushes, in invocation order; with the counter at 3, slots 3 to 7 hold the first five.
expect touch_pushes.len() == 6
expect Interp.run_outputs(Wgsl.describe(touches), touch_buffers, append_of(0, 16)) == Ok([{ name: "result", got: Append({ count: 6, items: touch_pushes, dropped: 0 }) }])
expect Interp.run_outputs(Wgsl.describe(touches), touch_buffers, append_of(0, 4)) == Ok([{ name: "result", got: Append({ count: 6, items: touch_pushes.take_first(4), dropped: 2 }) }])
expect Interp.run_outputs(Wgsl.describe(touches), touch_buffers, append_of(3, 8)) == Ok([{ name: "result", got: Append({ count: 9, items: touch_pushes.take_first(5), dropped: 1 }) }])

# An append list read back from the GPU has the same items in another order.
expect Interp.same_set(touch_pushes, touch_pushes.drop_first(3).concat(touch_pushes.take_first(3)))
expect !Interp.same_set(touch_pushes, touch_pushes.drop_first(1).append(touch_pushes.last() ?? Value.Unset))
expect !Interp.same_set(touch_pushes.drop_first(1), touch_pushes)

expect
	match Wgsl.compile(touches) {
		Ok(compiled) => {
			source = compiled.kernel.source
			(
				compiled.layout.map(|slot| (slot.name, slot.slot, slot.stride, slot.role, slot.type_name)) == [("in_balls", 0, 8, Input, "S_c8d5351a"), ("in_params", 1, 8, Input, "S_50b72f56"), ("count", 2, 4, AppendCount, "atomic<u32>"), ("result", 3, 12, AppendItems, "Touch_s")]
					and source.contains("var<storage, read_write> count : array<atomic<u32>>;")
					and source.contains("\tif (e.tag == 1u) {\n\t\tlet slot = atomicAdd(&count[0], 1u);\n\t\tif (slot < arrayLength(&result)) {\n\t\t\tresult[slot] = Touch_store(e.value);")
					and source.contains("struct Push_Touch {\n\ttag : u32,\n\tvalue : Touch,\n}")
					and !source.contains("Push_Touch_s")
			)
		}
		Err(_) => Bool.False
	}

BinIn : { xs : Wgsl.Buffer(I32) }

BinOut : { count : Wgsl.Sum(U32), high : Wgsl.Max(I32), low : Wgsl.Min(I32), mask : Wgsl.Or(U32), seen : Wgsl.Own(U32), total : Wgsl.SumWrap(U32) }

## Every combining kind, and an Own output that gives the domain.
binned : Wgsl.Id, BinIn -> BinOut
binned = |id, inputs| {
	x = inputs.xs.at(id.index)
	bin = x.to_u32_wrap().bitwise_and(3)
	{
		count: Bin(bin, 1),
		high: Bin(bin, x),
		low: if (x == 0) Skip else Bin(bin, x),
		mask: Bin(bin, x.to_u32_wrap()),
		seen: Wgsl.own(bin),
		total: Bin(0, x.to_u32_wrap()),
	}
}

bin_xs : List(I32)
bin_xs = [5, -3, 8, 2, -7, 13, 0, 6]

bin_inits : List({ name : Str, init : Interp.Init })
bin_inits = [
	{ name: "count", init: Bins(u32s([0, 0, 0, 0])) },
	{ name: "high", init: Bins(i32s([-100, -100, -100, -100])) },
	{ name: "low", init: Bins(i32s([100, 100, 100, 100])) },
	{ name: "mask", init: Bins(u32s([0, 0, 0, 0])) },
	{ name: "seen", init: Own },
	{ name: "total", init: Bins(u32s([0])) },
]

bins_run : List({ name : Str, init : Interp.Init }) -> Try(List({ name : Str, got : Interp.Got }), Interp.Error)
bins_run = |inits| Interp.run_outputs(Wgsl.describe(binned), [{ name: "xs", items: i32s(bin_xs) }], { count: 8, padded: Bool.True, outputs: inits })

## The emits of one direct call, in name order.
bin_values : BinOut -> List(Value)
bin_values = |r| {
	tag = |name, at, amount| Value.Tagged(name, [Value.U32(at), amount])
	skip = Value.Tagged("Skip", [])
	count = match r.count {
		Bin(at, n) => tag("Bin", at, Value.U32(n))
		Skip => skip
	}
	high = match r.high {
		Bin(at, n) => tag("Bin", at, Value.I32(n))
		Skip => skip
	}
	low = match r.low {
		Bin(at, n) => tag("Bin", at, Value.I32(n))
		Skip => skip
	}
	mask = match r.mask {
		Bin(at, n) => tag("Bin", at, Value.U32(n))
		Skip => skip
	}
	total = match r.total {
		Bin(at, n) => tag("Bin", at, Value.U32(n))
		Skip => skip
	}
	[count, high, low, mask, Value.U32(r.seen.value), total]
}

expect {
	inputs = { xs: Wgsl.Buffer.from_list(bin_xs) }
	direct = ids(8).map(|i| bin_values(binned(Wgsl.Id.at(i), inputs)))
	names = ["count", "high", "low", "mask", "seen", "total"]
	got = Interp.dispatch(Wgsl.describe(binned), [{ name: "xs", items: i32s(bin_xs) }], 8)
		.map_ok(|values| values.map(|v| names.map(|name| v.get_field(name) ?? Value.Unset)))
	got == Ok(direct)
}

# Bins 0 to 3 of 5, -3, 8, 2, -7, 13, 0, 6 are 1, 1, 0, 2, 1, 1, 0, 2; the total wraps.
expect
	bins_run(bin_inits)
		== Ok([
			{ name: "count", got: Bins(u32s([2, 4, 2, 0])) },
			{ name: "high", got: Bins(i32s([8, 13, 6, -100])) },
			{ name: "low", got: Bins(i32s([8, -7, 2, 100])) },
			{ name: "mask", got: Bins(u32s([8, 0xFFFFFFFD, 6, 0])) },
			{ name: "seen", got: Own(u32s([1, 1, 0, 2, 1, 1, 0, 2])) },
			{ name: "total", got: Bins(u32s([24])) },
		])

# The init list names each output once, with an init of its kind.
expect bins_run(bin_inits.drop_last(1)) == Err(Mismatch("no init for the output `total`"))
expect bins_run(bin_inits.append({ name: "spare", init: Own })) == Err(Mismatch("the kernel has no output `spare`"))
expect bins_run(bin_inits.drop_first(1).prepend({ name: "count", init: Own })) == Err(Mismatch("the output `count` is a Sum, and its init is not"))
expect bins_run(bin_inits.map(|i| if (i.name == "seen") { name: "seen", init: Bins([]) } else i)) == Err(Mismatch("the output `seen` is a Own, and its init is not"))
expect bins_run(bin_inits.map(|i| if (i.name == "total") { name: "total", init: Bins([]) } else i)) == Err(OutOfRange("invocation 0 writes bin 0 of 0 of out_total"))
expect bins_run(bin_inits.map(|i| if (i.name == "count") { name: "count", init: Bins(u32s([0, 0xFFFFFFFF, 0, 0])) } else i)) == Err(Overflow("bin 1 of out_count"))

## A Sum that wraps is an overflow; SumWrap is the kind that wraps.
summed : Wgsl.Id, BinIn -> Wgsl.Sum(U32)
summed = |id, inputs| Bin(0, inputs.xs.at(id.index).to_u32_wrap())

expect Interp.run_outputs(Wgsl.describe(summed), [{ name: "xs", items: i32s(bin_xs) }], one(8, Bool.False, "result", Bins(u32s([0])))) == Err(Overflow("bin 0 of result"))

expect
	match Wgsl.compile(binned) {
		Ok(compiled) => {
			source = compiled.kernel.source
			(
				compiled.layout.map(|slot| (slot.name, slot.role, slot.atomic, slot.type_name)) == [("in_xs", Input, NotAtomic, "i32"), ("out_count", Bins, AtomicU32, "atomic<u32>"), ("out_high", Bins, AtomicI32, "atomic<i32>"), ("out_low", Bins, AtomicI32, "atomic<i32>"), ("out_mask", Bins, AtomicU32, "atomic<u32>"), ("out_seen", Own, NotAtomic, "u32"), ("out_total", Bins, AtomicU32, "atomic<u32>")]
					and source.contains("if (item >= arrayLength(&out_seen)) {")
					and source.contains("if (o.count.tag == 1u && o.count.at < arrayLength(&out_count)) {\n\t\tatomicAdd(&out_count[o.count.at], o.count.value);")
					and source.contains("\tatomicMax(&out_high[o.high.at], o.high.value);")
					and source.contains("\tatomicMin(&out_low[o.low.at], o.low.value);")
					and source.contains("\tatomicOr(&out_mask[o.mask.at], o.mask.value);")
					and source.contains("\tatomicAdd(&out_total[o.total.at], o.total.value);")
					and source.contains("Bin_i32(0u, 0u, i32())")
					and source.contains("\tout_seen[item] = o.seen;")
			)
		}
		Err(_) => Bool.False
	}

ContactOut : { deep : Wgsl.Sum(U32), hits : Wgsl.Append(U32), marks : Wgsl.Scatter(F32) }

## An Append, a Scatter and a Sum, and no Own output: the kernel guards.
contacts : Wgsl.Id, TouchIn -> ContactOut
contacts = |id, inputs| {
	p = inputs.params.at(0)
	if id.index >= p.n {
		return { deep: Skip, hits: Skip, marks: Skip }
	}
	b = inputs.balls.at(id.index)
	depth = p.floor - (b.y - b.r)
	{
		deep: if (depth > 1) Bin(0, 1) else Skip,
		hits: if (depth > 0) Push(id.index) else Skip,
		marks: Write(p.n - 1 - id.index, depth),
	}
}

contact_inits : List({ name : Str, init : Interp.Init })
contact_inits = [{ name: "deep", init: Bins(u32s([0])) }, { name: "hits", init: Append({ start: 0, capacity: 16 }) }, { name: "marks", init: Scatter(List.repeat(Value.F32(0), 10)) }]

expect {
	depths = ids(10).map(|i| Value.F32(1 - ((touch_ys.get((9 - i).to_u64()) ?? 0) - 0.5)))
	Interp.run_outputs(Wgsl.describe(contacts), touch_buffers, { count: 10, padded: Bool.True, outputs: contact_inits })
		== Ok([
			{ name: "deep", got: Bins(u32s([4])) },
			{ name: "hits", got: Append({ count: 6, items: u32s([0, 2, 4, 5, 6, 8]), dropped: 0 }) },
			{ name: "marks", got: Scatter(depths) },
		])
}

expect
	match Wgsl.compile(contacts) {
		Ok(compiled) => {
			source = compiled.kernel.source
			(
				compiled.layout.map(|slot| (slot.name, slot.slot, slot.role)) == [("in_balls", 0, Input), ("in_params", 1, Input), ("out_deep", 2, Bins), ("out_hits_count", 3, AppendCount), ("out_hits", 4, AppendItems), ("out_marks", 5, Scatter)]
					and source.contains("\tlet slot = atomicAdd(&out_hits_count[0], 1u);")
					and source.contains("out_marks[o.marks.at] = o.marks.value;")
					and !source.contains("\tif (item >= arrayLength(")
					# The compiler joins the early return and the end: one write of each output.
					and source.split_on("atomicAdd(&out_deep[o.deep.at], o.deep.value);").len() == 2
			)
		}
		Err(_) => Bool.False
	}

# An Append counts two bindings in the limit.
expect refusal(Wgsl.compile_with(contacts, { ..Wgsl.default_options, max_bindings: 5 })).contains("6 bindings, and a kernel binds at most 5 (Wgsl.Options.max_bindings): in_balls, in_params, out_deep, out_hits_count, out_hits, out_marks")

floated : Wgsl.Id, DoubleIn -> Wgsl.Sum(F32)
floated = |id, inputs| Bin(0, inputs.xs.at(id.index))

expect refusal(Wgsl.compile(floated)) == "bad type: a bin of `result` is a U32 or an I32, as WGSL has atomics only on them; this one is `F32`. A sum of F32 values is the reduce skeleton"

counted_twice : Wgsl.Id, RecIn -> { a : Wgsl.Append(U32), a_count : Wgsl.Own(U32) }
counted_twice = |id, inputs| {
	x = inputs.xs.at(id.index)
	{ a: Push(x), a_count: Wgsl.own(x) }
}

expect refusal(Wgsl.compile(counted_twice)).contains("two outputs of the kernel bind `out_a_count`")

# A field that is not an output kind beside one of another kind.
half_summed : Wgsl.Id, RecIn -> { a : Wgsl.Sum(U32), n : U32 }
half_summed = |id, inputs| {
	x = inputs.xs.at(id.index)
	{ a: Bin(0, x), n: x }
}

expect refusal(Wgsl.compile(half_summed)) == "bad interface: the field `n` of a kernel with several outputs is `U32`; write Wgsl.Own(U32)"

# The record of the outputs is in no buffer: it has no buffer form. A nested item struct has one.
expect
	match Wgsl.compile(hit_step) {
		Ok(c) => Str.split_on(c.kernel.source, "_store(v : ").len() == 3 and c.kernel.source.contains("fn Hit_store(") and c.kernel.source.contains("fn Seen_store(")
		Err(_) => Bool.False
	}

expect
	match Wgsl.compile(flags) {
		Ok(c) => c.kernel.source.contains("fn Point_load(") and c.kernel.source.contains("fn S_0ec58878_load(")
		Err(_) => Bool.False
	}

# ---- printing ----

kernels : List((Str, Try(Wgsl.Compiled, Wgsl.Error)))
kernels = [
	("double", Wgsl.compile(double)),
	("escape", Wgsl.compile(escape)),
	("step", Wgsl.compile(step)),
	("colour", Wgsl.compile(colour)),
	("counted", Wgsl.compile(counted)),
	("sums", Wgsl.compile(sums)),
	("gathered", Wgsl.compile(gathered)),
	("fe_step", Wgsl.compile(fe_step)),
	("grid2_cell", Wgsl.compile(grid2_cell)),
	("grid3_cell", Wgsl.compile(grid3_cell)),
	("nested_item", Wgsl.compile(nested_item)),
	("bool_out", Wgsl.compile(bool_out)),
	("flags", Wgsl.compile(flags)),
	("fallen", Wgsl.compile(fallen)),
	("searched", Wgsl.compile(searched)),
	("hit_step", Wgsl.compile(hit_step)),
	("place", Wgsl.compile(place)),
	("touches", Wgsl.compile(touches)),
	("binned", Wgsl.compile(binned)),
	("contacts", Wgsl.compile(contacts)),
]

main! = |_args| {
	for (name, result) in kernels {
		match result {
			Ok(compiled) => {
				echo!("//== ${name}\n")
				echo!(compiled.kernel.source)
			}
			Err(error) => echo!("//!! ${name}: ${error.to_str()}\n")
		}
	}
	match toggled {
		Ok(f) => {
			echo!("//== function_bool\n")
			echo!("${f.structs}${f.source}")
		}
		Err(error) => echo!("//!! function_bool: ${error.to_str()}\n")
	}
	match scan_source {
		Ok(text) => {
			echo!("//== scan\n")
			echo!(text)
		}
		Err(error) => echo!("//!! scan: ${error.to_str()}\n")
	}
	Ok({})
}

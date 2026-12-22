import floatexp.Complex
import Kernels
import Math

## The CPU twin of each kernel: the same function of `Math`, run for every invocation of a
## dispatch, over the bytes of the buffers. For tests, for a CPU fake of the GPU handle, and
## to compare a GPU result with.
Cpu :: [].{

	## A buffer of items: what `Math` reads with `at`.
	Buf(a) := { items : List(a) }.{
		from_list : List(a) -> Buf(a)
		from_list = |items| { items: items }

		at : Buf(a), U32 -> a
		at = |Buf.(b), index|
			match b.items.get(index.to_u64()) {
				Ok(item) => item
				Err(_) => crash "Cpu.Buf.at: index out of range"
			}
	}

	## Run `kernel` for `items` invocations (rounded up to whole workgroups of 64, as the GPU
	## does), over `inputs`, the bytes of the bindings but the last, in binding order; the
	## bytes of the last binding (the output), `out_len` bytes long. Invocations past the end
	## of the output do nothing. The surface of `colour` is `out_len` bytes of RGBA.
	dispatch : Kernels.Kernel, List(List(U8)), U64, U64 -> List(U8)
	dispatch = |kernel, inputs, items, out_len| {
		rounded = (items + 63) // 64 * 64
		first = inputs.get(0) ?? []
		second = inputs.get(1) ?? []
		third = inputs.get(2) ?? []
		fourth = inputs.get(3) ?? []
		if kernel.source == Kernels.direct.source {
			Cpu.direct(first, second, rounded.min(out_len // 16))
		} else if kernel.source == Kernels.perturb.source {
			Cpu.perturb(first, second, third, fourth, rounded.min(out_len // 24))
		} else if kernel.source == Kernels.colour.source {
			Cpu.colour(first, second, rounded.min(out_len // 4))
		} else if kernel.source == Kernels.reduce.source {
			Cpu.reduce(first, second, rounded.min(out_len // 4))
		} else {
			crash "Cpu.dispatch: not a kernel of mandelbrot"
		}
	}

	## `Math.direct` for the states `0` to `count - 1`: the new state bytes.
	direct : List(U8), List(U8), U64 -> List(U8)
	direct = |params, state, count| {
		inputs = { params: Cpu.Buf.from_list([direct_params(params)]), state: Cpu.Buf.from_list(direct_states(state)) }
		each(count, |i| direct_bytes(Math.direct(i, inputs)))
	}

	## `Math.perturb`, over the orbit bytes of `Orbit.reference` and the table bytes of
	## `Bla.table` (empty when the params have `bla` 0).
	perturb : List(U8), List(U8), List(U8), List(U8), U64 -> List(U8)
	perturb = |orbit, params, state, table, count| {
		inputs = {
			orbit: Cpu.Buf.from_list(orbit_points(orbit)),
			params: Cpu.Buf.from_list([perturb_params(params)]),
			state: Cpu.Buf.from_list(perturb_states(state)),
			table: Cpu.Buf.from_list(bla_entries(table)),
		}
		each(count, |i| perturb_bytes(Math.perturb(i, inputs)))
	}

	## `Math.colour`, each pixel as four `rgba8unorm` bytes.
	colour : List(U8), List(U8), U64 -> List(U8)
	colour = |params, words, count| {
		inputs = { params: Cpu.Buf.from_list([colour_params(params)]), words: Cpu.Buf.from_list(words_of(words)) }
		each(
			count,
			|i| {
				c = Math.colour(i, inputs)
				[unorm(c.r), unorm(c.g), unorm(c.b), unorm(c.a)]
			},
		)
	}

	## `Math.reduce`: a word per block of 16.
	reduce : List(U8), List(U8), U64 -> List(U8)
	reduce = |params, words, count| {
		inputs = { params: Cpu.Buf.from_list([reduce_params(params)]), words: Cpu.Buf.from_list(words_of(words)) }
		each(count, |i| word_bytes([Math.reduce(i, inputs)]))
	}

	## The words of bytes, little endian.
	words_of : List(U8) -> List(U32)
	words_of = |bytes| {
		count = bytes.len() // 4
		var $out = List.with_capacity(count)
		for i in 0.U64..<count {
			byte = |k| (bytes.get(i * 4 + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
			$out = $out.append(byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3)))
		}
		$out
	}

	## Words as bytes, little endian.
	word_bytes : List(U32) -> List(U8)
	word_bytes = |words| words.fold(
		List.with_capacity(words.len() * 4),
		|out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap()),
	)

	## The states of `Kernels.direct`: 4 words each.
	direct_states : List(U8) -> List(Math.DirectState)
	direct_states = |bytes| {
		w = Cpu.words_of(bytes)
		var $out = []
		for i in 0.U64..<(w.len() // 4) {
			at = |k| w.get(i * 4 + k) ?? 0
			$out = $out.append({ done: at(0), n: at(1), zi: F32.from_bits(at(2)), zr: F32.from_bits(at(3)) })
		}
		$out
	}

	## The states of `Kernels.perturb`: 6 words each.
	perturb_states : List(U8) -> List(Math.PerturbState)
	perturb_states = |bytes| {
		w = Cpu.words_of(bytes)
		var $out = []
		for i in 0.U64..<(w.len() // 6) {
			at = |k| w.get(i * 6 + k) ?? 0
			$out = $out.append({ done: at(0), dze: at(1).to_i32_wrap(), dzi: F32.from_bits(at(2)), dzr: F32.from_bits(at(3)), k: at(4), n: at(5) })
		}
		$out
	}

	## The entries of table bytes, 8 words each.
	bla_entries : List(U8) -> List(Math.BlaEntry)
	bla_entries = |bytes| {
		w = Cpu.words_of(bytes)
		var $out = []
		for i in 0.U64..<(w.len() // 8) {
			at = |k| w.get(i * 8 + k) ?? 0
			int = |k| at(k).to_i32_wrap()
			num = |k| F32.from_bits(at(k))
			$out = $out.append({ ae: int(0), aim: num(1), are: num(2), be: int(3), bim: num(4), bre: num(5), r2e: int(6), r2m: num(7) })
		}
		$out
	}

	## The orbit points of orbit bytes.
	orbit_points : List(U8) -> List(Complex)
	orbit_points = |bytes| {
		w = Cpu.words_of(bytes)
		var $out = []
		for i in 0.U64..<(w.len() // 3) {
			at = |k| w.get(i * 3 + k) ?? 0
			point : Complex
			point = { re: F32.from_bits(at(2)), im: F32.from_bits(at(1)), e: at(0).to_i32_wrap() }
			$out = $out.append(point)
		}
		$out
	}

	direct_bytes : Math.DirectState -> List(U8)
	direct_bytes = |s| Cpu.word_bytes([s.done, s.n, s.zi.to_bits(), s.zr.to_bits()])

	perturb_bytes : Math.PerturbState -> List(U8)
	perturb_bytes = |s| Cpu.word_bytes([s.done, s.dze.to_u32_wrap(), s.dzi.to_bits(), s.dzr.to_bits(), s.k, s.n])

	direct_params_bytes : Math.DirectParams -> List(U8)
	direct_params_bytes = |p| Cpu.word_bytes([p.chunk, p.ci.to_bits(), p.cr.to_bits(), p.height, p.limit, p.step.to_bits(), p.width])

	direct_params : List(U8) -> Math.DirectParams
	direct_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ chunk: at(0), ci: F32.from_bits(at(1)), cr: F32.from_bits(at(2)), height: at(3), limit: at(4), step: F32.from_bits(at(5)), width: at(6) }
	}

	perturb_params_bytes : Math.PerturbParams -> List(U8)
	perturb_params_bytes = |p| Cpu.word_bytes([p.bla, p.chunk, p.height, p.limit, p.off_x.to_bits(), p.off_y.to_bits(), p.orbit_len, p.step_e.to_u32_wrap(), p.step_m.to_bits(), p.width])

	perturb_params : List(U8) -> Math.PerturbParams
	perturb_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ bla: at(0), chunk: at(1), height: at(2), limit: at(3), off_x: F32.from_bits(at(4)), off_y: F32.from_bits(at(5)), orbit_len: at(6), step_e: at(7).to_i32_wrap(), step_m: F32.from_bits(at(8)), width: at(9) }
	}

	colour_params_bytes : Math.ColourParams -> List(U8)
	colour_params_bytes = |p| Cpu.word_bytes([p.grid_width, p.limit, p.n_word, p.scale, p.stride, p.width])

	colour_params : List(U8) -> Math.ColourParams
	colour_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ grid_width: at(0), limit: at(1), n_word: at(2), scale: at(3), stride: at(4), width: at(5) }
	}

	reduce_params_bytes : Math.ReduceParams -> List(U8)
	reduce_params_bytes = |p| Cpu.word_bytes([p.len, p.mode, p.stride])

	reduce_params : List(U8) -> Math.ReduceParams
	reduce_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ len: at(0), mode: at(1), stride: at(2) }
	}
}

# The bytes of `f(i)` for `i` from 0 to `count - 1`, joined.
each : U64, (U32 -> List(U8)) -> List(U8)
each = |count, f| {
	var $out = []
	for i in 0.U64..<count {
		$out = $out.concat(f(i.to_u32_wrap()))
	}
	$out
}

# The `rgba8unorm` value of a channel.
unorm : F32 -> U8
unorm = |x| (x.max(0).min(1) * 255 + 0.5).to_u32_wrap().to_u8_wrap()

expect Cpu.words_of(Cpu.word_bytes([1, 0x01020304])) == [1, 0x01020304]

expect unorm(0) == 0 and unorm(1) == 255 and unorm(0.5) == 128 and unorm(2) == 255

expect {
	s = { done: 1, dze: -5, dzi: 0.5, dzr: -1, k: 3, n: 9 }
	Cpu.perturb_states(Cpu.perturb_bytes(s)) == [s]
}

expect {
	p = { bla: 9, chunk: 1, height: 2, limit: 3, off_x: -2.5, off_y: 8, orbit_len: 4, step_e: -100, step_m: 1.5, width: 7 }
	Cpu.perturb_params(Cpu.perturb_params_bytes(p)) == p
}

expect {
	p = { chunk: 1, ci: -0.5, cr: 0.25, height: 2, limit: 3, step: 0.125, width: 7 }
	Cpu.direct_params(Cpu.direct_params_bytes(p)) == p
}

# One turn of the perturbation kernel over the orbit 0, 1, 1, 1 from `dz = dzr` at index 1.
one_turn : F32 -> Math.PerturbState
one_turn = |dzr| {
	point = |re| Complex.from_parts({ re, im: 0, e: 0 })
	inputs = {
		orbit: Cpu.Buf.from_list([point(0), point(1), point(1), point(1)]),
		params: Cpu.Buf.from_list([{ bla: 0, chunk: 1, height: 1, limit: 100, off_x: 0, off_y: 0, orbit_len: 4, step_e: -100, step_m: 1, width: 1 }]),
		state: Cpu.Buf.from_list([{ done: 0, dze: 0, dzi: 0, dzr, k: 1, n: 0 }]),
		table: Cpu.Buf.from_list([]),
	}
	Math.perturb(0, inputs)
}

# `dz' = (2 + dz) dz` is -0.99 and `|1 + dz'|` is smaller: rebase onto `Z_0` (Zhuoran).
expect {
	got = one_turn(-0.9)
	full = Complex.from_parts({ re: got.dzr, im: got.dzi, e: got.dze }).to_f64().re
	got.k == 0 and got.n == 1 and got.done == 0 and (full - 0.01).abs() < 0.001
}

# A small `dz` stays on the orbit.
expect one_turn(0.001).k == 2

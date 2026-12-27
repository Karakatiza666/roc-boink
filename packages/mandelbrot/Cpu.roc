import floatexp.Complex
import Kernels
import Math
import Orbit
import Samples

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
		grids = || { layers: inputs.take_first(5), params: inputs.get(5) ?? [], words: inputs.get(6) ?? [] }
		first = inputs.get(0) ?? []
		second = inputs.get(1) ?? []
		third = inputs.get(2) ?? []
		fourth = inputs.get(3) ?? []
		fifth = inputs.get(4) ?? []
		if kernel.source == Kernels.direct.source {
			Cpu.direct(first, second, rounded.min(out_len // 16))
		} else if kernel.source == Kernels.perturb.source {
			Cpu.perturb_plain(first, second, third, fourth, fifth, rounded.min(out_len // 24))
		} else if kernel.source == Kernels.shallow.source {
			Cpu.shallow(first, second, third, rounded.min(out_len // 24))
		} else if kernel.source == Kernels.whole_direct.source {
			Cpu.whole_direct(first, rounded.min(out_len // 4))
		} else if kernel.source == Kernels.whole_perturb.source {
			Cpu.whole_perturb(first, second, third, fourth, rounded.min(out_len // 4))
		} else if kernel.source == Kernels.whole_shallow.source {
			Cpu.whole_shallow(first, second, rounded.min(out_len // 4))
		} else if kernel.source == Kernels.colour.source {
			Cpu.colour(grids(), rounded.min(out_len // 4))
		} else if kernel.source == Kernels.lay.source {
			Cpu.lay(grids(), rounded.min(out_len // 4))
		} else if kernel.source == Kernels.carry_direct.source {
			Cpu.carry_direct(first, second, third, rounded.min(out_len // 16))
		} else if kernel.source == Kernels.carry_perturb.source {
			Cpu.carry_perturb(first, second, third, rounded.min(out_len // 24))
		} else if kernel.source == Kernels.reduce.source {
			Cpu.reduce(first, second, rounded.min(out_len // 4))
		} else if kernel.source == Kernels.flat.source {
			Cpu.flat(first, second, rounded.min(out_len // 4))
		} else if kernel.source == Kernels.gather.source {
			Cpu.gather(first, second, third, rounded.min(out_len // 8))
		} else if kernel.source == Kernels.resolve.source {
			Cpu.resolve(first, [second, third, fourth, fifth], rounded.min(out_len // 4))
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
	perturb = |orbit, params, state, table, count| Cpu.perturb_plain(orbit, params, Orbit.plain(orbit), state, table, count)

	## `perturb` with the bytes of `Orbit.plain(orbit)` as well.
	perturb_plain : List(U8), List(U8), List(U8), List(U8), List(U8), U64 -> List(U8)
	perturb_plain = |orbit, params, plain, state, table, count| {
		inputs = {
			orbit: Cpu.Buf.from_list(orbit_points(orbit)),
			params: Cpu.Buf.from_list([perturb_params(params)]),
			plain: Cpu.Buf.from_list(plain_points(plain)),
			state: Cpu.Buf.from_list(perturb_states(state)),
			table: Cpu.Buf.from_list(bla_entries(table)),
		}
		each(count, |i| perturb_bytes(Math.perturb(i, inputs)))
	}

	## `Math.shallow`, over the bytes of `Orbit.plain`.
	shallow : List(U8), List(U8), List(U8), U64 -> List(U8)
	shallow = |params, plain, state, count| {
		inputs = {
			params: Cpu.Buf.from_list([perturb_params(params)]),
			plain: Cpu.Buf.from_list(plain_points(plain)),
			state: Cpu.Buf.from_list(perturb_states(state)),
		}
		each(count, |i| perturb_bytes(Math.shallow(i, inputs)))
	}

	## `Math.whole_direct`: a field word per pixel.
	whole_direct : List(U8), U64 -> List(U8)
	whole_direct = |params, count| {
		inputs = { params: Cpu.Buf.from_list([direct_params(params)]) }
		each(count, |i| word_bytes([Math.whole_direct(i, inputs)]))
	}

	## `Math.whole_perturb`, over the bytes of `Orbit.reference`, `Orbit.plain` and `Bla.table`.
	whole_perturb : List(U8), List(U8), List(U8), List(U8), U64 -> List(U8)
	whole_perturb = |orbit, params, plain, table, count| {
		inputs = {
			orbit: Cpu.Buf.from_list(orbit_points(orbit)),
			params: Cpu.Buf.from_list([perturb_params(params)]),
			plain: Cpu.Buf.from_list(plain_points(plain)),
			table: Cpu.Buf.from_list(bla_entries(table)),
		}
		each(count, |i| word_bytes([Math.whole_perturb(i, inputs)]))
	}

	## `Math.whole_shallow`, over the bytes of `Orbit.plain`.
	whole_shallow : List(U8), List(U8), U64 -> List(U8)
	whole_shallow = |params, plain, count| {
		inputs = { params: Cpu.Buf.from_list([perturb_params(params)]), plain: Cpu.Buf.from_list(plain_points(plain)) }
		each(count, |i| word_bytes([Math.whole_shallow(i, inputs)]))
	}

	## What `colour` and `lay` read: up to five layers of field words, the six places
	## (`Math.GridParams`; the ones left out show nothing) and the state words of the picture.
	Grids : { layers : List(List(U8)), params : List(U8), words : List(U8) }

	## `Math.colour`, each pixel as four `rgba8unorm` bytes.
	colour : Cpu.Grids, U64 -> List(U8)
	colour = |grids, count| {
		inputs = read(grids)
		each(
			count,
			|i| {
				c = Math.colour(i, inputs)
				[unorm(c.r), unorm(c.g), unorm(c.b), unorm(c.a)]
			},
		)
	}

	## `Math.lay`: a word per pixel.
	lay : Cpu.Grids, U64 -> List(U8)
	lay = |grids, count| {
		inputs = read(grids)
		each(count, |i| word_bytes([Math.lay(i, inputs)]))
	}

	## `Math.carry_direct`: the new state bytes. `words`: the layer.
	carry_direct : List(U8), List(U8), List(U8), U64 -> List(U8)
	carry_direct = |params, state, words, count| {
		inputs = { params: Cpu.Buf.from_list(places(params)), state: Cpu.Buf.from_list(direct_states(state)), words: Cpu.Buf.from_list(words_of(words)) }
		each(count, |i| direct_bytes(Math.carry_direct(i, inputs)))
	}

	## `Math.carry_perturb`: the new state bytes.
	carry_perturb : List(U8), List(U8), List(U8), U64 -> List(U8)
	carry_perturb = |params, state, words, count| {
		inputs = { params: Cpu.Buf.from_list(places(params)), state: Cpu.Buf.from_list(perturb_states(state)), words: Cpu.Buf.from_list(words_of(words)) }
		each(count, |i| perturb_bytes(Math.carry_perturb(i, inputs)))
	}

	## `Math.reduce`: a word per block of 16.
	reduce : List(U8), List(U8), U64 -> List(U8)
	reduce = |params, words, count| {
		inputs = { params: Cpu.Buf.from_list([reduce_params(params)]), words: Cpu.Buf.from_list(words_of(words)) }
		each(count, |i| word_bytes([Math.reduce(i, inputs)]))
	}

	## `Samples.flat`: the words of the first states.
	flat : List(U8), List(U8), U64 -> List(U8)
	flat = |params, words, count| {
		inputs = { params: Cpu.Buf.from_list([sample_params(params)]), words: Cpu.Buf.from_list(words_of(words)) }
		each(count, |i| word_bytes([Samples.flat(i, inputs)]))
	}

	## `Samples.gather`: the new sums, 8 bytes each.
	gather : List(U8), List(U8), List(U8), U64 -> List(U8)
	gather = |params, sum, words, count| {
		inputs = { params: Cpu.Buf.from_list([sample_params(params)]), sum: Cpu.Buf.from_list(sums(sum)), words: Cpu.Buf.from_list(words_of(words)) }
		each(
			count,
			|i| {
				s = Samples.gather(i, inputs)
				word_bytes([s.high, s.low])
			},
		)
	}

	## `Samples.resolve`, each pixel as four `rgba8unorm` bytes.
	resolve : List(U8), List(List(U8)), U64 -> List(U8)
	resolve = |params, strips, count| {
		strip = |i| Cpu.Buf.from_list(sums(strips.get(i) ?? []))
		inputs = { params: Cpu.Buf.from_list([sample_params(params)]), sum1: strip(0), sum2: strip(1), sum3: strip(2), sum4: strip(3) }
		each(
			count,
			|i| {
				c = Samples.resolve(i, inputs)
				[unorm(c.r), unorm(c.g), unorm(c.b), unorm(c.a)]
			},
		)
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

	## The points of `Orbit.plain`.
	plain_points : List(U8) -> List(Math.PlainPoint)
	plain_points = |bytes| {
		w = Cpu.words_of(bytes)
		var $out = []
		for i in 0.U64..<(w.len() // 2) {
			at = |k| F32.from_bits(w.get(i * 2 + k) ?? 0)
			$out = $out.append({ im: at(0), re: at(1) })
		}
		$out
	}

	direct_bytes : Math.DirectState -> List(U8)
	direct_bytes = |s| Cpu.word_bytes([s.done, s.n, s.zi.to_bits(), s.zr.to_bits()])

	perturb_bytes : Math.PerturbState -> List(U8)
	perturb_bytes = |s| Cpu.word_bytes([s.done, s.dze.to_u32_wrap(), s.dzi.to_bits(), s.dzr.to_bits(), s.k, s.n])

	direct_params_bytes : Math.DirectParams -> List(U8)
	direct_params_bytes = |p| Cpu.word_bytes([p.block, p.chunk, p.ci.to_bits(), p.cr.to_bits(), p.fresh, p.height, p.limit, p.off_x.to_bits(), p.off_y.to_bits(), p.step.to_bits(), p.width])

	direct_params : List(U8) -> Math.DirectParams
	direct_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ block: at(0), chunk: at(1), ci: F32.from_bits(at(2)), cr: F32.from_bits(at(3)), fresh: at(4), height: at(5), limit: at(6), off_x: F32.from_bits(at(7)), off_y: F32.from_bits(at(8)), step: F32.from_bits(at(9)), width: at(10) }
	}

	## The parameters of the perturbation kernels for nothing, with no table and no series: a
	## caller sets the view.
	perturb_view : Math.PerturbParams
	perturb_view = { bla: 0, block: 1, chunk: 1, fresh: 0, height: 0, limit: 0, off_x: 0, off_y: 0, orbit_len: 0, s1i: 0, s1r: 0, s2i: 0, s2r: 0, s3i: 0, s3r: 0, shrink: 0, skip: 0, step_e: 0, step_m: 0, width: 0 }

	perturb_params_bytes : Math.PerturbParams -> List(U8)
	perturb_params_bytes = |p| Cpu.word_bytes([p.bla, p.block, p.chunk, p.fresh, p.height, p.limit, p.off_x.to_bits(), p.off_y.to_bits(), p.orbit_len, p.s1i.to_bits(), p.s1r.to_bits(), p.s2i.to_bits(), p.s2r.to_bits(), p.s3i.to_bits(), p.s3r.to_bits(), p.shrink.to_bits(), p.skip, p.step_e.to_u32_wrap(), p.step_m.to_bits(), p.width])

	perturb_params : List(U8) -> Math.PerturbParams
	perturb_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		real = |k| F32.from_bits(at(k))
		{ bla: at(0), block: at(1), chunk: at(2), fresh: at(3), height: at(4), limit: at(5), off_x: real(6), off_y: real(7), orbit_len: at(8), s1i: real(9), s1r: real(10), s2i: real(11), s2r: real(12), s3i: real(13), s3r: real(14), shrink: real(15), skip: at(16), step_e: at(17).to_i32_wrap(), step_m: real(18), width: at(19) }
	}

	grid_params_bytes : Math.GridParams -> List(U8)
	grid_params_bytes = |p| Cpu.word_bytes([p.block, p.grid_height, p.grid_width, p.limit, p.look, p.n_word, p.ratio.to_bits(), p.reuse, p.shift_x.to_bits(), p.shift_y.to_bits(), p.stride, p.width])

	grid_params : List(U8) -> Math.GridParams
	grid_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ block: at(0), grid_height: at(1), grid_width: at(2), limit: at(3), look: at(4), n_word: at(5), ratio: F32.from_bits(at(6)), reuse: at(7), shift_x: F32.from_bits(at(8)), shift_y: F32.from_bits(at(9)), stride: at(10), width: at(11) }
	}

	## The place of a grid that is not there, on a surface `width` wide.
	no_grid : U32 -> Math.GridParams
	no_grid = |width| { block: 1, grid_height: 0, grid_width: 0, limit: 0, look: 0, n_word: 0, ratio: 0, reuse: 0, shift_x: 0, shift_y: 0, stride: 4, width }

	## The colours of the final states of a grid of `width` by `height` pixels, with the full
	## look or plain (`Math.GridParams.look`).
	picture : { full : Bool, height : U32, limit : U32, perturb : Bool, width : U32 }, List(U8) -> List(U8)
	picture = |p, state| {
		count = p.width.to_u64() * p.height.to_u64()
		params = { block: 1, grid_height: p.height, grid_width: p.width, limit: p.limit, look: if (p.full) 1 else 0, n_word: if (p.perturb) 5 else 1, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0, stride: if (p.perturb) 6 else 4, width: p.width }
		Cpu.colour({ layers: [], params: Cpu.grid_params_bytes(params), words: state }, count)
	}

	sample_params_bytes : Samples.Params -> List(U8)
	sample_params_bytes = |p| Cpu.word_bytes([p.count, p.height, p.limit, p.n_word, p.rows, p.stride, p.top, p.width])

	sample_params : List(U8) -> Samples.Params
	sample_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ count: at(0), height: at(1), limit: at(2), n_word: at(3), rows: at(4), stride: at(5), top: at(6), width: at(7) }
	}

	reduce_params_bytes : Math.ReduceParams -> List(U8)
	reduce_params_bytes = |p| Cpu.word_bytes([p.block, p.len, p.mode, p.stride, p.width])

	reduce_params : List(U8) -> Math.ReduceParams
	reduce_params = |bytes| {
		w = Cpu.words_of(bytes)
		at = |k| w.get(k) ?? 0
		{ block: at(0), len: at(1), mode: at(2), stride: at(3), width: at(4) }
	}
}

# A row of `width` pixels of the F32 kernel from `re = left` on the real axis, `step` apart,
# run to the end with this limit: the states.
row : { left : F32, limit : U32, step : F32, width : U32 } -> List(Math.DirectState)
row = |p| {
	params = { block: 1, chunk: p.limit, ci: 0, cr: p.left, fresh: 0, height: 1, limit: p.limit, off_x: p.width.to_f32() * 0.5 - 0.5, off_y: 0, step: p.step, width: p.width }
	Cpu.direct_states(Cpu.direct(Cpu.direct_params_bytes(params), List.repeat(0, p.width.to_u64() * 16), p.width.to_u64()))
}

# The field is continuous across the bands of the count: along the real axis right of the set,
# where the count falls through several whole numbers, neighbours differ by less than 1/20.
expect {
	states = row({ left: 0.6, limit: 100, step: 0.001, width: 1000 })
	var $worst = 0.U32
	var $last = states.first().map_ok(|s| s.n) ?? 0
	var $bands = []
	for s in states {
		$worst = $worst.max(if (s.n > $last) s.n - $last else $last - s.n)
		$last = s.n
		band = s.n.div_trunc_by(65536)
		if !$bands.contains(band) {
			$bands = $bands.append(band)
		}
	}
	states.all(|s| s.done == 1) and $bands.len() >= 3 and $worst < 3277
}

# The same view at two limits has the same colours where the lower one is enough, and the states
# of the higher limit, coloured for the lower one, are the picture of the lower one.
expect {
	low = row({ left: 0.2, limit: 20, step: 0.01, width: 64 })
	high = row({ left: 0.2, limit: 200, step: 0.01, width: 64 })
	colours = |limit, states| Cpu.picture({ full: Bool.False, height: 1, limit, perturb: Bool.False, width: 64 }, states.fold([], |out, s| out.concat(Cpu.direct_bytes(s))))
	a = colours(20, low)
	b = colours(200, high)
	var $same = 0.U64
	var $compared = 0.U64
	var $i = 0.U64
	for s in low {
		if s.done == 1 {
			$compared = $compared + 1
			if a.sublist({ start: $i * 4, len: 4 }) == b.sublist({ start: $i * 4, len: 4 }) {
				$same = $same + 1
			}
		}
		$i = $i + 1
	}
	$compared > 16 and $compared < 64 and $same == $compared and colours(20, high) == a
}

# `Math.look` of surface pixel `index` over a grid of 3 by 3 finished pixels with these counts
# (0: unfinished; `Math.inside`: in the set), in the full look.
look_at : { block : U32, look : U32, ratio : F32, shift : F32, width : U32 }, List(U32), U32 -> Math.Shown
look_at = |p, counts, index| {
	place = { block: p.block, grid_height: 3, grid_width: 3, limit: 1000, look: p.look, n_word: 1, ratio: p.ratio, reuse: 0, shift_x: p.shift, shift_y: p.shift, stride: 4, width: p.width }
	words = counts.fold(
		[],
		|out, n| out.append(if (n == 0) 0 else if (n == Math.inside) 2 else 1).append(if (n == Math.inside) 0 else n * 65536).append(0).append(0),
	)
	Math.look(index, read({ layers: [], params: Cpu.grid_params_bytes(place), words: Cpu.word_bytes(words) }), p.look == 1)
}

one_to_one : { block : U32, look : U32, ratio : F32, shift : F32, width : U32 }
one_to_one = { block: 1, look: 1, ratio: 1, shift: 0, width: 3 }

# The slope is that of the four neighbours, right and down, over a pixel.
expect look_at(one_to_one, [20, 21, 22, 30, 32, 36, 40, 43, 45], 4) == { around: { cx: 3, cy: 11, steep: (137.0.F32).sqrt() }, word: 32 * 65536 }

# A neighbour that is inside the set or unfinished counts as the pixel, and so does one that
# the grid does not have.
expect {
	got = look_at(one_to_one, [20, Math.inside, 22, 0, 32, 36, 40, 43, 45], 4)
	corner = look_at(one_to_one, [20, 21, 22, 30, 32, 36, 40, 43, 45], 0)
	got.around == { cx: 2, cy: 5.5, steep: (137.0.F32).sqrt() } and corner.around == { cx: 0.5, cy: 5, steep: (101.0.F32).sqrt() }
}

# A grid stretched by 2: the slope is over a pixel of the surface, and between grid pixels the
# word is between theirs.
expect {
	stretched = { ..one_to_one, ratio: 0.5, width: 5 }
	counts = [20, 24, 28, 22, 26, 30, 24, 28, 32]
	# Surface pixel (1, 1) is the grid place (0.5, 0.5), (2, 2) the pixel (1, 1).
	mid = look_at(stretched, counts, 6)
	on = look_at(stretched, counts, 12)
	mid.word == 23 * 65536 and on.word == 26 * 65536 and on.around.cx == 2 and on.around.cy == 1
}

# No count between pixels that are 16 or more apart, or with one unfinished, or in the plain look.
expect {
	stretched = { ..one_to_one, ratio: 0.5, width: 5 }
	at = |p, counts| look_at(p, counts, 1).word
	close = [20, 24, 0, 22, 26, 0, 0, 0, 0]
	at(stretched, close) == 22 * 65536
		and at(stretched, [20, 80, 0, 22, 26, 0, 0, 0, 0]) == 80 * 65536
		and at(stretched, [20, 24, 0, 0, 26, 0, 0, 0, 0]) == 24 * 65536
		and at({ ..stretched, look: 0 }, close) == 24 * 65536
}

# Each of the four corners has to be finished, also where the counts are so low that an
# unfinished one is within 16 of the others.
expect {
	stretched = { ..one_to_one, ratio: 0.5, width: 5 }
	at = |counts| look_at(stretched, counts, 6).word
	at([4, 6, 0, 6, 8, 0, 0, 0, 0]) == 6 * 65536
		and at([0, 6, 0, 6, 8, 0, 0, 0, 0]) == 8 * 65536
		and at([4, 0, 0, 6, 8, 0, 0, 0, 0]) == 8 * 65536
		and at([4, 6, 0, 0, 8, 0, 0, 0, 0]) == 8 * 65536
		and look_at(stretched, [4, 8, 0, 6, 0, 0, 0, 0, 0], 1).word == 8 * 65536
}

# A pixel that shows the first one of its block takes its slope from the blocks about it, over
# the pixels of a block.
expect {
	got = look_at({ ..one_to_one, block: 2 }, [20, 0, 26, 0, 0, 0, 28, 0, 30], 4)
	first = look_at({ ..one_to_one, block: 2 }, [20, 0, 26, 0, 0, 0, 28, 0, 30], 1)
	got == first and first.word == 20 * 65536 and first.around == { cx: 1.5, cy: 2, steep: 5 }
}

# The places of the grids of a kernel: those of the bytes, then grids that show nothing, six
# in all.
places : List(U8) -> List(Math.GridParams)
places = |bytes| {
	first = Cpu.grid_params(bytes.take_first(48))
	[0, 1, 2, 3, 4, 5].map(
		|i| {
			part = bytes.sublist({ start: i * 48, len: 48 })
			if (part.len() == 48) Cpu.grid_params(part) else Cpu.no_grid(first.width)
		},
	)
}

# What `Math.look` reads.
read : Cpu.Grids -> { layer1 : Cpu.Buf(U32), layer2 : Cpu.Buf(U32), layer3 : Cpu.Buf(U32), layer4 : Cpu.Buf(U32), layer5 : Cpu.Buf(U32), params : Cpu.Buf(Math.GridParams), words : Cpu.Buf(U32) }
read = |grids| {
	layer = |i| Cpu.Buf.from_list(Cpu.words_of(grids.layers.get(i) ?? []))
	{
		layer1: layer(0),
		layer2: layer(1),
		layer3: layer(2),
		layer4: layer(3),
		layer5: layer(4),
		params: Cpu.Buf.from_list(places(grids.params)),
		words: Cpu.Buf.from_list(Cpu.words_of(grids.words)),
	}
}

# The sums of `gather`.
sums : List(U8) -> List(Samples.Sum)
sums = |bytes| {
	w = Cpu.words_of(bytes)
	var $out = []
	for i in 0.U64..<(w.len() // 2) {
		$out = $out.append({ high: w.get(i * 2) ?? 0, low: w.get(i * 2 + 1) ?? 0 })
	}
	$out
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
	p = { bla: 9, block: 4, chunk: 1, fresh: 1, height: 2, limit: 3, off_x: -2.5, off_y: 8, orbit_len: 4, s1i: 1, s1r: 2, s2i: 3, s2r: 4, s3i: 5, s3r: 6, shrink: 0.5, skip: 11, step_e: -100, step_m: 1.5, width: 7 }
	Cpu.perturb_params(Cpu.perturb_params_bytes(p)) == p
}

expect {
	p = { block: 4, chunk: 1, ci: -0.5, cr: 0.25, fresh: 1, height: 2, limit: 3, off_x: 1.5, off_y: -7, step: 0.125, width: 7 }
	Cpu.direct_params(Cpu.direct_params_bytes(p)) == p
}

expect {
	p = { block: 4, grid_height: 9, grid_width: 8, limit: 3, look: 1, n_word: 5, ratio: 0.5, reuse: 2, shift_x: -1.5, shift_y: 2, stride: 6, width: 7 }
	Cpu.grid_params(Cpu.grid_params_bytes(p)) == p
}

expect {
	p = { block: 4, len: 1, mode: 2, stride: 3, width: 7 }
	Cpu.reduce_params(Cpu.reduce_params_bytes(p)) == p
}

expect {
	p = { count: 3, height: 9, limit: 300, n_word: 5, rows: 2, stride: 6, top: 4, width: 7 }
	Cpu.sample_params(Cpu.sample_params_bytes(p)) == p
}

# The `done` and the count that `flat` gives the pixels of rows 1 and 2 of a grid of 4 by 4 states
# of the F32 kernel with these counts (`Math.inside`: in the set).
flat_states : List(U32) -> List((U32, U32))
flat_states = |counts| {
	words = counts.fold([], |out, n| out.concat(if (n == Math.inside) [2, 90, 0, 0] else [1, n, 0, 0]))
	params = { count: 0, height: 4, limit: 90, n_word: 1, rows: 2, stride: 4, top: 1, width: 4 }
	Cpu.direct_states(Cpu.flat(Cpu.sample_params_bytes(params), Cpu.word_bytes(words), 40)).map(|s| (s.done, s.n))
}

# A pixel among counts within a quarter of an iteration is finished; one with a neighbour further off
# is not, also at a corner. The words past the part are 0.
expect {
	quiet = List.repeat(70000, 16)
	but = |at, n| flat_states(quiet.set(at, n) ?? [])
	start = (0, 0)
	same = (1, 70000)
	flat_states(quiet) == List.repeat(same, 8).concat([start, start])
		and but(15, 70000 + 16384) == flat_states(quiet)
		and but(15, 70000 + 16385) == [same, same, same, same, same, same, start, start, start, start]
		and but(5, Math.inside) == [start, start, start, same, start, start, start, same, start, start]
}

# In the set among pixels in the set.
expect flat_states(List.repeat(Math.inside, 16)).take_first(8) == List.repeat((3, 90), 8)

# The sum of a strip from the states of a picture is its light, with the slope of `colour`: after one
# sample the surface shows the picture.
expect {
	counts = [20, 21, 22, 30, 32, 36, 40, 43, 45, Math.inside, 50, 52]
	words = Cpu.word_bytes(counts.fold([], |out, n| out.concat(if (n == Math.inside) [2, 1000, 0, 0] else [1, n * 65536, 0, 0])))
	params = { count: 0, height: 4, limit: 1000, n_word: 1, rows: 1, stride: 4, top: 0, width: 3 }
	strips = [0.U32, 1, 2, 3].map(|top| Cpu.gather(Cpu.sample_params_bytes({ ..params, top }), [], words, 3))
	shown = Cpu.resolve(Cpu.sample_params_bytes({ ..params, count: 1 }), strips, 12)
	want = Cpu.picture({ full: Bool.True, height: 4, limit: 1000, perturb: Bool.False, width: 3 }, words)
	shown.map2(want, |a, b| (a.to_i64() - b.to_i64()).abs()).all(|d| d <= 1)
}

# A kept grid of 4 by 2 states, seen from a grid of the same size with this place.
carried_states : { limit : U32, ratio : F32, reuse : U32, shift_x : F32, shift_y : F32 }, List(Math.PerturbState) -> List(Math.PerturbState)
carried_states = |at, old| given_states(at, old, Cpu.no_grid(4), [0])

# The same with a layer of field words at `level`.
given_states : { limit : U32, ratio : F32, reuse : U32, shift_x : F32, shift_y : F32 }, List(Math.PerturbState), Math.GridParams, List(U32) -> List(Math.PerturbState)
given_states = |at, old, level, words| {
	inputs = {
		params: Cpu.Buf.from_list([{ block: 1, grid_height: 2, grid_width: 4, limit: at.limit, look: 0, n_word: 5, ratio: at.ratio, reuse: at.reuse, shift_x: at.shift_x, shift_y: at.shift_y, stride: 6, width: 4 }, level]),
		state: Cpu.Buf.from_list(old),
		words: Cpu.Buf.from_list(words),
	}
	[0, 1, 2, 3, 4, 5, 6, 7].map(|i| Math.carry_perturb(i, inputs))
}

# States that differ in every pixel: `done` in turn, 10 iterations and more.
kept_states : List(Math.PerturbState)
kept_states = [0, 1, 2, 3, 4, 5, 6, 7].map(|i| { done: i.rem_by(3), dze: -9, dzi: 0.5, dzr: i.to_f32(), k: i + 1, n: 10 + i })

fresh_state : Math.PerturbState
fresh_state = { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }

# A pan by one pixel keeps the states of the other pixels, and starts the uncovered ones.
expect {
	moved = carried_states({ limit: 5, ratio: 1, reuse: 2, shift_x: 1, shift_y: 0 }, kept_states)
	at = |i| kept_states.get(i) ?? fresh_state
	moved == [at(1), at(2), at(3), fresh_state, at(5), at(6), at(7), fresh_state]
}

# A zoom in by 2 keeps every second pixel; a pixel between two points takes no state.
expect {
	zoomed = carried_states({ limit: 5, ratio: 0.5, reuse: 2, shift_x: 1, shift_y: 0 }, kept_states)
	at = |i| kept_states.get(i) ?? fresh_state
	zoomed == [at(1), fresh_state, at(2), fresh_state, fresh_state, fresh_state, fresh_state, fresh_state]
}

# A higher limit goes on from a pixel that reached the old one, not from one that left the disk.
expect carried_states({ limit: 100, ratio: 1, reuse: 2, shift_x: 0, shift_y: 0 }, kept_states).map(|s| s.done) == [0, 1, 0, 0, 1, 0, 0, 1]

# Another reference: only the outcomes stay, and a pixel inside the set cannot go on later.
expect {
	other = carried_states({ limit: 5, ratio: 1, reuse: 1, shift_x: 0, shift_y: 0 }, kept_states)
	later = carried_states({ limit: 100, ratio: 1, reuse: 2, shift_x: 0, shift_y: 0 }, other)
	other.map(|s| s.done) == [0, 1, 3, 0, 1, 3, 0, 1] and other.first() == Ok(fresh_state) and later.get(2) == Ok(fresh_state) and later.get(1).map_ok(|s| s.n) == Ok(11)
}

# A layer of 4 by 2 words, one pixel to the right: the pixels that the states leave unfinished
# take its outcomes, also in place of a state on its way; inside the set only where the layer has
# the limit (`reuse` 1). A finished pixel keeps its own.
expect {
	level = { ..Cpu.no_grid(4), grid_height: 2, grid_width: 4, limit: 5, ratio: 1, reuse: 1, shift_x: 1, stride: 1 }
	words = [70000, 80000, 0, Math.inside, 90000, Math.inside, 0, 100000]
	at = { limit: 5, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0 }
	brief = |states| states.map(|s| (s.done, s.n))
	trusted = brief(given_states(at, kept_states, level, words))
	lower = brief(given_states(at, kept_states, { ..level, reuse: 0 }, words))
	over = brief(given_states({ ..at, reuse: 2 }, kept_states, level, words))
	trusted == [(1, 80000), (0, 0), (3, 5), (0, 0), (3, 5), (0, 0), (1, 100000), (0, 0)]
		and lower == [(1, 80000), (0, 0), (0, 0), (0, 0), (0, 0), (0, 0), (1, 100000), (0, 0)]
		and over == [(1, 80000), (1, 11), (2, 12), (0, 13), (1, 14), (2, 15), (1, 100000), (1, 17)]
}

# A layer that is stretched by 2 gives only the pixels on its points.
expect {
	level = { ..Cpu.no_grid(4), grid_height: 1, grid_width: 2, limit: 5, ratio: 0.5, reuse: 1, stride: 1 }
	given_states({ limit: 5, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0 }, kept_states, level, [70000, 80000]).map(|s| s.n) == [70000, 0, 80000, 0, 0, 0, 0, 0]
}

# No reuse: every pixel starts.
expect carried_states({ limit: 5, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0 }, kept_states).all(|s| s == fresh_state)

# What a pixel shows: its state, the first pixel of its block, the layer under it, nothing.
expect {
	place = { block: 2, grid_height: 2, grid_width: 4, limit: 50, look: 0, n_word: 1, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0, stride: 4, width: 4 }
	words = [1, 7, 0, 0, 0, 3, 0, 0, 2, 50, 0, 0, 1, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
	under = |p| { ..p, block: 1, stride: 1 }
	shows = |p| Cpu.words_of(Cpu.lay({ layers: [Cpu.word_bytes([0, 0, 0, 0, 0, 4, 0, 0])], params: Cpu.grid_params_bytes(p).concat(Cpu.grid_params_bytes(under(p))), words: Cpu.word_bytes(words) }, 8))
	shows(place) == [7, 7, Math.inside, 9, 7, 7, Math.inside, Math.inside]
		and shows({ ..place, block: 1 }) == [7, 0, Math.inside, 9, 0, 4, 0, 0]
		and shows({ ..place, block: 1, shift_x: 2 }) == [Math.inside, 9, 0, 0, 0, 0, 0, 0]
		and shows({ ..place, block: 1, ratio: 0.5, shift_x: 0 }) == [7, 0, 0, Math.inside, 0, 4, 4, 0]
}

# Six grids: each pixel is of the first one that has something there, at the place of that grid.
expect {
	picture = { block: 1, grid_height: 1, grid_width: 8, limit: 50, look: 0, n_word: 5, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0, stride: 6, width: 8 }
	# Layer `i` is a grid of `i + 1` words, one pixel for 2 of the surface in the fourth.
	layer = |i| { ..picture, grid_width: i + 1, n_word: 0, ratio: if (i == 4) 0.5 else 1, stride: 1 }
	bytes = [1, 2, 3, 4, 5].fold(Cpu.grid_params_bytes(picture), |out, i| out.concat(Cpu.grid_params_bytes(layer(i))))
	words = [1, 0, 0, 0, 0, 10].concat(List.repeat(0, 42))
	layers = [[21, 22], [31, 32, 33], [0, 0, 0, 44], [51, 52, 53, 54, 55], [61, 62, 63, 64, 65, 66]].map(Cpu.word_bytes)
	Cpu.words_of(Cpu.lay({ layers, params: bytes, words: Cpu.word_bytes(words) }, 8)) == [10, 22, 33, 44, 53, 54, 54, 55]
}

# One turn of the perturbation kernel over the orbit 0, 1, 1, 1 from `dz = dzr` at index 1.
one_turn : F32 -> Math.PerturbState
one_turn = |dzr| {
	point = |re| Complex.from_parts({ re, im: 0, e: 0 })
	inputs = {
		orbit: Cpu.Buf.from_list([point(0), point(1), point(1), point(1)]),
		params: Cpu.Buf.from_list([{ ..Cpu.perturb_view, bla: 0, block: 1, chunk: 1, height: 1, limit: 100, off_x: 0, off_y: 0, orbit_len: 4, step_e: -100, step_m: 1, width: 1 }]),
		plain: Cpu.Buf.from_list([{ im: 0, re: 0 }, { im: 0, re: 1 }, { im: 0, re: 1 }, { im: 0, re: 1 }]),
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

# The same below F32: over the orbit 0, 2^-60, 2^-120, `dz = dzr * 2^-60` at index 1.
one_small_turn : F32 -> Math.PerturbState
one_small_turn = |dzr| {
	point = |re, e| Complex.from_parts({ re, im: 0, e })
	inputs = {
		orbit: Cpu.Buf.from_list([point(0, 0), point(1, -60), point(1, -120), point(1, -120)]),
		params: Cpu.Buf.from_list([{ ..Cpu.perturb_view, bla: 0, block: 1, chunk: 1, height: 1, limit: 100, off_x: 0, off_y: 0, orbit_len: 4, step_e: -300, step_m: 1, width: 1 }]),
		plain: Cpu.Buf.from_list([]),
		state: Cpu.Buf.from_list([{ done: 0, dze: -60, dzi: 0, dzr, k: 1, n: 0 }]),
		table: Cpu.Buf.from_list([]),
	}
	Math.perturb(0, inputs)
}

# `dz' = -0.99 * 2^-120` and `|Z + dz'|` is smaller: rebase. With `dz' = 0.21 * 2^-120` it is not.
expect {
	got = one_small_turn(-0.9)
	full = Complex.from_parts({ re: got.dzr, im: got.dzi, e: got.dze + 120 }).to_f64().re
	got.k == 0 and got.n == 1 and got.done == 0 and (full - 0.01).abs() < 0.001 and one_small_turn(0.1).k == 2
}

# The main cardioid and the disk of period 2: their centers are in, what is out stays out, and a
# margin is left at their edges.
expect [(0.0, 0.0), (-0.5, 0.0), (-1.0, 0.0), (-0.12, 0.6), (-1.0, 0.2)].all(|(x, y)| Math.interior(x, y))

expect ![(0.25, 0.0), (0.3, 0.0), (-0.75, 0.0), (-2.0, 0.0), (-1.3, 0.0), (0.0, 0.7), (-0.1226, 0.7449)].any(|(x, y)| Math.interior(x, y))

# A pixel of the disk of period 3 is neither, but its `z` comes back long before a limit of
# 100000: it is proved inside in one dispatch, and so is no pixel outside.
pixel : F32, F32, U32 -> Math.DirectState
pixel = |re, im, chunk| {
	params = { block: 1, chunk, ci: im, cr: re, fresh: 1, height: 1, limit: 100000, off_x: 0, off_y: 0, step: 0, width: 1 }
	Math.direct(0, { params: Cpu.Buf.from_list([params]), state: Cpu.Buf.from_list([{ done: 0, n: 0, zi: 0, zr: 0 }]) })
}

expect pixel(-0.1226, 0.7449, 2000) == { done: 2, n: Math.inside, zi: 0, zr: 0 }

expect pixel(0.3, 0.6, 2000).done == 1

# Well inside the cardioid: proven on the first turn.
expect pixel(-0.5, 0.1, 1) == { done: 2, n: Math.inside, zi: 0, zr: 0 }

# A proven pixel stays as it is at any higher limit; one that only reached the limit goes on.
expect {
	params = { block: 1, grid_height: 1, grid_width: 1, limit: 4000000000, look: 0, n_word: 1, ratio: 1, reuse: 2, shift_x: 0, shift_y: 0, stride: 4, width: 1 }
	Math.carried(2, Math.inside, params) == 2 and Math.carried(2, 300, params) == 0
}

# `shallow` takes its `c` from the second point of the orbit.
shallow_pixel : F32 -> Math.PerturbState
shallow_pixel = |re| {
	inputs = {
		params: Cpu.Buf.from_list([{ ..Cpu.perturb_view, bla: 0, block: 1, chunk: 1, height: 1, limit: 100, off_x: 0, off_y: 0, orbit_len: 2, step_e: -20, step_m: 1, width: 1 }]),
		plain: Cpu.Buf.from_list([{ im: 0, re: 0 }, { im: 0, re }]),
		state: Cpu.Buf.from_list([{ done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }]),
	}
	Math.shallow(0, inputs)
}

expect shallow_pixel(-1.0).n == Math.inside and shallow_pixel(0.3).n == 1

# The count of the words that are 1 (`mode` 2), and of those that are 0.
expect {
	sum = |mode| {
		params = { block: 1, len: 6, mode, stride: 1, width: 6 }
		Math.reduce(0, { params: Cpu.Buf.from_list([params]), words: Cpu.Buf.from_list([0, 1, 2, 1, 3, 1]) })
	}
	(sum(0), sum(1), sum(2)) == (1, 8, 3)
}

import floatexp.FloatExp
import Cpu
import Kernels
import Math
import Orbit

## The render loop, generic over a GPU handle: `core.Gpu` on a device, or any value with the
## same methods (the CPU fake of the tests). It draws a coarse grid first, then the full
## grid; each pass runs the step kernel for `chunk` iterations of every pixel, writes the
## colours into the surface, presents, and counts the unfinished pixels with `Math.reduce`.
Render :: [].{

	## `method`: `Direct` iterates in F32, `Perturb` uses the reference orbit, `Auto` takes
	## `Perturb` when a pixel is smaller than `2^-16`. `chunk`: iterations of a pixel in one
	## pass (a pass must not run long enough to reset the GPU). `coarse`: the first grid has
	## one pixel for a `coarse` by `coarse` block (1: no coarse grid).
	Options : { chunk : U32, coarse : U32, method : [Auto, Direct, Perturb] }

	options : Render.Options
	options = { chunk: 200, coarse: 4, method: Auto }

	## A surface and its size in device pixels.
	Target(sf) : { height : U32, surface : sf, width : U32 }

	## The most pixels of a surface: one dispatch of 65535 workgroups of 64.
	max_pixels : U32
	max_pixels = 65535 * 64

	## The methods a GPU handle needs, as `core.Gpu` has them. `b` is the buffer type, `p`
	## the pipeline type, `sf` the surface, `t` a texture (unused).
	g.Compute(p, b, sf, t, e) :
		where [
			g.upload! : g, { usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst]), owner : [Task, App, Surface(sf)] }, List(U8) => Try(b, [Canceled, Invalid(Str), ..e]),
			g.buffer! : g, { size : U64, usage : List([Storage, Uniform, Vertex, Index, CopySrc, CopyDst]), owner : [Task, App, Surface(sf)] } => Try(b, [Canceled, Invalid(Str), ..e]),
			g.pipeline! : g, Kernels.Kernel => Try(p, [Canceled, Invalid(Str), ..e]),
			g.dispatch! : g, p, List([Buf(b), Tex(t), Surf(sf)]), U32 => Try({}, [Canceled, Invalid(Str), ..e]),
			g.read! : g, b, U64, U64 => Try(List(U8), [Canceled, Invalid(Str), ..e]),
			g.frame! : g, sf => Try({}, [Canceled, Invalid(Str), ..e]),
		]

	## Draw `view` into the target, with the orbit bytes of `Orbit.reference(view)` (empty
	## for `Direct`); presents after each pass. `passes`: the number of step dispatches;
	## `state`: the buffer of the final states of the full grid (one, or none for an empty
	## target). Buffers belong to the calling task.
	render! : g, Render.Target(sf), Orbit.View, List(U8), Render.Options => Try({ passes : U64, state : List(b) }, [Canceled, Invalid(Str), ..e])
		where [g.Compute(p, b, sf, t, e)]
	render! = |gpu, target, view, orbit, opts| {
		pixels = target.width.to_u64() * target.height.to_u64()
		if pixels == 0 {
			return Ok({ passes: 0, state: [] })
		}
		if pixels > max_u64 {
			return Err(Invalid("mandelbrot: a surface of more than ${Render.max_pixels.to_str()} pixels"))
		}
		perturb = match opts.method {
			Direct => Bool.False
			Perturb => Bool.True
			Auto => view.scale.e < -16
		}
		kernels = {
			step: gpu.pipeline!(if (perturb) Kernels.perturb else Kernels.direct)?,
			colour: gpu.pipeline!(Kernels.colour)?,
			reduce: gpu.pipeline!(Kernels.reduce)?,
		}
		orbit_buffer =
			if perturb {
				Some(gpu.upload!({ usage: [Storage], owner: Task }, orbit)?)
			} else {
				None
			}
		scales = if (opts.coarse > 1) [opts.coarse, 1] else [1]
		var $passes = 0
		var $final = []
		for scale in scales {
			width = (target.width + scale - 1).div_trunc_by(scale)
			height = (target.height + scale - 1).div_trunc_by(scale)
			count = width * height
			stride = if (perturb) 6 else 4
			size = count.to_u64() * stride.to_u64() * 4
			var $now = gpu.buffer!({ size, usage: [Storage, CopySrc], owner: Task })?
			var $next = gpu.buffer!({ size, usage: [Storage, CopySrc], owner: Task })?
			step_bytes =
				if perturb {
					Cpu.perturb_params_bytes({
						chunk: opts.chunk,
						height,
						limit: view.limit,
						orbit_len: (orbit.len() // 12).to_u32_wrap(),
						step_e: view.scale.e,
						step_m: view.scale.m * scale.to_f32(),
						width,
					})
				} else {
					Cpu.direct_params_bytes({
						chunk: opts.chunk,
						ci: view.center_im.to_f64().to_f32_wrap(),
						cr: view.center_re.to_f64().to_f32_wrap(),
						height,
						limit: view.limit,
						step: view.scale.to_f64().to_f32_wrap() * scale.to_f32(),
						width,
					})
				}
			step_params = gpu.upload!({ usage: [Storage], owner: Task }, step_bytes)?
			colour_params = gpu.upload!(
				{ usage: [Storage], owner: Task },
				Cpu.colour_params_bytes({ grid_width: width, limit: view.limit, n_word: if (perturb) 5 else 1, scale, stride, width: target.width }),
			)?
			# The levels of the count: blocks of 16 until one word.
			var $levels = []
			var $len = count
			var $word_stride = stride
			var $mode = 0
			while $mode == 0 or $len > 1 {
				sums = ($len + 15).div_trunc_by(16)
				params = gpu.upload!({ usage: [Storage], owner: Task }, Cpu.reduce_params_bytes({ len: $len, mode: $mode, stride: $word_stride }))?
				out = gpu.buffer!({ size: sums.to_u64() * 4, usage: [Storage, CopySrc], owner: Task })?
				$levels = $levels.append({ out, params, sums })
				$len = sums
				$word_stride = 1
				$mode = 1
			}
			# A pixel is done after `limit` iterations, so the passes are bounded.
			max_passes = view.limit.div_trunc_by(opts.chunk.max(1)) + 2
			var $pass = 0
			while $pass < max_passes {
				binds =
					match orbit_buffer {
						Some(o) => [Buf(o), Buf(step_params), Buf($now), Buf($next)]
						None => [Buf(step_params), Buf($now), Buf($next)]
					}
				gpu.dispatch!(kernels.step, binds, count)?
				previous = $now
				$now = $next
				$next = previous
				$passes = $passes + 1
				$pass = $pass + 1
				gpu.dispatch!(kernels.colour, [Buf(colour_params), Buf($now), Surf(target.surface)], target.width * target.height)?
				gpu.frame!(target.surface)?
				var $words = $now
				for level in $levels {
					gpu.dispatch!(kernels.reduce, [Buf(level.params), Buf($words), Buf(level.out)], level.sums)?
					$words = level.out
				}
				left = gpu.read!($words, 0, 4)?
				if Cpu.words_of(left) == [0] {
					break
				}
			}
			$final = [$now]
		}
		Ok({ passes: $passes, state: $final })
	}
}

max_u64 : U64
max_u64 = Render.max_pixels.to_u64()

# The view math that `render!` uses.
expect FloatExp.from_f64(0.00001).e < -16 and FloatExp.from_f64(0.001).e >= -16

expect Math.below({ m: 1, e: 0 }, { m: 1, e: 1 }) and Math.below(FloatExp.zero, FloatExp.from_f32(1)) and !Math.below(FloatExp.from_f32(1), FloatExp.zero)

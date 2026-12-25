# The kernel generator of packages/mandelbrot (scripts/mandelbrot-kernels.sh), built with the
# reify compiler: it translates each kernel function of `mandelbrot.Math` and `mandelbrot.Samples` and prints its WGSL.
app [main!] { fe: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst", mandelbrot: "../../packages/mandelbrot/main.roc", wgsl: "../../packages/wgsl/main.roc" }

import wgsl.Wgsl
import mandelbrot.Math
import mandelbrot.Samples
import mandelbrot.Lines
import fe.Complex

direct : Wgsl.Id, { params : Wgsl.Buffer(Math.DirectParams), state : Wgsl.Buffer(Math.DirectState) } -> Math.DirectState
direct = |id, inputs| Math.direct(id.index, inputs)

perturb : Wgsl.Id, { orbit : Wgsl.Buffer(Complex), params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), state : Wgsl.Buffer(Math.PerturbState), table : Wgsl.Buffer(Math.BlaEntry) } -> Math.PerturbState
perturb = |id, inputs| Math.perturb(id.index, inputs)

shallow : Wgsl.Id, { params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), state : Wgsl.Buffer(Math.PerturbState) } -> Math.PerturbState
shallow = |id, inputs| Math.shallow(id.index, inputs)

Grid : { layer1 : Wgsl.Buffer(U32), layer2 : Wgsl.Buffer(U32), layer3 : Wgsl.Buffer(U32), layer4 : Wgsl.Buffer(U32), layer5 : Wgsl.Buffer(U32), params : Wgsl.Buffer(Math.GridParams), words : Wgsl.Buffer(U32) }

colour : Wgsl.Id, Grid -> Wgsl.Rgba
colour = |id, inputs| {
	c = Math.colour(id.index, inputs)
	Wgsl.Rgba.({ r: c.r, g: c.g, b: c.b, a: c.a })
}

lay : Wgsl.Id, Grid -> U32
lay = |id, inputs| Math.lay(id.index, inputs)

carry_direct : Wgsl.Id, { params : Wgsl.Buffer(Math.GridParams), state : Wgsl.Buffer(Math.DirectState), words : Wgsl.Buffer(U32) } -> Math.DirectState
carry_direct = |id, inputs| Math.carry_direct(id.index, inputs)

carry_perturb : Wgsl.Id, { params : Wgsl.Buffer(Math.GridParams), state : Wgsl.Buffer(Math.PerturbState), words : Wgsl.Buffer(U32) } -> Math.PerturbState
carry_perturb = |id, inputs| Math.carry_perturb(id.index, inputs)

reduce : Wgsl.Id, { params : Wgsl.Buffer(Math.ReduceParams), words : Wgsl.Buffer(U32) } -> U32
reduce = |id, inputs| Math.reduce(id.index, inputs)

flat : Wgsl.Id, { params : Wgsl.Buffer(Samples.Params), words : Wgsl.Buffer(U32) } -> U32
flat = |id, inputs| Samples.flat(id.index, inputs)

gather : Wgsl.Id, { params : Wgsl.Buffer(Samples.Params), sum : Wgsl.Buffer(Samples.Sum), words : Wgsl.Buffer(U32) } -> Samples.Sum
gather = |id, inputs| Samples.gather(id.index, inputs)

resolve : Wgsl.Id, { params : Wgsl.Buffer(Samples.Params), sum1 : Wgsl.Buffer(Samples.Sum), sum2 : Wgsl.Buffer(Samples.Sum), sum3 : Wgsl.Buffer(Samples.Sum), sum4 : Wgsl.Buffer(Samples.Sum) } -> Wgsl.Rgba
resolve = |id, inputs| {
	c = Samples.resolve(id.index, inputs)
	Wgsl.Rgba.({ r: c.r, g: c.g, b: c.b, a: c.a })
}

direct_lines : Wgsl.Id, { cells : Wgsl.Buffer(U32), params : Wgsl.Buffer(Math.DirectParams), state : Wgsl.Buffer(Math.DirectState) } -> Math.DirectState
direct_lines = |id, inputs| Lines.direct(id.index, inputs)

shallow_lines : Wgsl.Id, { cells : Wgsl.Buffer(U32), params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), state : Wgsl.Buffer(Math.PerturbState) } -> Math.PerturbState
shallow_lines = |id, inputs| Lines.shallow(id.index, inputs)

perturb_lines : Wgsl.Id, { cells : Wgsl.Buffer(U32), orbit : Wgsl.Buffer(Complex), params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), state : Wgsl.Buffer(Math.PerturbState), table : Wgsl.Buffer(Math.BlaEntry) } -> Math.PerturbState
perturb_lines = |id, inputs| Lines.perturb(id.index, inputs)

weave : Wgsl.Id, { map : Wgsl.Buffer(U32), old : Wgsl.Buffer(U32), words : Wgsl.Buffer(U32) } -> U32
weave = |id, inputs| Lines.weave(id.index, inputs)

Woven : { layer1 : Wgsl.Buffer(U32), layer2 : Wgsl.Buffer(U32), layer3 : Wgsl.Buffer(U32), layer4 : Wgsl.Buffer(U32), layer5 : Wgsl.Buffer(U32), lines : Wgsl.Buffer(U32), looks : Wgsl.Buffer(U32), params : Wgsl.Buffer(Math.GridParams) }

colour_lines : Wgsl.Id, Woven -> Wgsl.Rgba
colour_lines = |id, inputs| {
	c = Lines.colour(id.index, inputs)
	Wgsl.Rgba.({ r: c.r, g: c.g, b: c.b, a: c.a })
}

lay_lines : Wgsl.Id, { layer1 : Wgsl.Buffer(U32), layer2 : Wgsl.Buffer(U32), layer3 : Wgsl.Buffer(U32), layer4 : Wgsl.Buffer(U32), lines : Wgsl.Buffer(U32), looks : Wgsl.Buffer(U32), params : Wgsl.Buffer(Math.GridParams) } -> U32
lay_lines = |id, inputs| Lines.lay(id.index, inputs)

# `compile_inline` for the kernels that are one function; `compile` (the graph view) for
# `perturb`, which calls floatexp: the reify compiler crashes on its inline view
# (github.com/Karakatiza666/roc/issues/20), and the graph view inlines the one call of
# `Math.perturb` into `main`, where its buffer reads belong.
# With each name, the module of the function.
kernels : List((Str, Str, Try(Wgsl.Compiled, Wgsl.Error)))
kernels = [
	("direct", "Math", Wgsl.compile_inline(direct)),
	("perturb", "Math", Wgsl.compile(perturb)),
	("shallow", "Math", Wgsl.compile_inline(shallow)),
	("colour", "Math", Wgsl.compile_inline(colour)),
	("lay", "Math", Wgsl.compile_inline(lay)),
	("carry_direct", "Math", Wgsl.compile_inline(carry_direct)),
	("carry_perturb", "Math", Wgsl.compile_inline(carry_perturb)),
	("reduce", "Math", Wgsl.compile_inline(reduce)),
	("flat", "Samples", Wgsl.compile_inline(flat)),
	("gather", "Samples", Wgsl.compile_inline(gather)),
	("resolve", "Samples", Wgsl.compile_inline(resolve)),
	("direct_lines", "Lines", Wgsl.compile_inline(direct_lines)),
	("shallow_lines", "Lines", Wgsl.compile_inline(shallow_lines)),
	("perturb_lines", "Lines", Wgsl.compile(perturb_lines)),
	("weave", "Lines", Wgsl.compile_inline(weave)),
	("colour_lines", "Lines", Wgsl.compile_inline(colour_lines)),
	("lay_lines", "Lines", Wgsl.compile_inline(lay_lines)),
]

## The `// layout:` line of a kernel: slot, access and stride of each binding.
layout_line : List(Wgsl.Slot) -> Str
layout_line = |slots|
	Str.join_with(
		slots.map(
			|slot| {
				access = match slot.access {
					Read => "r"
					ReadWrite => "rw"
					Surface => "s"
				}
				"${slot.slot.to_str()} ${access} ${slot.stride.to_str()}"
			},
		),
		", ",
	)

main! = |_args| {
	for (name, from, result) in kernels {
		match result {
			Ok(compiled) => {
				echo!("//== ${name}\n")
				echo!("// Generated by scripts/mandelbrot-kernels.sh from mandelbrot.${from}.${name}; do not edit.\n")
				echo!("// layout: ${layout_line(compiled.layout)}\n")
				echo!(compiled.kernel.source)
			}
			Err(error) => echo!("//!! ${name}: ${error.to_str()}\n")
		}
	}
	Ok({})
}

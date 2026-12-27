# The kernel generator of packages/mandelbrot (scripts/mandelbrot-kernels.sh), built with the
# reify compiler: it translates each kernel function of `mandelbrot.Math` and `mandelbrot.Samples` and prints its WGSL.
app [main!] { fe: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.1/A8bKnpcZ6uxcRnyEDW9kecojKZVj9k24k4KpfaWsEdqm.tar.zst", mandelbrot: "../../packages/mandelbrot/main.roc", wgsl: "../../packages/wgsl/main.roc" }

import wgsl.Wgsl
import mandelbrot.Math
import mandelbrot.Samples
import fe.Complex

direct : Wgsl.Id, { params : Wgsl.Buffer(Math.DirectParams), state : Wgsl.Buffer(Math.DirectState) } -> Math.DirectState
direct = |id, inputs| Math.direct(id.index, inputs)

perturb : Wgsl.Id, { orbit : Wgsl.Buffer(Complex), params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), state : Wgsl.Buffer(Math.PerturbState), table : Wgsl.Buffer(Math.BlaEntry) } -> Math.PerturbState
perturb = |id, inputs| Math.perturb(id.index, inputs)

shallow : Wgsl.Id, { params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), state : Wgsl.Buffer(Math.PerturbState) } -> Math.PerturbState
shallow = |id, inputs| Math.shallow(id.index, inputs)

whole_direct : Wgsl.Id, { params : Wgsl.Buffer(Math.DirectParams) } -> U32
whole_direct = |id, inputs| Math.whole_direct(id.index, inputs)

whole_shallow : Wgsl.Id, { params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint) } -> U32
whole_shallow = |id, inputs| Math.whole_shallow(id.index, inputs)

whole_perturb : Wgsl.Id, { orbit : Wgsl.Buffer(Complex), params : Wgsl.Buffer(Math.PerturbParams), plain : Wgsl.Buffer(Math.PlainPoint), table : Wgsl.Buffer(Math.BlaEntry) } -> U32
whole_perturb = |id, inputs| Math.whole_perturb(id.index, inputs)

Grid : { layer1 : Wgsl.Buffer(U32), layer2 : Wgsl.Buffer(U32), layer3 : Wgsl.Buffer(U32), layer4 : Wgsl.Buffer(U32), layer5 : Wgsl.Buffer(U32), params : Wgsl.Buffer(Math.GridParams), words : Wgsl.Buffer(U32) }

colour : Wgsl.Id, Grid -> Wgsl.Rgba
colour = |id, inputs| {
	# `Math.colour`, written out: the reify compiler cannot follow a buffer read three calls below the kernel.
	head = inputs.params.at(0)
	c = Math.tint(id.index, head, Math.look(id.index, inputs, head.look == 1))
	Wgsl.Rgba.({ r: c.r, g: c.g, b: c.b, a: c.a })
}

lay : Wgsl.Id, Grid -> U32
lay = |id, inputs| Math.look(id.index, inputs, Bool.False).word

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

# `compile` inlines the one call of `Math.perturb` into `main`, where its buffer reads belong.
# With each name, the module of the function.
kernels : List((Str, Str, Try(Wgsl.Compiled, Wgsl.Error)))
kernels = [
	("direct", "Math", Wgsl.compile(direct)),
	("perturb", "Math", Wgsl.compile(perturb)),
	("shallow", "Math", Wgsl.compile(shallow)),
	("whole_direct", "Math", Wgsl.compile(whole_direct)),
	("whole_perturb", "Math", Wgsl.compile(whole_perturb)),
	("whole_shallow", "Math", Wgsl.compile(whole_shallow)),
	("colour", "Math", Wgsl.compile(colour)),
	("lay", "Math", Wgsl.compile(lay)),
	("carry_direct", "Math", Wgsl.compile(carry_direct)),
	("carry_perturb", "Math", Wgsl.compile(carry_perturb)),
	("reduce", "Math", Wgsl.compile(reduce)),
	("flat", "Samples", Wgsl.compile(flat)),
	("gather", "Samples", Wgsl.compile(gather)),
	("resolve", "Samples", Wgsl.compile(resolve)),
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

import "direct.wgsl" as direct_source : Str
import "perturb.wgsl" as perturb_source : Str
import "shallow.wgsl" as shallow_source : Str
import "carry_direct.wgsl" as carry_direct_source : Str
import "carry_perturb.wgsl" as carry_perturb_source : Str
import "colour.wgsl" as colour_source : Str
import "flat.wgsl" as flat_source : Str
import "gather.wgsl" as gather_source : Str
import "lay.wgsl" as lay_source : Str
import "reduce.wgsl" as reduce_source : Str
import "resolve.wgsl" as resolve_source : Str
import "whole_direct.wgsl" as whole_direct_source : Str
import "whole_perturb.wgsl" as whole_perturb_source : Str
import "whole_shallow.wgsl" as whole_shallow_source : Str

## The kernels of the package as `core.Gpu` takes them (`Gpu.Kernel`): the WGSL text that
## the generator wrote from the functions of `Math` (scripts/mandelbrot-kernels.sh), and the
## bindings of group 0 (the `// layout:` line of each file says the same).
Kernels :: [].{

	Binding : { slot : U32, access : [Read, ReadWrite, Surface], stride : U32 }

	Kernel : { contract : U32, source : Str, entry : Str, workgroup : U32, bindings : List(Kernels.Binding) }

	## `z' = z^2 + c` in F32 (`Math.direct`). Bindings: the view (`Math.DirectParams`), the
	## states, the new states.
	direct : Kernels.Kernel
	direct = kernel(direct_source, [{ slot: 0, access: Read, stride: 44 }, { slot: 1, access: Read, stride: 16 }, { slot: 2, access: ReadWrite, stride: 16 }])

	## Perturbation with rebasing in floatexp (`Math.perturb`). Bindings: the reference orbit,
	## the view (`Math.PerturbParams`), the orbit in F32 (`Orbit.plain`), the states, the bilinear approximation table
	## (`Bla.table`, any one entry when `bla` is 0), the new states.
	perturb : Kernels.Kernel
	perturb = kernel(perturb_source, [{ slot: 0, access: Read, stride: 12 }, { slot: 1, access: Read, stride: 80 }, { slot: 2, access: Read, stride: 8 }, { slot: 3, access: Read, stride: 24 }, { slot: 4, access: Read, stride: 32 }, { slot: 5, access: ReadWrite, stride: 24 }])

	## `perturb` in F32 only, with no table, for a pixel of `2^-60` and more (`Math.shallow`).
	## Bindings: the view (`Math.PerturbParams`), the orbit in F32 (`Orbit.plain`), the states,
	## the new states.
	shallow : Kernels.Kernel
	shallow = kernel(shallow_source, [{ slot: 0, access: Read, stride: 80 }, { slot: 1, access: Read, stride: 8 }, { slot: 2, access: Read, stride: 24 }, { slot: 3, access: ReadWrite, stride: 24 }])

	## The step kernels with no states: each pixel from its first iteration to its last, and its field word
	## (`Math.whole_direct`, `Math.whole_perturb`, `Math.whole_shallow`). Bindings as the kernel of the
	## same name, less the states; the last is a word a pixel.
	whole_direct : Kernels.Kernel
	whole_direct = kernel(whole_direct_source, [{ slot: 0, access: Read, stride: 44 }, { slot: 1, access: ReadWrite, stride: 4 }])

	whole_perturb : Kernels.Kernel
	whole_perturb = kernel(whole_perturb_source, [{ slot: 0, access: Read, stride: 12 }, { slot: 1, access: Read, stride: 80 }, { slot: 2, access: Read, stride: 8 }, { slot: 3, access: Read, stride: 32 }, { slot: 4, access: ReadWrite, stride: 4 }])

	whole_shallow : Kernels.Kernel
	whole_shallow = kernel(whole_shallow_source, [{ slot: 0, access: Read, stride: 80 }, { slot: 1, access: Read, stride: 8 }, { slot: 2, access: ReadWrite, stride: 4 }])

	## The kept grids as colours in the surface (`Math.colour`), at other places when the view
	## moved. Bindings: five layers of field words, the six places (`Math.GridParams`), the state
	## words of the picture, the surface.
	colour : Kernels.Kernel
	colour = kernel(colour_source, layers.concat([{ slot: 7, access: Surface, stride: 0 }]))

	## What the kept grids show at other places (`Math.lay`): a layer on the next grid.
	## Bindings as `colour`, but the last is the new layer, a word a pixel.
	lay : Kernels.Kernel
	lay = kernel(lay_source, layers.concat([{ slot: 7, access: ReadWrite, stride: 4 }]))

	## The states of a kept grid that the next grid goes on from (`Math.carry_direct`,
	## `Math.carry_perturb`), with the outcomes of a layer. Bindings: the two places
	## (`Math.GridParams`), the states, the layer, the new states.
	carry_direct : Kernels.Kernel
	carry_direct = kernel(carry_direct_source, [{ slot: 0, access: Read, stride: 48 }, { slot: 1, access: Read, stride: 16 }, { slot: 2, access: Read, stride: 4 }, { slot: 3, access: ReadWrite, stride: 16 }])

	carry_perturb : Kernels.Kernel
	carry_perturb = kernel(carry_perturb_source, [{ slot: 0, access: Read, stride: 48 }, { slot: 1, access: Read, stride: 24 }, { slot: 2, access: Read, stride: 4 }, { slot: 3, access: ReadWrite, stride: 24 }])

	## A sum of blocks of 16 (`Math.reduce`). Bindings: `Math.ReduceParams`, the words, the
	## sums.
	reduce : Kernels.Kernel
	reduce = kernel(reduce_source, [{ slot: 0, access: Read, stride: 20 }, { slot: 1, access: Read, stride: 4 }, { slot: 2, access: ReadWrite, stride: 4 }])

	## The first states of a sample (`Samples.flat`), word by word. Bindings: `Samples.Params`, the
	## state words of the picture, those of the tile.
	flat : Kernels.Kernel
	flat = kernel(flat_source, [{ slot: 0, access: Read, stride: 32 }, { slot: 1, access: Read, stride: 4 }, { slot: 2, access: ReadWrite, stride: 4 }])

	## A sample more in the sum of a strip (`Samples.gather`). Bindings: `Samples.Params`, the old
	## sum, the state words, the new sum.
	gather : Kernels.Kernel
	gather = kernel(gather_source, [{ slot: 0, access: Read, stride: 32 }, { slot: 1, access: Read, stride: 8 }, { slot: 2, access: Read, stride: 4 }, { slot: 3, access: ReadWrite, stride: 8 }])

	## The mean of the samples in the surface (`Samples.resolve`). Bindings: `Samples.Params`, the
	## sums of the four strips, the surface.
	resolve : Kernels.Kernel
	resolve = kernel(resolve_source, [{ slot: 0, access: Read, stride: 32 }].concat([1, 2, 3, 4].map(|slot| { slot, access: Read, stride: 8 })).concat([{ slot: 5, access: Surface, stride: 0 }]))
}

# What `colour` and `lay` read.
layers : List(Kernels.Binding)
layers = [0, 1, 2, 3, 4].map(|slot| { slot, access: Read, stride: 4 }).concat([{ slot: 5, access: Read, stride: 48 }, { slot: 6, access: Read, stride: 4 }])

kernel : Str, List(Kernels.Binding) -> Kernels.Kernel
kernel = |source, bindings| { contract: 1, source, entry: "main", workgroup: 64, bindings }

# The `// layout:` line of a generated file.
layout_line : Kernels.Kernel -> Str
layout_line = |k| {
	parts = k.bindings.map(
		|b| {
			access = match b.access {
				Read => "r"
				ReadWrite => "rw"
				Surface => "s"
			}
			"${b.slot.to_str()} ${access} ${b.stride.to_str()}"
		},
	)
	"// layout: ${Str.join_with(parts, ", ")}\n"
}

expect [Kernels.direct, Kernels.perturb, Kernels.shallow, Kernels.whole_direct, Kernels.whole_perturb, Kernels.whole_shallow, Kernels.colour, Kernels.lay, Kernels.carry_direct, Kernels.carry_perturb, Kernels.reduce, Kernels.flat, Kernels.gather, Kernels.resolve].all(|k| k.source.contains(layout_line(k)))

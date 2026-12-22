import "direct.wgsl" as direct_source : Str
import "perturb.wgsl" as perturb_source : Str
import "colour.wgsl" as colour_source : Str
import "reduce.wgsl" as reduce_source : Str

## The kernels of the package as `core.Gpu` takes them (`Gpu.Kernel`): the WGSL text that
## the generator wrote from the functions of `Math` (scripts/mandelbrot-kernels.sh), and the
## bindings of group 0 (the `// layout:` line of each file says the same).
Kernels :: [].{

	Binding : { slot : U32, access : [Read, ReadWrite, Surface], stride : U32 }

	Kernel : { contract : U32, source : Str, entry : Str, workgroup : U32, bindings : List(Kernels.Binding) }

	## `z' = z^2 + c` in F32 (`Math.direct`). Bindings: the view (`Math.DirectParams`), the
	## states, the new states.
	direct : Kernels.Kernel
	direct = kernel(direct_source, [{ slot: 0, access: Read, stride: 28 }, { slot: 1, access: Read, stride: 16 }, { slot: 2, access: ReadWrite, stride: 16 }])

	## Perturbation with rebasing in floatexp (`Math.perturb`). Bindings: the reference orbit,
	## the view (`Math.PerturbParams`), the states, the bilinear approximation table
	## (`Bla.table`, any one entry when `bla` is 0), the new states.
	perturb : Kernels.Kernel
	perturb = kernel(perturb_source, [{ slot: 0, access: Read, stride: 12 }, { slot: 1, access: Read, stride: 40 }, { slot: 2, access: Read, stride: 24 }, { slot: 3, access: Read, stride: 32 }, { slot: 4, access: ReadWrite, stride: 24 }])

	## The states as colours in the surface (`Math.colour`). Bindings: the view
	## (`Math.ColourParams`), the state words, the surface.
	colour : Kernels.Kernel
	colour = kernel(colour_source, [{ slot: 0, access: Read, stride: 24 }, { slot: 1, access: Read, stride: 4 }, { slot: 2, access: Surface, stride: 0 }])

	## A sum of blocks of 16 (`Math.reduce`). Bindings: `Math.ReduceParams`, the words, the
	## sums.
	reduce : Kernels.Kernel
	reduce = kernel(reduce_source, [{ slot: 0, access: Read, stride: 12 }, { slot: 1, access: Read, stride: 4 }, { slot: 2, access: ReadWrite, stride: 4 }])
}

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

expect [Kernels.direct, Kernels.perturb, Kernels.colour, Kernels.reduce].all(|k| k.source.contains(layout_line(k)))

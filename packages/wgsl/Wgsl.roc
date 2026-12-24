# The WGSL translator. Naming a function `f : Wgsl.Id, Inputs -> Out` where `compile` or
# `map` expects a `Code(f)` reifies it: the compiler describes the function, and this module
# emits one WGSL compute kernel and its layout, as a compile-time constant.
#
# The kernel shape is contract 1 of the Boink GPU design: WGSL text, one bind group. A
# dispatch is 1-D, or a grid of `x` by `y` (`Gpu.dispatch_grid!`, for more than 65535 * 64
# invocations): the `Wgsl.Id` counts the grid row by row, a row being `x` rounded up to whole
# workgroups, so a kernel is the same for both. Each field of `Inputs` is one `Wgsl.Buffer(T)`, a read-only storage binding in
# field order. `Out` is a record or a scalar (one read_write buffer, written at the
# invocation index) or `Wgsl.Rgba` (a storage texture). A buffer item has only `F32`, `I32`
# and `U32` fields, so std430 has no padding.
#
# Integer `+`, `-` and `*` wrap in WGSL. On the CPU, Roc's checked `+`, `-` and `*` crash on
# overflow, so a kernel gives the same result on both only where no such operation
# overflows; use `plus_wrap`, `minus_wrap` and `times_wrap` where wrapping is the intent.
import Emit
import Layout
import Refusal

Wgsl :: {}.{

	## The index of one invocation, the item a kernel computes: in WGSL
	## `gid.x + gid.y * (num_workgroups.x * 64)`, so `gid.x` in a 1-D dispatch.
	Id := { index : U32 }.{
		at : U32 -> Id
		at = |index| { index: index }
	}

	## A read-only storage buffer of `a`. On the CPU it holds its items; in WGSL it is
	## an `array<T>` binding, and `at` is an index into it.
	Buffer(a) := { items : List(a) }.{
		from_list : List(a) -> Buffer(a)
		from_list = |items| { items: items }

		## The item at `index`. A read out of range crashes on the CPU; WGSL clamps it.
		at : Buffer(a), U32 -> a
		at = |Buffer.(buffer), index| match buffer.items.get(index.to_u64()) {
			Ok(item) => item
			Err(_) => crash "Wgsl.Buffer.at: index out of range"
		}

		len : Buffer(a) -> U32
		len = |Buffer.(buffer)| buffer.items.len().to_u32_wrap()
	}

	## One pixel of a surface, each channel in [0, 1]. A kernel that returns it writes
	## the surface binding at the pixel of its index, row by row.
	Rgba := { r : F32, g : F32, b : F32, a : F32 }

	## A compute kernel, ready for the GPU: the shape of `core.Gpu.Kernel`.
	Kernel : Layout.Kernel

	## One binding of group 0, in binding order.
	Binding : Layout.Binding

	## One binding with the names and types of its fields, for a packer.
	Slot : Layout.Slot

	## The kernel and the layout of its bindings.
	Compiled : Layout.Compiled

	## Why a function is not a kernel. Every one names the construct.
	Error : Refusal

	## The cut: `Buffer.at` is a WGSL index, so a kernel never reads its CPU body.
	code_primitives = [Code.prim(Buffer.at)]

	## The workgroup size of every kernel.
	workgroup_size : U32
	workgroup_size = 64

	## Translate a kernel. Helper functions called from two or more places become WGSL
	## functions (the `graph` view).
	compile : Code(f) -> Try(Compiled, Error)
	compile = |code| Wgsl.from_graph(code.graph())

	## Translate a kernel with every helper inlined (the `inline` view). Use it when a
	## helper takes a buffer, which a WGSL function cannot take.
	compile_inline : Code.Inlined(f) -> Try(Compiled, Error)
	compile_inline = |code| Wgsl.from_graph(code.inline())

	## The description of a kernel, for `Interp`.
	describe : Code(f) -> Code.Graph
	describe = |code| code.graph()

	## The kernel alone, as `core.Gpu` takes it.
	map : Code(f) -> Try(Kernel, Error)
	map = |code| match Wgsl.from_graph(code.graph()) {
		Ok(compiled) => Ok(compiled.kernel)
		Err(error) => Err(error)
	}

	## Translate a described kernel.
	from_graph : Code.Graph -> Try(Compiled, Error)
	from_graph = |graph| Emit.compile(graph, { buffer_prim: Code.prim(Buffer.at), workgroup: Wgsl.workgroup_size })
}

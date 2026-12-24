# The WGSL translator. Naming a function `f : Wgsl.Id, Inputs -> Out` where `compile` or
# `map` expects a `Code(f)` reifies it: the compiler describes the function, and this module
# emits one WGSL compute kernel and its layout, as a compile-time constant.
#
# The kernel shape is contract 1 of the Boink GPU design: WGSL text, one bind group. A
# dispatch is 1-D, or a grid of `x` by `y` (`Gpu.dispatch_grid!`, for more than 65535 * 64
# invocations): the `Wgsl.Id` counts the grid row by row, a row being `x` rounded up to whole
# workgroups, so a kernel is the same for both. Each field of `Inputs` is one `Wgsl.Buffer(T)`, a read-only storage binding in
# field order. `Out` is one output (a plain item or `Wgsl.Own` of it: one read_write buffer
# `result`, written at the invocation index; or another output kind), a record of output
# kinds (one buffer `out_<name>` for each, after the inputs, in name order) or `Wgsl.Rgba` (a
# storage texture). The kinds are `Own`, `Scatter`, `Append` (a counter binding, then the
# items) and the bins `Sum`, `SumWrap`, `Min`, `Max` and `Or`. The first `Own` output ends the
# extra invocations of the last workgroup; with none, the kernel returns `Skip` for an index
# past its count. `Interp.run_outputs` defines the order of the writes: invocation 0 first, and
# in one invocation the outputs in name order. A buffer item is an `F32`, `I32` or
# `U32`, or a record or tuple of them, of `Bool`s and of such records and tuples, so std430
# has no padding. A `Bool` is a `u32` in a buffer (1 or 0; any other value reads as
# `True`); the struct in the buffer is `Name_s`, the one in the code `Name`, with
# `Name_load` and `Name_store` between them. The fields of a struct are in name order, not
# in declaration order. A struct has the short name of its nominal type (`Module_Name` for
# two of one short name), or `S_` and a hash of its fields for a record with no nominal.
#
# Integer `+`, `-` and `*` wrap in WGSL. On the CPU, Roc's checked `+`, `-` and `*` crash on
# overflow, so a kernel gives the same result on both only where no such operation
# overflows; use `plus_wrap`, `minus_wrap` and `times_wrap` where wrapping is the intent.
import Emit
import Interface
import Layout
import Refusal

Wgsl :: {}.{

	## The index of one invocation, the item a kernel computes: in WGSL
	## `gid.x + gid.y * (num_workgroups.x * 64)`, so `gid.x` in a 1-D dispatch.
	Id := { index : U32 }.{
		at : U32 -> Id
		at = |index| { index: index }

		## The column and the row of the item in a grid of `w` columns (`w` at least 1):
		## `x = index % w`, `y = index / w`. A kernel passes the width in a buffer.
		grid2 : Id, U32 -> { x : U32, y : U32 }
		grid2 = |Id.(id), w| { x: id.index.rem_by(w), y: id.index.div_trunc_by(w) }

		## The position in a grid of `w` by `h` (both at least 1): `x` and `y` in one layer
		## of `w` columns, and `z` the layer, so `x = index % w`, `y = index / w % h`.
		grid3 : Id, U32, U32 -> { x : U32, y : U32, z : U32 }
		grid3 = |Id.(id), w, h| {
			x: id.index.rem_by(w),
			y: id.index.div_trunc_by(w).rem_by(h),
			z: id.index.div_trunc_by(w.times_wrap(h)),
		}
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

	## One output of a kernel: the item that the invocation writes at its own index. A result
	## record with an output-kind field has only such fields, one buffer each. The `Own` buffers
	## are as long as the first one in name order, which ends the extra invocations.
	Own(a) := { value : a }

	## The output that writes `value` at the index of the invocation.
	own : a -> Own(a)
	own = |value| Own.({ value: value })

	## An output that writes an item at an index the invocation gives: `Write(index, item)`,
	## or `Skip`. Items that no invocation writes keep their bytes; an index past the end is
	## dropped on the GPU. Two writes to one index are a race: `Interp` finds one on its
	## inputs, but a passing test does not prove that no other input has one.
	Scatter(a) := [Skip, Write(U32, a)].{
		is_eq : _
	}

	## An output list: `Push(item)` adds the item at the next free index of a counter, or
	## `Skip`. Two bindings: the counter (`array<atomic<u32>>`, item 0), then the items. The
	## kernel does not clear the counter. The count is exact, but the order of the items
	## changes from run to run, and so do the items that stay when the list overflows.
	Append(a) := [Skip, Push(a)].{
		is_eq : _
	}

	## A combining output of `U32` or `I32` bins: `Bin(index, amount)` adds the amount to the
	## bin, or `Skip`. A sum that wraps is an error in `Interp`.
	Sum(n) := [Skip, Bin(U32, n)].{
		is_eq : _
	}

	## As `Sum`, for a sum that is intended to wrap.
	SumWrap(n) := [Skip, Bin(U32, n)].{
		is_eq : _
	}

	## A combining output: each bin keeps the smallest amount.
	Min(n) := [Skip, Bin(U32, n)].{
		is_eq : _
	}

	## A combining output: each bin keeps the largest amount.
	Max(n) := [Skip, Bin(U32, n)].{
		is_eq : _
	}

	## A combining output: each bin keeps the bitwise or of the amounts (flags and masks).
	Or(n) := [Skip, Bin(U32, n)].{
		is_eq : _
	}

	## A compute kernel, ready for the GPU: the shape of `core.Gpu.Kernel`.
	Kernel : Layout.Kernel

	## One binding of group 0, in binding order.
	Binding : Layout.Binding

	## One binding with the layout of its items, for a packer.
	Slot : Layout.Slot

	## The kernel and the layout of its bindings.
	Compiled : Layout.Compiled

	## One Roc function as a WGSL function, ready to splice into hand-written WGSL.
	Function : Layout.Function

	## Why a function is not a kernel. Every one names the construct.
	Error : Refusal

	## The cut: `Buffer.at` is a WGSL index, so a kernel never reads its CPU body.
	## `own` is the value itself in WGSL.
	code_primitives = [Code.prim(Buffer.at), Code.prim(own)]

	## The options of `compile_with`. `workgroup` is the workgroup size: 32 to 256, and a
	## multiple of 32. `max_bindings` is the limit of bindings of group 0, both kinds counted:
	## 8 is the WebGPU default of storage buffers for each stage.
	Options : { workgroup : U32, max_bindings : U32 }

	## The options of `compile`: `{ ..Wgsl.default_options, workgroup: 128 }` changes one.
	default_options : Options
	default_options = { workgroup: Wgsl.workgroup_size, max_bindings: 8 }

	## The workgroup size of every kernel that `compile` translates.
	workgroup_size : U32
	workgroup_size = 64

	## Translate a kernel. Helper functions called from two or more places become WGSL
	## functions (the `graph` view); a helper that takes a buffer becomes one WGSL function
	## for each input binding it is called with.
	compile : Code(f) -> Try(Compiled, Error)
	compile = |code| Wgsl.compile_with(code, Wgsl.default_options)

	## Translate a kernel with options other than the default (the `graph` view).
	compile_with : Code(f), Options -> Try(Compiled, Error)
	compile_with = |code, options| Wgsl.from_graph(code.graph(), options)

	## Translate a kernel with every helper inlined (the `inline` view): no WGSL functions.
	compile_inline : Code.Inlined(f) -> Try(Compiled, Error)
	compile_inline = |code| Wgsl.from_graph(code.inline(), Wgsl.default_options)

	## Translate one function of values as the WGSL function `name`, for a hand-written
	## skeleton (the `op` of a scan, the `key` of a sort). It takes and returns values, not
	## buffers. Its helpers are `<name>_r<id>`, so two spliced functions do not clash.
	## `structs` declares the structs of its own types only: give `struct_text` the types
	## of the whole skeleton when two functions or a buffer use them.
	function : Code(f), Str -> Try(Function, Error)
	function = |code, name| Emit.function(code.graph(), name, { buffer_prim: Code.prim(Buffer.at), own_prim: Code.prim(own), workgroup: Wgsl.workgroup_size, max_bindings: Wgsl.default_options.max_bindings })

	## The layout of an item type, from `Code.ty_of`: its stride, leaf offsets and struct name.
	layout_of : Code.Ty -> Try(Slot, Error)
	layout_of = |ty| Interface.layout_of(ty)

	## The WGSL structs of item types, for hand-written WGSL: fields in name order, and the
	## names that a kernel gives them.
	struct_text : List(Code.Ty) -> Try(Str, Error)
	struct_text = |tys| Interface.struct_text(tys)

	## The description of a kernel, for `Interp`.
	describe : Code(f) -> Code.Graph
	describe = |code| code.graph()

	## The kernel alone, as `core.Gpu` takes it.
	map : Code(f) -> Try(Kernel, Error)
	map = |code| match Wgsl.from_graph(code.graph(), Wgsl.default_options) {
		Ok(compiled) => Ok(compiled.kernel)
		Err(error) => Err(error)
	}

	## Translate a kernel at build time: a function that is not a kernel stops `roc check` with a
	## `translation refused` report at its Roc line. `compile` gives the error as a value.
	kernel : Code(f) -> Compiled
	kernel = |code| match Wgsl.from_graph(code.graph(), Wgsl.default_options) {
		Ok(compiled) => compiled
		Err(error) => {
			message = error.to_str()
			# An error of the kernel's interface or layout has no node: the report is at its result.
			at = error.node() ?? {
				root = code.graph().root_row()
				{ row: root.id, node: root.nodes.len().to_u32_wrap().minus_wrap(1) }
			}
			code.refuse_or(at, message, |_| crash message)
		}
	}

	## Translate a described kernel.
	from_graph : Code.Graph, Options -> Try(Compiled, Error)
	from_graph = |graph, options| if options.workgroup < 32 or options.workgroup > 256 or options.workgroup.rem_by(32) != 0 {
		Err(Unsupported("a workgroup size is 32 to 256 and a multiple of 32; this is ${options.workgroup.to_str()}"))
	} else {
		Emit.compile(graph, { buffer_prim: Code.prim(Buffer.at), own_prim: Code.prim(own), workgroup: options.workgroup, max_bindings: options.max_bindings })
	}
}

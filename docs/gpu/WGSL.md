# WGSL: Roc kernels for the GPU

The `wgsl` package translates a pure Roc function to a WGSL compute kernel and the layout of its buffers. The translation runs at build time, when `roc build` or `roc check` reads the Roc function. The kernel then runs on the GPU through `GpuDevice` and `Gpu` (see [GPU compute and workers](../GUIDE.md#gpu-compute-and-workers)). `Interp` runs the same description on the CPU, so a test can compare the two.

The package is optional. Hand-written WGSL needs no translator. The translator needs the reify compiler, which the package pins to `nightly-reify-2026-12-17-5d267c7`.

## Contents

- [Set up](#set-up)
- [The shape of a kernel](#the-shape-of-a-kernel)
- [Compile a kernel](#compile-a-kernel)
- [Buffer items](#buffer-items)
- [Layout and struct text](#layout-and-struct-text)
- [Several outputs](#several-outputs)
- [Output kinds](#output-kinds)
- [Grids: `Id.grid2` and `Id.grid3`](#grids-idgrid2-and-idgrid3)
- [Functions for a skeleton: `Wgsl.function`](#functions-for-a-skeleton-wgslfunction)
- [Refusals](#refusals)
- [The CPU twin: `Interp.run_outputs`](#the-cpu-twin-interprun_outputs)
- [Limits](#limits)

## Set up

Name the package in the header of the app, and import its modules:

```roc
app [main!] { wgsl: "../../packages/wgsl/main.roc" }

import wgsl.Wgsl
import wgsl.Interp
```

The path is the path of the package in your checkout. `Wgsl` has the translator, and `Interp` has the CPU run.

## The shape of a kernel

A kernel is a Roc function `f : Wgsl.Id, Inputs -> Out`:

- The first parameter is the index of the invocation, `Wgsl.Id`. Its field `index` is the item that the invocation computes.
- The second parameter is a record. Each field is a `Wgsl.Buffer(T)`, and each one is a read-only storage buffer.
- The result is one output or a record of outputs. [Output kinds](#output-kinds) lists them.

```roc
DoubleIn : { xs : Wgsl.Buffer(F32) }

double : Wgsl.Id, DoubleIn -> F32
double = |id, inputs| inputs.xs.at(id.index) * 2
```

| Part | Type | Binding in WGSL |
|---|---|---|
| Index | `Wgsl.Id` | None. `id.index` is `gid.x + gid.y * (num_workgroups.x * 64)` by default |
| Each input field | `Wgsl.Buffer(T)` | `in_<field>`, `var<storage, read>`, in field order |
| Plain result | `T` | `result`, `var<storage, read_write>`, one item per invocation |

## Compile a kernel

| Function | Result | Use |
|---|---|---|
| `Wgsl.compile(f)` | `Try(Compiled, Error)` | Translate with `Wgsl.default_options` |
| `Wgsl.compile_with(f, options)` | `Try(Compiled, Error)` | Translate with other options |
| `Wgsl.kernel(f)` | `Compiled` | Translate at build time. A refusal stops `roc check` |
| `Wgsl.map(f)` | `Try(Kernel, Error)` | Only the kernel, as `Gpu` takes it |
| `Wgsl.describe(f)` | `Code.Graph` | The description, for `Interp` |

```roc
match Wgsl.compile(double) {
	Ok(compiled) => compiled.kernel.source
	Err(error) => error.to_str()
}
```

`compile_with` takes the options of the kernel:

```roc
Wgsl.compile_with(double, { ..Wgsl.default_options, workgroup: 128 })
```

| Option | Default | Meaning |
|---|---|---|
| `workgroup` | 64 (`Wgsl.workgroup_size`) | The workgroup size: 32 to 256, and a multiple of 32. Any other value is refused |
| `max_bindings` | 8 | The most bindings of group 0, both inputs and outputs. A kernel with more is refused, and the message names all of its bindings |

`Wgsl.Compiled` has two fields:

| Field | Type | Meaning |
|---|---|---|
| `kernel` | `Kernel` | `source` (the WGSL text), `entry` (`main`), `workgroup`, `bindings` and `contract` (1). The shape of `core.Gpu.Kernel` |
| `layout` | `List(Slot)` | One entry for each binding, in binding order |

Each `Slot` gives the layout for a packer:

| Field | Meaning |
|---|---|
| `slot` | The binding number in group 0 |
| `name` | The WGSL variable: `in_<field>`, `result`, `count`, `out_<field>` or `out_<field>_count` |
| `role` | `Input`, `Own`, `Scatter`, `AppendCount`, `AppendItems`, `Bins` or `Surface` |
| `atomic` | `NotAtomic`, `AtomicU32` or `AtomicI32` |
| `stride` | The bytes of one item |
| `type_name` | The WGSL type of one item |
| `fields` | The leaves of an item, in name order: `{ path, kind, offset }` |
| `scalar` | `True` when the item is a plain number |

## Buffer items

An item of a `Wgsl.Buffer` or of an output can be:

| Type | In WGSL | Notes |
|---|---|---|
| `F32`, `I32`, `U32` | `f32`, `i32`, `u32` | Each is 4 bytes |
| `Bool` | A `u32` in the buffer, `bool` in the code | 1 is `True`, 0 is `False`. Any other value reads as `True` |
| A record | A struct | At any depth. The fields are in name order, not in declaration order |
| A tuple | A struct with the fields `t0`, `t1` | At any depth. Leaf paths are `pair.0` |

Items cannot hold `Wgsl.Own`, lists, tag unions, strings, `F64`, `Dec` or a `U64`. A refusal names the field.

Nested records, tuples and `Bool` fields work in an item:

```roc
Vec2 := { x : F32, y : F32 }

nested_item : Wgsl.Id, { points : Wgsl.Buffer({ at : Vec2, w : F32 }) } -> F32
nested_item = |id, inputs| {
	q = inputs.points.at(id.index)
	q.at.x * q.w
}
```

A `Bool` result is a struct of `u32` in the buffer. The translator writes the conversion functions:

```roc
bool_out : Wgsl.Id, { xs : Wgsl.Buffer(F32) } -> { hit : Bool }
bool_out = |id, inputs| { hit: inputs.xs.at(id.index) > 0 }
```

The struct in the buffer is `S_9658b68e_s`, with `hit : u32`. The struct in the code is `S_9658b68e`, with `hit : bool`. The functions `S_9658b68e_load` and `S_9658b68e_store` convert between them. The name of a struct with a `Bool` has the suffix `_s` in the buffer.

## Layout and struct text

`Wgsl.layout_of` gives the layout of one item type. `Wgsl.struct_text` gives the WGSL structs of item types. Use them for a packer, or for hand-written WGSL that reads the same buffer.

```roc
Zam := { z : F32, a : F32, m : U32 }

zam_proxy : Code.Proxy(Zam)
zam_proxy = Code.proxy()

zam_layout = Wgsl.layout_of(Code.ty_of(zam_proxy))
```

`zam_layout` has `stride` 12, `type_name` `Zam`, and `fields` `a` at 0, `m` at 4 and `z` at 8. The fields are in name order. `Wgsl.struct_text([Code.ty_of(zam_proxy)])` gives this text:

```wgsl
struct Zam {
	a : f32,
	m : u32,
	z : f32,
}
```

| Rule | Detail |
|---|---|
| Struct name, nominal type | The short name of the type. `Module_Name` when two types have one short name |
| Struct name, record with no nominal | `S_` and 8 hex digits, a hash of the fields. Tuples too |
| Same fields, several nominal types | One struct, named by the first name in name order |
| Set of types | A name can change with the set of types of the kernel. Pass the same set to `struct_text` as the kernel uses |
| Input to `struct_text` | Only item types. A bare `Bool` or a bare number is an error |
| Reserved names | A type named `X_s`, `X_load` or `X_store` beside a struct `X` with a `Bool` is refused |

## Several outputs

A record of outputs gives one buffer for each field, in name order, after the inputs. Each field is an output kind. A plain `Own` field is `Wgsl.Own(T)`, written with `Wgsl.own(v)`, and its binding is `out_<field>`. A result of one plain item or one `Wgsl.Own` is the binding `result`.

```roc
TwinIn : { xs : Wgsl.Buffer(U32) }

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
```

This kernel has the bindings `in_xs`, `out_found` and `out_turns`. A `return` in a loop writes every output, as the end of the kernel does. The first `Own` output in name order (`out_found`) gives the length that ends the extra invocations of the last workgroup, so `out_found` has one item for each invocation.

A field of a record of outputs that is not an output kind is a refusal, with the message `write Wgsl.Own(U32)` for a `U32` field.

## Output kinds

| Kind | Item | Writes | Bindings | Order and checks |
|---|---|---|---|---|
| `Wgsl.Own(T)` | `T` | `own(v)` at the index of the invocation | `result` or `out_<name>`, `read_write` | The first one ends the extra invocations of the last workgroup. With none, the kernel guards its own indices |
| `Wgsl.Scatter(T)` | `Write(index, item)` or `Skip` | The item at the index. An index past the end is dropped | `result` or `out_<name>`, `read_write` | Items that no invocation writes keep their bytes. Two writes to one index are a `Race` in `Interp` |
| `Wgsl.Append(T)` | `Push(item)` or `Skip` | The item at the next free slot of a counter | A counter `count` or `out_<name>_count` (`array<atomic<u32>>`, item 0), then `result` or `out_<name>` | The item order is loose: it can change from run to run, and so can the kept items when the list overflows. The kernel does not clear the counter |
| `Wgsl.Sum(n)` | `Bin(index, amount)` or `Skip` | `atomicAdd` on the bin | `array<atomic<u32>>` or `array<atomic<i32>>` | A sum that wraps is an `Overflow` in `Interp` |
| `Wgsl.SumWrap(n)` | As `Sum` | As `Sum` | As `Sum` | The sum wraps, in WGSL and in `Interp` |
| `Wgsl.Min(n)` | As `Sum` | `atomicMin` | As `Sum` | Each bin keeps the smallest amount |
| `Wgsl.Max(n)` | As `Sum` | `atomicMax` | As `Sum` | Each bin keeps the largest amount |
| `Wgsl.Or(n)` | As `Sum` | `atomicOr` | As `Sum` | Each bin keeps the bitwise or of the amounts |

The bins take `U32` or `I32`. An `F32` bin is refused, because WGSL atomics have no float. A bin kernel does not clear its bins, so the host sets their starting values.

A `Scatter` that writes a permutation:

```roc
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
```

A `Scatter` has no guard of its own, so the kernel returns `Skip` for an index past the count. The generated code writes `result[e.at] = e.value` only when `e.tag == 1u` and `e.at < arrayLength(&result)`.

An `Append` that keeps the touches of some balls:

```roc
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
```

Its bindings are `in_balls`, `in_params`, `count` (`array<atomic<u32>>`) and `result` (`Touch_s`, the struct with `deep : u32`). Each `Push` takes the next slot of `count`, and a slot past the length of `result` is dropped.

Bins of several kinds in one record of outputs:

```roc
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
```

Here `out_seen` is the `Own` output, so it gives the length of the run. The other outputs are bins, with the bindings `out_count`, `out_high`, `out_low`, `out_mask` and `out_total`.

## Grids: `Id.grid2` and `Id.grid3`

A dispatch of more than 65535 workgroups needs a grid. `Wgsl.Id` counts the grid row by row, so the same kernel runs under `dispatch!` and `dispatch_grid!`. `grid2` and `grid3` turn the index into a position in a grid of `w` columns, and `h` rows:

| Method | Result | Formula |
|---|---|---|
| `id.grid2(w)` | `{ x, y }` | `x = index % w`, `y = index / w` |
| `id.grid3(w, h)` | `{ x, y, z }` | `x = index % w`, `y = index / w % h`, `z = index / (w * h)` |

`w` and `h` are at least 1. A kernel passes them in a buffer:

```roc
GridIn : { params : Wgsl.Buffer({ w : U32, h : U32 }) }

grid2_cell : Wgsl.Id, GridIn -> { x : U32, y : U32 }
grid2_cell = |id, inputs| id.grid2(inputs.params.at(0).w)
```

With `w` of 3, index 4 gives `x` 1 and `y` 1.

## Functions for a skeleton: `Wgsl.function`

`Wgsl.function(f, name)` translates one Roc function of values to a WGSL function `name`. Use it to put a Roc function into hand-written WGSL, such as the operator of a scan. It takes and returns values, not buffers. The skeleton declares the bindings.

```roc
## The last operand that is not 0, else 0: associative, with identity 0, and not
## commutative, so a scan that swaps the operands shows.
latest : U32, U32 -> U32
latest = |a, b| if (b == 0) a else b

latest_fn = Wgsl.function(latest, "op")
```

`latest_fn` is `Try(Wgsl.Function, Wgsl.Error)`. The test `tests/wgsl/skeleton/Scan.roc` gives the same call. A `Wgsl.Function` has four fields:

| Field | Meaning |
|---|---|
| `source` | The WGSL text of the function |
| `structs` | The WGSL structs of the function's own types, in the names of `struct_text` |
| `params` | The WGSL types of the parameters |
| `result` | The WGSL type of the result |

A helper of the function that is called twice becomes a WGSL function named `<name>_r<id>`, so two spliced functions do not clash. `structs` lists only the types of the function. A skeleton with several functions, or with a typed buffer, takes its structs from `Wgsl.struct_text` over all of its types. A name must be letters, digits and `_`, and not a WGSL keyword.

## Refusals

A function that is not a kernel gives an `Error` with a message. Each message names the construct. The messages below are the ones of the package:

| Construct | Message starts with |
|---|---|
| A call that reaches itself | `unsupported: a kernel cannot call a function that reaches itself, because WGSL has no recursion` |
| A list, or a `for` over a list | `unsupported: WGSL has no growable lists; read a Wgsl.Buffer instead` |
| `Wgsl.Buffer.len` | ``unsupported: `Wgsl.Buffer.len` has no WGSL form; pass the count in a params buffer, and read it with `at` `` |
| A tag union, a `?` or a `Try` | `unsupported: WGSL has no tag unions, so ... has no WGSL form` |
| A string or a byte list | `bad type: WGSL has no strings` |
| `F64` | `bad type: WGSL has no F64; annotate this as F32` |
| `U64` | `bad type: WGSL has no U64; use I32 or U32` |
| `Dec` | `bad type: Dec is 128-bit fixed point and no GPU has it; annotate this as F32` |
| A builtin with no WGSL form | `unsupported: ... has no WGSL form; a kernel calls builtins of F32, I32, U32 and Bool, and functions with bodies` |
| A `Wgsl.Buffer` chosen at run time | `unsupported: a helper function takes a Wgsl.Buffer that is not one of the kernel's inputs; a buffer chosen at run time has no WGSL form` |
| A first parameter that is not `Wgsl.Id` | `bad interface: the first parameter of a kernel is a Wgsl.Id; this one is ...` |
| An input field that is not a `Wgsl.Buffer` | `bad interface: ... is an input of the kernel, so it is a Wgsl.Buffer; this one is ...` |
| A field of several outputs that is not an output kind | `bad interface: the field ... of a kernel with several outputs is ...; write Wgsl.Own(...)` |
| Two outputs with one binding name | `bad interface: two outputs of the kernel bind ...; rename a field` |
| A buffer item with a `Wgsl.Own` | `bad type: an item of ... is a Wgsl.Own; Own is a whole output of a kernel` |
| A bin of another type | `bad type: a bin of ... is a U32 or an I32, as WGSL has atomics only on them` |
| Too many bindings | `unsupported: N bindings, and a kernel binds at most M (Wgsl.Options.max_bindings): ...` |
| Two input sets that give one helper name | `unsupported: two sets of input buffers give one helper function the name ...; rename an input` |
| A `workgroup` out of range | `unsupported: a workgroup size is 32 to 256 and a multiple of 32; this is ...` |

`Wgsl.compile` returns the message as a value:

```roc
refusal : Try(Wgsl.Compiled, Wgsl.Error) -> Str
refusal = |result| match result {
	Ok(_) => "translated"
	Err(error) => error.to_str()
}

expect refusal(Wgsl.compile(recursive)).contains("WGSL has no recursion")
```

A message from a node of the kernel has the form `message (place)`, where the place names the operation, for example `(in the kernel: Box.box of Wgsl.Buffer.at of the field xs)` or `(in helper r1: ...)`. Errors of the interface or the layout have no node. `Wgsl.kernel` reports them at the last node of the kernel.

`Wgsl.kernel` translates at build time. A kernel it refuses stops `roc check` with a `translation refused` report that gives the file, line and column of the Roc function:

```roc
at_node = Wgsl.kernel(boxed)
```

## The CPU twin: `Interp.run_outputs`

`Interp` runs the description of a kernel on the CPU, with the semantics that the WGSL gives. Use it in an `expect` to compare the kernel with a direct call. It needs no GPU.

| Function | Result | Use |
|---|---|---|
| `Interp.dispatch(graph, buffers, count)` | `Try(List(Value), Error)` | The items of a kernel with one output |
| `Interp.run_outputs(graph, buffers, run)` | `Try(List({ name, got }), Error)` | Every output, by name |
| `Interp.same_set(a, b)` | `Bool` | Two lists of values with the same items in any order. Use it for an `Append` |

`buffers` is a list of `{ name, items }`, one for each input field, and `items` is a list of `Value`. `run` is `{ count, padded, outputs }`:

| Field | Meaning |
|---|---|
| `count` | The number of invocations |
| `padded` | `True` runs whole workgroups of 64 (the default workgroup), as the GPU does. A read past the end of an input is then an `OutOfRange`, so a kernel that passes has a guard |
| `outputs` | One `{ name, init }` for each output. `name` is the field, or `result` |

The init of each kind:

| Kind | Init | Result `got` |
|---|---|---|
| `Own` | `Own` | `Own(items)`, one item for each invocation |
| `Scatter` | `Scatter(items)`, the starting items | `Scatter(items)` |
| `Append` | `Append({ start, capacity })` | `Append({ count, items, dropped })`. `dropped` is the number of pushes past the capacity |
| `Sum`, `SumWrap`, `Min`, `Max`, `Or` | `Bins(values)`, the starting values | `Bins(values)` |

The errors of a run:

| Error | Meaning |
|---|---|
| `Race(text)` | Two invocations write one index of a `Scatter` |
| `OutOfRange(text)` | A `Scatter` or a bin index past the end, or a read past the end of an input in a padded run |
| `Overflow(text)` | A `Sum` that wraps, or a Roc integer operation that crashes |
| `Mismatch(text)` | An init that does not fit the outputs: a missing name, an extra name, or the wrong kind |
| `Unsupported(text)` | A construct that the description cannot run |
| `Crashed(text)` | A Roc crash in the kernel |

```roc
place_buffers : Interp.Buffers
place_buffers = [{ name: "params", items: [Value.Fields([{ name: "n", value: Value.U32(5) }])] }, { name: "ranked", items: place_ranked.map(ranked_value) }]

u32s : List(U32) -> List(Value)
u32s = |xs| xs.map(|x| Value.U32(x))

# One output of a run of `count` invocations.
one : U32, Bool, Str, Interp.Init -> { count : U32, padded : Bool, outputs : List({ name : Str, init : Interp.Init }) }
one = |count, padded, name, init| { count, padded, outputs: [{ name, init }] }

expect {
	target = Scatter(u32s(List.repeat(7, 6)))
	Interp.run_outputs(Wgsl.describe(place), place_buffers, one(6, Bool.False, "result", target))
		== Ok([{ name: "result", got: Scatter(u32s([11, 13, 14, 10, 7, 12])) }])
}
```

`place_ranked`, `ranked_value` and `u32s` are the helpers of `tests/wgsl/main.roc`, and `Value` is `Interp.Value`. Entry 5 is past `n`, so index 4 keeps its item. The guard of the kernel holds in the padded run too.

## Limits

| Limit | Detail |
|---|---|
| No recursion | A function that reaches itself is refused. Write a loop |
| No lists | Read a `Wgsl.Buffer` with `at`, and pass a count in a buffer. `for` loops over ranges only |
| No tag unions | Use a `U32` code or a `Bool`. A `match` on a `Try` or a `?` is refused |
| No 64-bit numbers | `U64` and `F64` are refused. Annotate as `U32` or `F32` |
| Integer wrap | Integer `+`, `-` and `*` wrap in WGSL. On the CPU, Roc's checked operators crash on overflow. Use `plus_wrap`, `minus_wrap` and `times_wrap` where wrapping is the intent |
| Reads out of range | `Wgsl.Buffer.at` crashes in `Interp` on an index past the end. WGSL clamps the index instead, so guard the index in the kernel |
| Host values | A kernel cannot read a value from around it. Pass it in a buffer |
| Workgroup | 32 to 256, a multiple of 32. The default is 64 |

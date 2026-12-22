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
# The emitter walks the rows and regions of the description, not a tree: each node is one
# WGSL `let`, a loop is a WGSL `loop` with one `var` per slot, an exiting `match` or `if`
# is an `if` chain, and a helper row of the `graph` view is a WGSL function.
#
# Integer `+`, `-` and `*` wrap in WGSL. On the CPU, Roc's checked `+`, `-` and `*` crash on
# overflow, so a kernel gives the same result on both only where no such operation
# overflows; use `plus_wrap`, `minus_wrap` and `times_wrap` where wrapping is the intent.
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
	Kernel : {
		contract : U32,
		source : Str,
		entry : Str,
		workgroup : U32,
		bindings : List(Binding),
	}

	## One binding of group 0, in binding order.
	Binding : {
		slot : U32,
		access : [Read, ReadWrite, Surface],
		stride : U32,
	}

	## One binding with the names and types of its fields, for a packer.
	Slot : {
		slot : U32,
		name : Str,
		access : [Read, ReadWrite, Surface],
		stride : U32,
		fields : List({ name : Str, kind : [F32, I32, U32] }),
		scalar : Bool,
	}

	## The kernel and the layout of its bindings.
	Compiled : { kernel : Kernel, layout : List(Slot) }

	## Why a function is not a kernel. Every one names the construct.
	Error := [Unsupported(Str), BadType(Str), BadInterface(Str)].{
		is_eq : _

		to_str : Error -> Str
		to_str = |error| match error {
			Unsupported(why) => "unsupported: ${why}"
			BadType(why) => "bad type: ${why}"
			BadInterface(why) => "bad interface: ${why}"
		}
	}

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
	from_graph = |graph| {
		root = graph.root_row()
		(id_ty, inputs_ty) = match root.params {
			[first, second] => (first, second)
			_ => return Err(BadInterface("a kernel takes two parameters: a Wgsl.Id, then a record of Wgsl.Buffer fields"))
		}
		if !Wgsl.is_named(id_ty, "Wgsl.Id") {
			return Err(BadInterface("the first parameter of a kernel is a Wgsl.Id; this one is `${id_ty.name()}`"))
		}
		for row in graph.rows() {
			if row.recursive {
				return Err(Unsupported("a kernel cannot call a function that reaches itself, because WGSL has no recursion; write it as a loop"))
			}
		}
		inputs = Wgsl.input_slots(inputs_ty)?
		output = Wgsl.output_slot(root.result, inputs.len().to_u32_wrap())?
		structs = Wgsl.collect(graph, inputs, output)?
		globals = inputs.append(output).map(|slot| Wgsl.declare(slot, structs))
		helpers = graph.rows().keep_if(|row| row.id != root.id).map_try(|row| Wgsl.emit_function(graph, row, structs))?
		entry = Wgsl.emit_entry(graph, root, inputs, output, structs)?
		source = Str.join_with(
			[
				Str.join_with(structs.map(Wgsl.struct_decl), "\n"),
				Str.join_with(globals, "\n"),
				Str.join_with(helpers, "\n\n"),
				entry,
			].keep_if(|part| !part.is_empty()),
			"\n\n",
		)
		layout = inputs.append(output)
		Ok({
			kernel: {
				contract: 1,
				source: "${source}\n",
				entry: "main",
				workgroup: Wgsl.workgroup_size,
				bindings: layout.map(|slot| { slot: slot.slot, access: slot.access, stride: slot.stride }),
			},
			layout,
		})
	}

	# ---- Interface ----

	is_named : Code.Ty, Str -> Bool
	is_named = |ty, wanted| match ty {
		Named(name, _, _) => name == wanted
		_ => Bool.False
	}

	## The fields of a record type, through nominal wrappers.
	record_fields : Code.Ty -> Try(List({ name : Str, ty : Code.Ty }), [NotARecord])
	record_fields = |ty| match ty {
		Record(fields) => Ok(fields.map(|field| { name: field.name, ty: field.ty }))
		Named(_, _, backing) => Wgsl.record_fields(backing)
		_ => Err(NotARecord)
	}

	## One read-only binding per field of the second parameter, in field order.
	input_slots : Code.Ty -> Try(List(Slot), Error)
	input_slots = |ty| {
		fields = match Wgsl.record_fields(ty) {
			Ok(found) => found
			Err(_) => return Err(BadInterface("the second parameter of a kernel is a record of Wgsl.Buffer fields; this one is `${ty.name()}`"))
		}
		fields.map_with_index(|field, index| (field, index))
			.map_try(
				|(field, index)| match field.ty {
					Named("Wgsl.Buffer", [item], _) => Wgsl.item_slot(item, field.name, index.to_u32_wrap(), Read)
					_ => Err(BadInterface("`${field.name}` is an input of the kernel, so it is a Wgsl.Buffer; this one is `${field.ty.name()}`"))
				},
			)
	}

	## The result: a surface for `Wgsl.Rgba`, else one read_write buffer.
	output_slot : Code.Ty, U32 -> Try(Slot, Error)
	output_slot = |ty, slot|
		if Wgsl.is_named(ty, "Wgsl.Rgba") {
			Ok({ slot, name: "surface", access: Surface, stride: 0, fields: [], scalar: Bool.False })
		} else {
			Wgsl.item_slot(ty, "result", slot, ReadWrite)
		}

	## A buffer item: a scalar, or a record of 4-byte scalars with no padding.
	item_slot : Code.Ty, Str, U32, [Read, ReadWrite, Surface] -> Try(Slot, Error)
	item_slot = |ty, name, slot, access| match Wgsl.scalar_kind(ty) {
		Ok(kind) => Ok({ slot, name, access, stride: 4, fields: [{ name: "value", kind }], scalar: Bool.True })
		Err(_) => {
			fields = match Wgsl.record_fields(ty) {
				Ok(found) => found
				Err(_) => return Err(BadType("an item of `${name}` is an F32, I32, U32 or a record of them; this one is `${ty.name()}`"))
			}
			kinds = fields.map_try(
				|field| match Wgsl.scalar_kind(field.ty) {
					Ok(kind) => Ok({ name: field.name, kind })
					Err(_) => Err(BadType("the field `${field.name}` of an item of `${name}` is `${field.ty.name()}`; a buffer item holds only F32, I32 and U32"))
				},
			)?
			if kinds.is_empty() {
				return Err(BadType("an item of `${name}` has no fields"))
			}
			Ok({ slot, name, access, stride: 4 * kinds.len().to_u32_wrap(), fields: kinds, scalar: Bool.False })
		}
	}

	scalar_kind : Code.Ty -> Try([F32, I32, U32], [NotScalar])
	scalar_kind = |ty| match ty {
		F32 => Ok(F32)
		I32 => Ok(I32)
		U32 => Ok(U32)
		Named(_, _, backing) => Wgsl.scalar_kind(backing)
		_ => Err(NotScalar)
	}

	# ---- Types ----

	## One WGSL struct: the key of its fields and their WGSL types.
	Struct : { key : Str, name : Str, fields : List({ name : Str, wgsl : Str }) }

	## Every struct the kernel needs, nested ones first.
	collect : Code.Graph, List(Slot), Slot -> Try(List(Struct), Error)
	collect = |graph, inputs, output| {
		root = graph.root_row()
		buffer_items = inputs.map_try(|slot| Wgsl.slot_item(root, slot.name))?
		from_rows = graph.rows().fold_try(
			[],
			|acc, row| {
				own = if (row.id == root.id) [] else row.params.append(row.result)
				tys = List.concat(own, Wgsl.row_types(row, row.id == root.id))
				tys.fold_try(acc, |structs, ty| Wgsl.register(structs, ty))
			},
		)?
		start = List.concat(buffer_items, [List.first(root.params) ?? U32])
		with_out = if (output.access == Surface) start else start.append(root.result)
		with_out.fold_try(from_rows, |structs, ty| Wgsl.register(structs, ty))
	}

	## The item type of the input buffer `name`.
	slot_item : Code.Row, Str -> Try(Code.Ty, Error)
	slot_item = |root, name| {
		inputs = List.get(root.params, 1) ?? U32
		fields = Wgsl.record_fields(inputs) ?? []
		match fields.find_first(|field| field.name == name) {
			Ok({ ty: Named("Wgsl.Buffer", [item], _), name: _ }) => Ok(item)
			_ => Err(BadInterface("no input buffer `${name}`"))
		}
	}

	## The types of the values a row computes: each node's outputs, each region's
	## parameters. A buffer read off the inputs is not a value.
	row_types : Code.Row, Bool -> List(Code.Ty)
	row_types = |row, is_root|
		row.nodes.fold(
			[],
			|acc, node| match node.op {
				Switch(sw) => List.concat(acc, List.concat(sw.outputs, sw.joins.fold([], |params, join| List.concat(params, join.params))))
				Loop(loop) => List.concat(acc, List.concat(loop.outputs, loop.body.params))
				ForRange(loop) => List.concat(acc, loop.body.params)
				ForList(body) => List.concat(acc, body.params)
				And(_) | Or(_) => acc.append(Bool)
				Field(_) => match node.args {
					[Param(1)] if is_root => acc
					_ => acc.append(node.ty)
				}
				_ => if (Wgsl.is_named(node.ty, "Wgsl.Buffer")) acc else acc.append(node.ty)
			},
		)

	## Add the structs a type needs. A nominal is its backing; a tuple is a struct of
	## fields `t0`, `t1`, and so on.
	register : List(Struct), Code.Ty -> Try(List(Struct), Error)
	register = |structs, ty| match ty {
		Named("Wgsl.Buffer", _, _) => Ok(structs)
		Named(name, _, backing) => match backing {
			Record(_) => Wgsl.register_record(structs, Wgsl.short_name(name), backing)
			_ => Wgsl.register(structs, backing)
		}
		Record(_) => Wgsl.register_record(structs, "S", ty)
		Tuple(elems) => {
			fields = elems.map_with_index(|elem, index| { name: "t${index.to_str()}", ty: elem })
			Wgsl.register_fields(structs, "T", fields)
		}
		_ => Ok(structs)
	}

	register_record : List(Struct), Str, Code.Ty -> Try(List(Struct), Error)
	register_record = |structs, base, ty| match Wgsl.record_fields(ty) {
		Ok(fields) => Wgsl.register_fields(structs, base, fields)
		Err(_) => Ok(structs)
	}

	register_fields : List(Struct), Str, List({ name : Str, ty : Code.Ty }) -> Try(List(Struct), Error)
	register_fields = |structs, base, fields| {
		if fields.is_empty() {
			return Err(BadType("an empty record has no WGSL struct"))
		}
		nested = fields.fold_try(structs, |acc, field| Wgsl.register(acc, field.ty))?
		typed = fields.map_try(|field| Ok({ name: Wgsl.ident(field.name), wgsl: Wgsl.type_in(nested, field.ty)? }))?
		key = Wgsl.key_of(typed)
		if nested.any(|s| s.key == key) {
			Ok(nested)
		} else {
			name = Wgsl.fresh_name(nested, base)
			Ok(nested.append({ key, name, fields: typed }))
		}
	}

	key_of : List({ name : Str, wgsl : Str }) -> Str
	key_of = |fields| Str.join_with(fields.map(|field| "${field.name}:${field.wgsl}"), ",")

	fresh_name : List(Struct), Str -> Str
	fresh_name = |structs, base| {
		taken = |candidate| structs.any(|s| s.name == candidate)
		if base != "S" and base != "T" and !taken(base) and !Wgsl.is_reserved(base) {
			base
		} else {
			var $n = structs.len()
			while taken("${base}${$n.to_str()}") {
				$n = $n + 1
			}
			"${base}${$n.to_str()}"
		}
	}

	## The last part of a nominal's name: `FloatExp.Complex` is `Complex`.
	short_name : Str -> Str
	short_name = |name| match Str.split_on(name, ".").last() {
		Ok(last) => Wgsl.ident(last)
		Err(_) => "S"
	}

	## The WGSL type of a Roc type, once its structs are registered.
	type_in : List(Struct), Code.Ty -> Try(Str, Error)
	type_in = |structs, ty| match ty {
		F32 => Ok("f32")
		I32 => Ok("i32")
		U32 => Ok("u32")
		Bool => Ok("bool")
		Named("Wgsl.Buffer", _, _) => Err(BadType("a Wgsl.Buffer is a binding, not a value; read an item with `at`"))
		Named(_, _, backing) => Wgsl.type_in(structs, backing)
		Record(_) => {
			fields = Wgsl.record_fields(ty) ?? []
			typed = fields.map_try(|field| Ok({ name: Wgsl.ident(field.name), wgsl: Wgsl.type_in(structs, field.ty)? }))?
			Wgsl.struct_named(structs, Wgsl.key_of(typed))
		}
		Tuple(elems) => {
			typed = elems.map_with_index(|elem, index| (elem, index))
				.map_try(|(elem, index)| Ok({ name: "t${index.to_str()}", wgsl: Wgsl.type_in(structs, elem)? }))?
			Wgsl.struct_named(structs, Wgsl.key_of(typed))
		}
		F64 => Err(BadType("WGSL has no F64; annotate this as F32"))
		Dec => Err(BadType("Dec is 128-bit fixed point and no GPU has it; annotate this as F32"))
		I64 | U64 | I128 | U128 => Err(BadType("WGSL has no ${ty.name()}; use I32 or U32"))
		I8 | U8 | I16 | U16 => Err(BadType("WGSL has no ${ty.name()}; use I32 or U32"))
		Str => Err(BadType("WGSL has no strings"))
		ListOf(_) => Err(BadType("WGSL has no growable lists; read a Wgsl.Buffer instead"))
		Recursive(name) => Err(BadType("`${name}` reaches itself, and WGSL has no recursive type"))
		TagUnion(_) => Err(BadType("WGSL has no tag unions, so `${ty.name()}` has no WGSL type; a `?`, a `Try` or a tag needs one"))
		Opaque(name, _, _) => Err(BadType("`${name}` hides its fields, and WGSL needs them"))
		_ => Err(BadType("`${ty.name()}` has no WGSL type"))
	}

	struct_named : List(Struct), Str -> Try(Str, Error)
	struct_named = |structs, key| match structs.find_first(|s| s.key == key) {
		Ok(found) => Ok(found.name)
		Err(_) => Err(BadType("a record the translator did not register: ${key}"))
	}

	struct_decl : Struct -> Str
	struct_decl = |s| {
		fields = s.fields.map(|field| "\t${field.name} : ${field.wgsl},")
		"struct ${s.name} {\n${Str.join_with(fields, "\n")}\n}"
	}

	## A Roc name as a WGSL identifier: a reserved word gets a trailing `_`.
	ident : Str -> Str
	ident = |name| if (Wgsl.is_reserved(name)) "${name}_" else name

	is_reserved : Str -> Bool
	is_reserved = |name|
		[
			"alias",
			"array",
			"atomic",
			"bitcast",
			"bool",
			"break",
			"case",
			"const",
			"const_assert",
			"continue",
			"continuing",
			"default",
			"diagnostic",
			"discard",
			"else",
			"enable",
			"f16",
			"f32",
			"false",
			"fn",
			"for",
			"i32",
			"if",
			"let",
			"loop",
			"mat2x2",
			"override",
			"ptr",
			"requires",
			"return",
			"sampler",
			"struct",
			"switch",
			"true",
			"u32",
			"var",
			"vec2",
			"vec3",
			"vec4",
			"while",
			"NULL",
			"Self",
			"abstract",
			"active",
			"alignas",
			"alignof",
			"as",
			"asm",
			"async",
			"attribute",
			"auto",
			"await",
			"become",
			"cast",
			"catch",
			"class",
			"co_await",
			"co_return",
			"co_yield",
			"coherent",
			"column_major",
			"common",
			"compile",
			"compile_fragment",
			"concept",
			"const_cast",
			"consteval",
			"constexpr",
			"constinit",
			"crate",
			"debugger",
			"decltype",
			"delete",
			"demote",
			"demote_to_helper",
			"do",
			"dynamic_cast",
			"enum",
			"explicit",
			"export",
			"extends",
			"extern",
			"external",
			"fallthrough",
			"filter",
			"final",
			"finally",
			"friend",
			"from",
			"fxgroup",
			"get",
			"goto",
			"groupshared",
			"highp",
			"impl",
			"implements",
			"import",
			"inline",
			"instanceof",
			"interface",
			"layout",
			"lowp",
			"macro",
			"macro_rules",
			"match",
			"mediump",
			"meta",
			"mod",
			"module",
			"move",
			"mut",
			"mutable",
			"namespace",
			"new",
			"nil",
			"noexcept",
			"noinline",
			"nointerpolation",
			"non_coherent",
			"noncoherent",
			"noperspective",
			"null",
			"nullptr",
			"of",
			"operator",
			"package",
			"packoffset",
			"partition",
			"pass",
			"patch",
			"pixelfragment",
			"precise",
			"precision",
			"premerge",
			"priv",
			"protected",
			"pub",
			"public",
			"readonly",
			"ref",
			"regardless",
			"register",
			"reinterpret_cast",
			"require",
			"resource",
			"restrict",
			"self",
			"set",
			"shared",
			"sizeof",
			"smooth",
			"snorm",
			"static",
			"static_assert",
			"static_cast",
			"std",
			"subroutine",
			"super",
			"target",
			"template",
			"this",
			"thread_local",
			"throw",
			"trait",
			"try",
			"type",
			"typedef",
			"typeid",
			"typename",
			"typeof",
			"union",
			"unless",
			"unorm",
			"unsafe",
			"unsized",
			"use",
			"using",
			"varying",
			"virtual",
			"volatile",
			"wgsl",
			"where",
			"with",
			"writeonly",
			"yield",
			"main",
			"gid",
			"groups",
			"item",
			"size",
			"surface",
			"result",
		].contains(name)

	## The binding declaration of one slot. Inputs are `in_<name>`; the result is
	## `result` or `surface`.
	declare : Slot, List(Struct) -> Str
	declare = |slot, structs| {
		at = "@group(0) @binding(${slot.slot.to_str()})"
		item = Wgsl.slot_type(slot, structs)
		match slot.access {
			Read => "${at} var<storage, read> in_${slot.name} : array<${item}>;"
			ReadWrite => "${at} var<storage, read_write> result : array<${item}>;"
			Surface => "${at} var surface : texture_storage_2d<rgba8unorm, write>;"
		}
	}

	slot_type : Slot, List(Struct) -> Str
	slot_type = |slot, structs|
		if slot.scalar {
			match slot.fields {
				[{ kind, name: _ }] => Wgsl.kind_str(kind)
				_ => "u32"
			}
		} else {
			fields = slot.fields.map(|field| { name: Wgsl.ident(field.name), wgsl: Wgsl.kind_str(field.kind) })
			Wgsl.struct_named(structs, Wgsl.key_of(fields)) ?? "u32"
		}

	kind_str : [F32, I32, U32] -> Str
	kind_str = |kind| match kind {
		F32 => "f32"
		I32 => "i32"
		U32 => "u32"
	}

	# ---- Rows ----

	## What emitting a region knows.
	Ctx : {
		graph : Code.Graph,
		row : Code.Row,
		structs : List(Struct),
		root : Bool,
		output : [Buffer, Surface],
		indent : Str,
		on_value : [Output, Returns, Assign(U32)],
		loop : [NoLoop, InLoop({ node : U32, counted : Bool })],
		join : [NoJoin, InJoin(U32)],
	}

	## The `@compute` entry: the bounds test, the index, then the root row's body.
	emit_entry : Code.Graph, Code.Row, List(Slot), Slot, List(Struct) -> Try(Str, Error)
	emit_entry = |graph, root, _inputs, output, structs| {
		id_type = Wgsl.type_in(structs, List.first(root.params) ?? U32)?
		kind = if (output.access == Surface) Surface else Buffer
		ctx = { graph, row: root, structs, root: Bool.True, output: kind, indent: "\t", on_value: Output, loop: NoLoop, join: NoJoin }
		guard = match kind {
			Surface => ["\tlet size = textureDimensions(surface);", "\tif (item >= size.x * size.y) {", "\t\treturn;", "\t}"]
			Buffer => ["\tif (item >= arrayLength(&result)) {", "\t\treturn;", "\t}"]
		}
		grid = "\tlet item = gid.x + gid.y * (groups.x * ${Wgsl.workgroup_size.to_str()}u);"
		body = Wgsl.emit_region(ctx, root.body)?
		lines = List.concat(List.concat([grid].concat(guard), ["\tlet p0 = ${id_type}(item);"]), body)
		Ok("@compute @workgroup_size(${Wgsl.workgroup_size.to_str()})\nfn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {\n${Str.join_with(lines, "\n")}\n}")
	}

	## A helper row as a WGSL function `r<id>`.
	emit_function : Code.Graph, Code.Row, List(Struct) -> Try(Str, Error)
	emit_function = |graph, row, structs| {
		params = row.params.map_with_index(|ty, index| (ty, index))
			.map_try(
				|(ty, index)| match Wgsl.type_in(structs, ty) {
					Ok(wgsl) => Ok("p${index.to_str()} : ${wgsl}")
					Err(BadType(why)) if Wgsl.is_named(ty, "Wgsl.Buffer") => Err(Unsupported("a helper function takes a Wgsl.Buffer, and a WGSL function cannot take a binding; use Wgsl.compile_inline (${why})"))
					Err(error) => Err(error)
				},
			)?
		result = Wgsl.type_in(structs, row.result)?
		ctx = { graph, row, structs, root: Bool.False, output: Buffer, indent: "\t", on_value: Returns, loop: NoLoop, join: NoJoin }
		body = Wgsl.emit_region(ctx, row.body)?
		Ok("fn r${row.id.to_str()}(${Str.join_with(params, ", ")}) -> ${result} {\n${Str.join_with(body, "\n")}\n}")
	}

	## The statements of a region: its nodes, then its end. An exiting switch is
	## emitted by the `Branch` that ends its region.
	emit_region : Ctx, Code.Region -> Try(List(Str), Error)
	emit_region = |ctx, reg| {
		stmts = reg.nodes.fold_try(
			[],
			|acc, n| {
				node = ctx.row.node(n)
				if Wgsl.is_exiting(node) or Wgsl.is_buffer_read(ctx, n) {
					Ok(acc)
				} else {
					Ok(List.concat(acc, Wgsl.node_stmts(ctx, n, node)?))
				}
			},
		)?
		Ok(List.concat(stmts, Wgsl.end_stmts(ctx, reg.end)?))
	}

	is_exiting : Code.Node -> Bool
	is_exiting = |node| match node.op {
		Switch(sw) => sw.outputs.is_empty()
		_ => Bool.False
	}

	## A field of the root's second parameter: a binding, which has no WGSL value.
	is_buffer_read : Ctx, U32 -> Bool
	is_buffer_read = |ctx, n|
		ctx.root
			and (
				match ctx.row.node(n) {
					{ op: Field(_), args: [Param(1)], ty: _, speculatable: _ } => Bool.True
					_ => Bool.False
				}
			)

	## Whether a node's value is named `n<i>_0` (a node with outputs) or `n<i>`.
	has_outputs : Code.Node -> Bool
	has_outputs = |node| match node.op {
		Switch(_) | Loop(_) | ForRange(_) | ForList(_) | And(_) | Or(_) => Bool.True
		_ => Bool.False
	}

	## The WGSL text of a value a node reads.
	emit_val : Ctx, Code.Val -> Try(Str, Error)
	emit_val = |ctx, v| match v {
		Param(k) =>
			if ctx.root and k == 1 {
				Err(Unsupported("the inputs record is a set of bindings, not a value; read a field of it"))
			} else {
				Ok("p${k.to_str()}")
			}
		Node(n) => {
			node = ctx.row.node(n)
			if Wgsl.is_buffer_read(ctx, n) {
				Err(Unsupported("a Wgsl.Buffer is a binding, not a value; read an item with `at`"))
			} else if Wgsl.has_outputs(node) {
				Ok("n${n.to_str()}_0")
			} else {
				Ok("n${n.to_str()}")
			}
		}
		Out({ node, k }) => Ok("n${node.to_str()}_${k.to_str()}")
		Arg({ owner, k }) => Ok("a${owner.to_str()}_${k.to_str()}")
		Input(_) => Err(Unsupported("a value the kernel captures from around it has no WGSL form; pass it in a buffer"))
	}

	emit_vals : Ctx, List(Code.Val) -> Try(List(Str), Error)
	emit_vals = |ctx, vs| vs.map_try(|v| Wgsl.emit_val(ctx, v))

	ty_str : Ctx, Code.Ty -> Try(Str, Error)
	ty_str = |ctx, ty| Wgsl.type_in(ctx.structs, ty)

	deeper : Ctx -> Ctx
	deeper = |ctx| { ..ctx, indent: "${ctx.indent}\t" }

	## The statements of one node.
	node_stmts : Ctx, U32, Code.Node -> Try(List(Str), Error)
	node_stmts = |ctx, n, node| {
		i = ctx.indent
		name = "n${n.to_str()}"
		match node.op {
			Switch(sw) => Wgsl.value_switch(ctx, n, node, sw)
			Loop(loop) => Wgsl.general_loop(ctx, n, node, loop)
			ForRange(loop) => Wgsl.range_loop(ctx, n, node, loop)
			ForList(_) => Err(Unsupported("a `for` over a list: WGSL has no lists; loop over a range and read a Wgsl.Buffer"))
			And(regions) => Wgsl.emit_connective(ctx, n, node, regions, Bool.True)
			Or(regions) => Wgsl.emit_connective(ctx, n, node, regions, Bool.False)
			_ => {
				expr = Wgsl.emit_expr(ctx, node)?
				Ok(["${i}let ${name} = ${expr};"])
			}
		}
	}

	## The expression of a node with one output and no regions.
	emit_expr : Ctx, Code.Node -> Try(Str, Error)
	emit_expr = |ctx, node| match node.op {
		Lit(lit) => Wgsl.emit_literal(lit, node.ty)
		Prim(prim) => Wgsl.emit_prim(ctx, prim, node)
		Call(id) => {
			callee = ctx.graph.row(id)
			if callee.recursive {
				Err(Unsupported("a kernel cannot call a function that reaches itself, because WGSL has no recursion"))
			} else {
				Ok("r${id.to_str()}(${Str.join_with(Wgsl.emit_vals(ctx, node.args)?, ", ")})")
			}
		}
		Record(names) => {
			fields = Wgsl.record_fields(node.ty) ?? []
			values = Wgsl.emit_vals(ctx, node.args)?
			ordered = fields.map_try(
				|field| match names.find_first_index(|name| name == field.name) {
					Ok(at) => Ok(List.get(values, at) ?? "0")
					Err(_) => Err(BadType("a record with no value for `${field.name}`"))
				},
			)?
			Ok("${Wgsl.ty_str(ctx, node.ty)?}(${Str.join_with(ordered, ", ")})")
		}
		Tuple => Ok("${Wgsl.ty_str(ctx, node.ty)?}(${Str.join_with(Wgsl.emit_vals(ctx, node.args)?, ", ")})")
		Wrap(_) | Unwrap => match node.args {
			[only] => {
				_ = Wgsl.ty_str(ctx, node.ty)?
				Wgsl.emit_val(ctx, only)
			}
			_ => Err(Unsupported("a wrap of more than one value"))
		}
		Field(field) => match node.args {
			[only] => Ok("${Wgsl.emit_val(ctx, only)?}.${Wgsl.ident(field)}")
			_ => Err(Unsupported("a field read of more than one value"))
		}
		Index(position) => match node.args {
			[only] => Ok("${Wgsl.emit_val(ctx, only)?}.t${position.to_str()}")
			_ => Err(Unsupported("a tuple read of more than one value"))
		}
		Crash => Err(Unsupported("`crash` cannot run on a GPU"))
		Closure(_) | Lambda(_) => Err(Unsupported("a kernel cannot hold a function value; WGSL has none"))
		List => Err(Unsupported("WGSL has no growable lists; read a Wgsl.Buffer instead"))
		Item => Err(Unsupported("WGSL has no growable lists to read an item of; read a Wgsl.Buffer instead"))
		Tag(name) => Err(Unsupported("WGSL has no tag unions, so `${name}` has no WGSL form; use a U32 code or a Bool"))
		Payload(name, _) => Err(Unsupported("WGSL has no tag unions, so `${name}` has no payload to read; a `?` or a match on a Try needs one"))
		OptField(name) => Err(Unsupported("`${name}` may be absent, and WGSL has no form for a field that is not there"))
		Derived(method, _) => Err(Unsupported("`${method}` is derived by the compiler, and WGSL has no form for it"))
		Switch(_) | Loop(_) | ForRange(_) | ForList(_) | And(_) | Or(_) => Err(Unsupported("a statement where an expression was expected"))
	}

	## A switch with outputs: one `var` per output, then an `if` chain whose arms
	## assign them.
	value_switch : Ctx, U32, Code.Node, _ -> Try(List(Str), Error)
	value_switch = |ctx, n, node, sw| {
		decls = sw.outputs.map_with_index(|ty, k| (ty, k))
			.map_try(|(ty, k)| Ok("${ctx.indent}var n${n.to_str()}_${k.to_str()} : ${Wgsl.ty_str(ctx, ty)?};"))?
		arms = Wgsl.if_chain({ ..ctx, on_value: Assign(n) }, node, sw.arms)?
		Ok(List.concat(decls, arms))
	}

	## `if` arms for the keys of a switch: a Bool test, or a number against literals
	## with a `Default` arm last.
	if_chain : Ctx, Code.Node, List({ key : Code.Key, region : Code.Region }) -> Try(List(Str), Error)
	if_chain = |ctx, node, arms| {
		i = ctx.indent
		test = match node.args {
			[scrutinee] => Wgsl.emit_val(ctx, scrutinee)?
			_ => return Err(Unsupported("a switch with no scrutinee"))
		}
		inner = Wgsl.deeper(ctx)
		match arms {
			[{ key: Lit(Bool(Bool.False)), region: no }, { key: Lit(Bool(Bool.True)), region: yes }] => {
				yes_lines = Wgsl.emit_region(inner, yes)?
				no_lines = Wgsl.emit_region(inner, no)?
				Ok(List.concat(List.concat(List.concat(["${i}if (${test}) {"], yes_lines), ["${i}} else {"]), List.concat(no_lines, ["${i}}"])))
			}
			_ => {
				parts = arms.fold_try(
					{ lines: [], first: Bool.True },
					|acc, arm| {
						body = Wgsl.emit_region(inner, arm.region)?
						head = match arm.key {
							Lit(lit) => {
								value = Wgsl.emit_literal(lit, node.ty)?
								cond = "(${test} == ${Wgsl.literal_for(lit, value)})"
								if (acc.first) "${i}if ${cond} {" else "${i}} else if ${cond} {"
							}
							Default => if (acc.first) "${i}{" else "${i}} else {"
							Tag(name) => return Err(Unsupported("WGSL has no tag unions, so a match on `${name}` has no WGSL form; use a U32 code or a Bool"))
							Len(_) | AtLeast(_) => return Err(Unsupported("WGSL has no lists to match on"))
						}
						Ok({ lines: List.concat(List.concat(acc.lines, [head]), body), first: Bool.False })
					},
				)?
				Ok(List.concat(parts.lines, ["${i}}"]))
			}
		}
	}

	## A literal key is typed by the scrutinee; `literal` already wrote it.
	literal_for : Code.Lit, Str -> Str
	literal_for = |_lit, text| text

	## A general loop: a `var` per slot and per output, then `loop { body }`.
	general_loop : Ctx, U32, Code.Node, { body : Code.Region, outputs : List(Code.Ty) } -> Try(List(Str), Error)
	general_loop = |ctx, n, node, loop| {
		i = ctx.indent
		inits = Wgsl.emit_vals(ctx, node.args)?
		slots = List.map2(loop.body.params, inits, |ty, init| (ty, init)).map_with_index(|(ty, init), k| (ty, init, k))
			.map_try(|(ty, init, k)| Ok("${i}var a${n.to_str()}_${k.to_str()} : ${Wgsl.ty_str(ctx, ty)?} = ${init};"))?
		outs = Wgsl.output_vars(ctx, n, loop.outputs)?
		body = Wgsl.emit_region({ ..(Wgsl.deeper(ctx)), loop: InLoop({ node: n, counted: Bool.False }), join: NoJoin }, loop.body)?
		Ok(List.concat(List.concat(slots, outs), List.concat(List.concat(["${i}loop {"], body), ["${i}}"])))
	}

	## A counted loop: the index is slot 0, the end test is at the top of each turn,
	## and `continue` adds one to the index.
	range_loop : Ctx, U32, Code.Node, { inclusive : Bool, body : Code.Region } -> Try(List(Str), Error)
	range_loop = |ctx, n, node, loop| {
		i = ctx.indent
		(start, stop, inits) = match node.args {
			[a, b, .. as rest] => (Wgsl.emit_val(ctx, a)?, Wgsl.emit_val(ctx, b)?, Wgsl.emit_vals(ctx, rest)?)
			_ => return Err(Unsupported("a counted loop with no bounds"))
		}
		index_ty = Wgsl.ty_str(ctx, List.first(loop.body.params) ?? U32)?
		slot_tys = List.drop_first(loop.body.params, 1)
		slots = List.map2(slot_tys, inits, |ty, init| (ty, init)).map_with_index(|(ty, init), k| (ty, init, k + 1))
			.map_try(|(ty, init, k)| Ok("${i}var a${n.to_str()}_${k.to_str()} : ${Wgsl.ty_str(ctx, ty)?} = ${init};"))?
		outs = Wgsl.output_vars(ctx, n, slot_tys)?
		index = "a${n.to_str()}_0"
		op = if (loop.inclusive) "<=" else "<"
		done = inits.map_with_index(|_, k| "${i}\t\tn${n.to_str()}_${k.to_str()} = a${n.to_str()}_${(k + 1).to_str()};")
		exit = List.concat(List.concat(["${i}\tif (!(${index} ${op} ${stop})) {"], done), ["${i}\t\tbreak;", "${i}\t}"])
		body = Wgsl.emit_region({ ..(Wgsl.deeper(ctx)), loop: InLoop({ node: n, counted: Bool.True }), join: NoJoin }, loop.body)?
		head = List.concat(List.concat(List.concat(["${i}var ${index} : ${index_ty} = ${start};"], slots), outs), ["${i}loop {"])
		_ = index_ty
		Ok(List.concat(List.concat(head, exit), List.concat(body, ["${i}}"])))
	}

	output_vars : Ctx, U32, List(Code.Ty) -> Try(List(Str), Error)
	output_vars = |ctx, n, tys|
		tys.map_with_index(|ty, k| (ty, k))
			.map_try(|(ty, k)| Ok("${ctx.indent}var n${n.to_str()}_${k.to_str()} : ${Wgsl.ty_str(ctx, ty)?};"))

	## `and` and `or`: the first operand, then each region only while the result is
	## still open.
	emit_connective : Ctx, U32, Code.Node, List(Code.Region), Bool -> Try(List(Str), Error)
	emit_connective = |ctx, n, node, regions, is_and| {
		name = "n${n.to_str()}_0"
		first = match node.args {
			[only] => Wgsl.emit_val(ctx, only)?
			_ => return Err(Unsupported("an `and` or `or` with no first operand"))
		}
		test = if (is_and) name else "!${name}"
		nested = Wgsl.nest_operands(ctx, test, n, regions)?
		Ok(List.concat(["${ctx.indent}var ${name} : bool = ${first};"], nested))
	}

	## Each operand region inside the `if` of the one before it.
	nest_operands : Ctx, Str, U32, List(Code.Region) -> Try(List(Str), Error)
	nest_operands = |ctx, test, n, regions| match regions {
		[] => Ok([])
		[first, .. as rest] => {
			inner = { ..(Wgsl.deeper(ctx)), on_value: Assign(n) }
			body = Wgsl.emit_region(inner, first)?
			after = Wgsl.nest_operands(inner, test, n, rest)?
			Ok(List.concat(List.concat(["${ctx.indent}if (${test}) {"], body), List.concat(after, ["${ctx.indent}}"])))
		}
	}

	## The statements that end a region.
	end_stmts : Ctx, Code.End -> Try(List(Str), Error)
	end_stmts = |ctx, end| {
		i = ctx.indent
		match end {
			Value(values) => match ctx.on_value {
				Output => match values {
					[only] => Wgsl.emit_output(ctx, Wgsl.emit_val(ctx, only)?)
					_ => Err(Unsupported("a kernel returns one value"))
				}
				Returns => match values {
					[only] => Ok(["${i}return ${Wgsl.emit_val(ctx, only)?};"])
					_ => Err(Unsupported("a function returns one value"))
				}
				Assign(n) => Wgsl.emit_assign(ctx, "n${n.to_str()}", 0, values)
			}
			Return(value) =>
				if ctx.root {
					Wgsl.emit_output(ctx, Wgsl.emit_val(ctx, value)?)
				} else {
					Ok(["${i}return ${Wgsl.emit_val(ctx, value)?};"])
				}
			Continue(values) => match ctx.loop {
				InLoop({ node, counted }) => {
					first = if (counted) 1 else 0
					step = if (counted) ["${i}a${node.to_str()}_0 = a${node.to_str()}_0 + 1;"] else []
					assigned = Wgsl.emit_assign(ctx, "a${node.to_str()}", first, values)?
					Ok(List.concat(List.concat(assigned, step), ["${i}continue;"]))
				}
				NoLoop => Err(Unsupported("a `continue` outside a loop"))
			}
			Break(values) => match ctx.loop {
				InLoop({ node, counted: _ }) => {
					assigned = Wgsl.emit_assign(ctx, "n${node.to_str()}", 0, values)?
					Ok(List.concat(assigned, ["${i}break;"]))
				}
				NoLoop => Err(Unsupported("a `break` outside a loop"))
			}
			Jump({ join, args }) => match ctx.join {
				InJoin(owner) =>
					if join == 0 {
						Wgsl.emit_assign(ctx, "a${owner.to_str()}", 0, args)
					} else {
						Err(Unsupported("a branch with several joins"))
					}
				NoJoin => Err(Unsupported("a jump with no join"))
			}
			Branch(s) => Wgsl.emit_branch(ctx, s)
		}
	}

	## Assign values to `<prefix>_<first>`, `<prefix>_<first + 1>`, and so on, through
	## temporaries, so that a value that reads a target sees its old value.
	emit_assign : Ctx, Str, U64, List(Code.Val) -> Try(List(Str), Error)
	emit_assign = |ctx, prefix, first, values| {
		i = ctx.indent
		texts = Wgsl.emit_vals(ctx, values)?
		indexed = texts.map_with_index(|text, k| (text, k))
		temps = indexed.map(|(text, k)| "${i}let ${prefix}_t${k.to_str()} = ${text};")
		sets = indexed.map(|(_, k)| "${i}${prefix}_${(k + first).to_str()} = ${prefix}_t${k.to_str()};")
		Ok(List.concat(temps, sets))
	}

	## The root's result: written at the index, then the invocation ends.
	emit_output : Ctx, Str -> Try(List(Str), Error)
	emit_output = |ctx, value| {
		i = ctx.indent
		match ctx.output {
			Buffer => Ok(["${i}result[item] = ${value};", "${i}return;"])
			Surface => Ok(["${i}let px = ${value};", "${i}textureStore(surface, vec2<u32>(item % size.x, item / size.x), vec4<f32>(px.r, px.g, px.b, px.a));", "${i}return;"])
		}
	}

	## An exiting switch: one `var` per parameter of its join, the `if` chain, then
	## the join, which ends the region.
	emit_branch : Ctx, U32 -> Try(List(Str), Error)
	emit_branch = |ctx, s| {
		node = ctx.row.node(s)
		sw = match node.op {
			Switch(found) => found
			_ => return Err(Unsupported("a branch on a node that is not a switch"))
		}
		match sw.joins {
			[] => Wgsl.if_chain(ctx, node, sw.arms)
			[join] => {
				decls = join.params.map_with_index(|ty, k| (ty, k))
					.map_try(|(ty, k)| Ok("${ctx.indent}var a${s.to_str()}_${k.to_str()} : ${Wgsl.ty_str(ctx, ty)?};"))?
				arms = Wgsl.if_chain({ ..ctx, join: InJoin(s) }, node, sw.arms)?
				after = Wgsl.emit_region(ctx, join)?
				Ok(List.concat(List.concat(decls, arms), after))
			}
			_ => Err(Unsupported("a branch with several joins"))
		}
	}

	# ---- Literals and builtins ----

	emit_literal : Code.Lit, Code.Ty -> Try(Str, Error)
	emit_literal = |lit, ty| match lit {
		Frac(number, _) => Wgsl.float_lit(number.to_f32_wrap())
		Int(number, lit_ty) => Wgsl.int_lit(number, lit_ty)
		Bool(flag) => Ok(if (flag) "true" else "false")
		Numeral(n) => match ty {
			F32 => match F32.from_numeral(n) {
				Ok(f) => Wgsl.float_lit(f)
				Err(_) => Err(BadType("this numeral has no F32 value"))
			}
			I32 => match I32.from_numeral(n) {
				Ok(v) => Wgsl.int_lit(v.to_i128(), I32)
				Err(_) => Err(BadType("this numeral has no I32 value"))
			}
			U32 => match U32.from_numeral(n) {
				Ok(v) => Wgsl.int_lit(v.to_i128(), U32)
				Err(_) => Err(BadType("this numeral has no U32 value"))
			}
			_ => Err(BadType("a numeral of `${ty.name()}` has no WGSL form"))
		}
		Fixed(_) => Err(BadType("Dec is 128-bit fixed point and no GPU has it; annotate this literal as F32"))
		Str(_) => Err(BadType("WGSL has no strings"))
		Bytes(_) => Err(BadType("WGSL has no byte arrays; pass the bytes in a buffer"))
	}

	## An `F32` literal: the shortest text that reads back as the same `F32`.
	float_lit : F32 -> Try(Str, Error)
	float_lit = |f|
		if f.is_nan() or f.is_infinite() {
			Err(BadType("WGSL has no literal for NaN or infinity"))
		} else {
			text = f.to_str()
			if (text.starts_with("-")) Ok("(${text}f)") else Ok("${text}f")
		}

	int_lit : I128, Code.Ty -> Try(Str, Error)
	int_lit = |number, ty| match ty {
		I32 =>
			if number == -2147483648 {
				Ok("(-2147483647i - 1i)")
			} else if number < 0 {
				Ok("(${number.to_str()}i)")
			} else {
				Ok("${number.to_str()}i")
			}
		# U8 stands only as a shift amount, which WGSL takes as u32.
		U32 | U8 => Ok("${number.to_str()}u")
		_ => Err(BadType("WGSL has no ${ty.name()}; use I32 or U32"))
	}

	## One builtin call, by its owner and method; `Wgsl.Buffer.at` by its id.
	emit_prim : Ctx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, Code.Node -> Try(Str, Error)
	emit_prim = |ctx, p, node| {
		if p.id == Code.prim(Buffer.at) {
			return Wgsl.buffer_at(ctx, node)
		}
		# A result type WGSL lacks names the type, which says more than the method.
		_ = Wgsl.ty_str(ctx, node.ty)?
		args = Wgsl.emit_vals(ctx, node.args)?
		owner = p.owner
		method = p.method
		float = owner == "Num.F32"
		int = owner == "Num.I32" or owner == "Num.U32"
		infix = |sym| Ok("(${Str.join_with(args, " ${sym} ")})")
		call = |fname| Ok("${fname}(${Str.join_with(args, ", ")})")
		if owner == "Bool" {
			return match (method, args) {
				("not", [only]) => Ok("!(${only})")
				("is_eq", [first, .. as rest]) => Ok(rest.fold(first, |acc, arg| "(${acc} == ${arg})"))
				_ => Err(Unsupported("`Bool.${method}` has no WGSL form"))
			}
		}
		if !float and !int {
			return match owner {
				"Num.F64" | "Num.Dec" | "Num.I64" | "Num.U64" | "Num.I128" | "Num.U128" | "Num.I8" | "Num.U8" | "Num.I16" | "Num.U16" =>
					Err(BadType("`${owner}.${method}`: WGSL has only F32, I32 and U32 numbers"))
				_ => Err(Unsupported("`${owner}.${method}` has no WGSL form; a kernel calls builtins of F32, I32, U32 and Bool, and functions with bodies"))
			}
		}
		match method {
			# Checked integer math wraps in WGSL, where Roc on the CPU crashes on overflow.
			"plus" => infix("+")
			"minus" => infix("-")
			"times" => infix("*")
			"plus_wrap" => infix("+")
			"minus_wrap" => infix("-")
			"times_wrap" => infix("*")
			"div_by" => infix("/")
			"div_trunc_by" => if (float) Ok("trunc(${Str.join_with(args, " / ")})") else infix("/")
			"rem_by" => infix("%")
			"is_lt" => infix("<")
			"is_lte" => infix("<=")
			"is_gt" => infix(">")
			"is_gte" => infix(">=")
			"is_eq" => infix("==")
			"negate" => match args {
				[only] => Ok("-(${only})")
				_ => Err(Unsupported("`negate` of more than one value"))
			}
			"abs" | "min" | "max" | "sqrt" | "sin" | "cos" | "tan" | "asin" | "acos" | "atan" => call(method)
			"pow" => if (float) call("pow") else Err(Unsupported("integer `pow` has no WGSL form"))
			"is_nan" => match args {
				[only] => Ok("(${only} != ${only})")
				_ => Err(Unsupported("`is_nan` of more than one value"))
			}
			"is_zero" => match args {
				[only] => if (float) Ok("(${only} == 0.0f)") else Ok("(${only} == ${if (owner == "Num.I32") "0i" else "0u"})")
				_ => Err(Unsupported("`is_zero` of more than one value"))
			}
			"bitwise_and" => infix("&")
			"bitwise_or" => infix("|")
			"bitwise_xor" => infix("^")
			"bitwise_not" => match args {
				[only] => Ok("~(${only})")
				_ => Err(Unsupported("`bitwise_not` of more than one value"))
			}
			"shl_wrap" => Wgsl.emit_shift(args, "<<", Bool.False)
			"shr_wrap" => Wgsl.emit_shift(args, ">>", Bool.False)
			"shr_zf_wrap" => Wgsl.emit_shift(args, ">>", owner == "Num.I32")
			"to_bits" => call("bitcast<u32>")
			"from_bits" => call("bitcast<f32>")
			"to_f32" | "to_f32_wrap" => call("f32")
			"to_i32_wrap" => if (owner == "Num.U32") call("bitcast<i32>") else call("i32")
			"to_u32_wrap" => if (owner == "Num.I32") call("bitcast<u32>") else call("u32")
			"to_i32" | "to_u32" => match args {
				[only] => Ok(only)
				_ => Err(Unsupported("a conversion of more than one value"))
			}
			"pi" => Wgsl.float_lit(F32.pi)
			"e" => Wgsl.float_lit(F32.e)
			"tau" => Wgsl.float_lit(F32.tau)
			_ => Err(Unsupported("`${owner}.${method}` has no WGSL form in this translator"))
		}
	}

	## A shift: WGSL takes the amount as u32. `shr_zf_wrap` of an I32 shifts its bits
	## as a u32.
	emit_shift : List(Str), Str, Bool -> Try(Str, Error)
	emit_shift = |args, sym, zero_fill_signed| match args {
		[value, amount] =>
			if zero_fill_signed {
				Ok("bitcast<i32>(bitcast<u32>(${value}) ${sym} u32(${amount}))")
			} else {
				Ok("(${value} ${sym} u32(${amount}))")
			}
		_ => Err(Unsupported("a shift of other than two values"))
	}

	## `inputs.name.at(index)`: an index into the binding `in_<name>`.
	buffer_at : Ctx, Code.Node -> Try(Str, Error)
	buffer_at = |ctx, node| match node.args {
		[Node(b), index] =>
			match ctx.row.node(b) {
				{ op: Field(name), args: [Param(1)], ty: _, speculatable: _ } if ctx.root =>
					Ok("in_${name}[${Wgsl.emit_val(ctx, index)?}]")
				_ => Err(Unsupported("`at` reads a buffer that is a field of the kernel's inputs; a helper function cannot take one, so use Wgsl.compile_inline"))
			}
		_ => Err(Unsupported("`at` reads a buffer that is a field of the kernel's inputs; a helper function cannot take one, so use Wgsl.compile_inline"))
	}
}

expect Wgsl.float_lit(0.25) == Ok("0.25f")
expect Wgsl.float_lit(-2) == Ok("(-2f)")
expect Wgsl.float_lit(F32.infinity).is_err()
expect Wgsl.int_lit(-2147483648, I32) == Ok("(-2147483647i - 1i)")
expect Wgsl.int_lit(7, U32) == Ok("7u")
expect Wgsl.int_lit(7, I64).is_err()
expect Wgsl.ident("loop") == "loop_" and Wgsl.ident("zr") == "zr"
expect Wgsl.short_name("FloatExp.Complex") == "Complex"

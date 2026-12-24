# The layout of a kernel: its bindings, the WGSL structs and the WGSL type of a Roc type.
import Ident
import Refusal
import Ty

Layout :: {}.{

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

	## One binding with the layout of its items, for a packer. `name` is the WGSL variable
	## (`in_<field>`, `result` or `surface`) and `type_name` the WGSL type of one item (empty
	## for a surface). `fields` are the leaves of an item in layout order, which is by name.
	Slot : {
		slot : U32,
		name : Str,
		access : [Read, ReadWrite, Surface],
		role : [Input, Own, Scatter, AppendCount, AppendItems, Bins, Surface],
		atomic : [NotAtomic, AtomicU32, AtomicI32],
		stride : U32,
		type_name : Str,
		fields : List({ path : Str, kind : [F32, I32, U32], offset : U32 }),
		scalar : Bool,
	}

	## The kernel and the layout of its bindings.
	Compiled : { kernel : Kernel, layout : List(Slot) }

	## One Roc function as WGSL text, with the structs it needs and the WGSL types of its
	## parameters and result.
	Function : { source : Str, structs : Str, params : List(Str), result : Str }

	## One WGSL struct: the key of its Roc type, its name and its fields' WGSL types.
	Struct : { key : Str, name : Str, fields : List({ name : Str, wgsl : Str }) }

	## A struct before it has a name: the nominal types that have its fields.
	Found : { key : Str, nominals : List(Str), fields : List({ name : Str, ty : Code.Ty }) }

	## Every struct the kernel needs, nested ones first.
	collect : Code.Graph, List(Slot), Slot -> Try(List(Struct), Refusal)
	collect = |graph, inputs, output| {
		root = graph.root_row()
		buffer_items = inputs.map_try(|slot| Layout.slot_item(root, slot.name))?
		from_rows = graph.rows().fold_try(
			[],
			|acc, row| {
				own = if (row.id == root.id) [] else row.params.append(row.result)
				tys = List.concat(own, Layout.row_types(row, row.id == root.id))
				tys.fold_try(acc, |found, ty| Layout.register(found, ty))
			},
		)?
		start = List.concat(buffer_items, [List.first(root.params) ?? U32])
		with_out = if (output.access == Surface) start else start.append(root.result)
		Layout.name_structs(with_out.fold_try(from_rows, |found, ty| Layout.register(found, ty))?)
	}

	## The item type of the input buffer of the binding `name`.
	slot_item : Code.Row, Str -> Try(Code.Ty, Refusal)
	slot_item = |root, name| {
		inputs = List.get(root.params, 1) ?? U32
		fields = Ty.record_fields(inputs) ?? []
		match fields.find_first(|field| "in_${field.name}" == name) {
			Ok({ ty: Named("Wgsl.Buffer", [item], _), name: _ }) => Ok(item)
			_ => Err(BadInterface("no input buffer of the binding `${name}`"))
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
				_ => if (Ty.is_named(node.ty, "Wgsl.Buffer")) acc else acc.append(node.ty)
			},
		)

	## Add the structs a type needs. A nominal is its backing; a tuple is a struct of
	## fields `t0`, `t1`, and so on. Types with the same fields share one struct.
	register : List(Found), Code.Ty -> Try(List(Found), Refusal)
	register = |found, ty| match ty {
		Named("Wgsl.Buffer", _, _) => Ok(found)
		Named(name, _, backing) => match backing {
			Record(_) => Layout.register_fields(found, [name], Ty.record_fields(backing) ?? [])
			_ => Layout.register(found, backing)
		}
		Record(_) => Layout.register_fields(found, [], Ty.record_fields(ty) ?? [])
		Tuple(elems) => Layout.register_fields(found, [], Layout.tuple_fields(elems))
		_ => Ok(found)
	}

	register_fields : List(Found), List(Str), List({ name : Str, ty : Code.Ty }) -> Try(List(Found), Refusal)
	register_fields = |found, nominals, fields| {
		if fields.is_empty() {
			return Err(BadType("an empty record has no WGSL struct"))
		}
		nested = fields.fold_try(found, |acc, field| Layout.register(acc, field.ty))?
		key = Layout.signature_of(fields)?
		if nested.any(|s| s.key == key) {
			Ok(nested.map(|s| if (s.key == key) { ..s, nominals: List.concat(s.nominals, nominals) } else s))
		} else {
			Ok(nested.append({ key, nominals, fields }))
		}
	}

	tuple_fields : List(Code.Ty) -> List({ name : Str, ty : Code.Ty })
	tuple_fields = |elems| elems.map_with_index(|elem, index| { name: "t${index.to_str()}", ty: elem })

	## The structure of a type, by field names and leaf types. It does not depend on the
	## names of the structs, so it is the key of a struct and the input of its hash.
	signature : Code.Ty -> Try(Str, Refusal)
	signature = |ty| match ty {
		Named("Wgsl.Buffer", _, _) => Layout.type_in([], ty)
		Named(_, _, backing) => Layout.signature(backing)
		Record(_) => Layout.signature_of(Ty.record_fields(ty) ?? [])
		Tuple(elems) => Layout.signature_of(Layout.tuple_fields(elems))
		_ => Layout.type_in([], ty)
	}

	signature_of : List({ name : Str, ty : Code.Ty }) -> Try(Str, Refusal)
	signature_of = |fields| {
		parts = fields.map_try(|field| Ok("${field.name}:${Layout.signature(field.ty)?}"))?
		Ok("{${Str.join_with(parts, ",")}}")
	}

	## Give each struct a name that does not depend on the order of the types: the short
	## name of its nominal, `Module_Name` when two structs have one short name, or `S_` and
	## the hash of its key for a record with no nominal.
	name_structs : List(Found) -> Try(List(Struct), Refusal)
	name_structs = |found| {
		full = found.map(|s| { key: s.key, nominal: Layout.pick_nominal(s.nominals) })
		short = full.map(
			|s| match s.nominal {
				Ok(nominal) => Layout.short_name(nominal)
				Err(_) => "S_${Layout.hex8(Layout.fnv1a(s.key))}"
			},
		)
		qualified = List.map2(
			full,
			short,
			|s, name| match s.nominal {
				Ok(nominal) if short.count_if(|other| other == name) > 1 => Ident.ident(Str.join_with(Str.split_on(nominal, "."), "_"))
				_ => name
			},
		)
		unnamed = List.map2(
			full,
			qualified,
			|s, name| {
				unique = if (qualified.count_if(|other| other == name) > 1) "${name}_${Layout.hex8(Layout.fnv1a(s.key))}" else name
				{ key: s.key, name: unique, fields: [] }
			},
		)
		List.map2(found, unnamed, |s, named| (s, named)).map_try(
			|(s, named)| {
				fields = s.fields.map_try(|field| Ok({ name: Ident.ident(field.name), wgsl: Layout.type_in(unnamed, field.ty)? }))?
				Ok({ ..named, fields })
			},
		)
	}

	## The nominal that names a struct: the first by name, one of the `wgsl` package
	## only when there is no other.
	pick_nominal : List(Str) -> Try(Str, [NoNominal])
	pick_nominal = |nominals| {
		others = nominals.keep_if(|name| !name.starts_with("Wgsl."))
		from = if (others.is_empty()) nominals else others
		match from {
			[first, .. as rest] => Ok(rest.fold(first, |best, name| if (Layout.before(name, best)) name else best))
			[] => Err(NoNominal)
		}
	}

	## Whether `a` sorts before `b`, byte by byte.
	before : Str, Str -> Bool
	before = |a, b| {
		left = a.to_utf8()
		right = b.to_utf8()
		var $at = 0
		while $at < left.len() and $at < right.len() {
			x = left.get($at) ?? 0
			y = right.get($at) ?? 0
			if x != y {
				return x < y
			}
			$at = $at + 1
		}
		left.len() < right.len()
	}

	## The 32-bit FNV-1a hash of the bytes of `text`.
	fnv1a : Str -> U32
	fnv1a = |text| text.to_utf8().fold(2166136261, |hash, byte| hash.bitwise_xor(byte.to_u32()).times_wrap(16777619))

	## Eight lower-case hex digits.
	hex8 : U32 -> Str
	hex8 = |n| {
		digits = "0123456789abcdef".to_utf8()
		Str.from_utf8_lossy([28, 24, 20, 16, 12, 8, 4, 0].map(|shift| digits.get(n.shr_zf_wrap(shift).bitwise_and(15).to_u64()) ?? 0))
	}

	## The last part of a nominal's name: `FloatExp.Complex` is `Complex`.
	short_name : Str -> Str
	short_name = |name| match Str.split_on(name, ".").last() {
		Ok(last) => Ident.ident(last)
		Err(_) => Ident.ident(name)
	}

	## The WGSL type of a Roc type, once its structs are registered.
	type_in : List(Struct), Code.Ty -> Try(Str, Refusal)
	type_in = |structs, ty| match ty {
		F32 => Ok("f32")
		I32 => Ok("i32")
		U32 => Ok("u32")
		Bool => Ok("bool")
		Named("Wgsl.Buffer", _, _) => Err(BadType("a Wgsl.Buffer is a binding, not a value; read an item with `at`"))
		Named(_, _, backing) => Layout.type_in(structs, backing)
		Record(_) | Tuple(_) => Layout.struct_named(structs, Layout.signature(ty)?)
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

	struct_named : List(Struct), Str -> Try(Str, Refusal)
	struct_named = |structs, key| match structs.find_first(|s| s.key == key) {
		Ok(found) => Ok(found.name)
		Err(_) => Err(BadType("a record the translator did not register: ${key}"))
	}

	struct_decl : Struct -> Str
	struct_decl = |s| {
		fields = s.fields.map(|field| "\t${field.name} : ${field.wgsl},")
		"struct ${s.name} {\n${Str.join_with(fields, "\n")}\n}"
	}

	## The binding declaration of one slot.
	declare : Slot -> Str
	declare = |slot| {
		at = "@group(0) @binding(${slot.slot.to_str()})"
		match slot.access {
			Read => "${at} var<storage, read> ${slot.name} : array<${slot.type_name}>;"
			ReadWrite => "${at} var<storage, read_write> ${slot.name} : array<${slot.type_name}>;"
			Surface => "${at} var ${slot.name} : texture_storage_2d<rgba8unorm, write>;"
		}
	}

}

expect Layout.short_name("FloatExp.Complex") == "Complex"
expect Layout.fnv1a("a") == 0xe40c292c and Layout.hex8(0x00ab0f19) == "00ab0f19"
expect Layout.before("A.Body", "B.Body") and Layout.before("Ab", "Abc") and !Layout.before("b", "a")
expect Layout.pick_nominal(["Wgsl.Id", "Zed"]) == Ok("Zed") and Layout.pick_nominal(["b.Body", "a.Body"]) == Ok("a.Body") and Layout.pick_nominal(["Wgsl.Id"]) == Ok("Wgsl.Id")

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

	## One WGSL struct: the key of its fields and their WGSL types.
	Struct : { key : Str, name : Str, fields : List({ name : Str, wgsl : Str }) }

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
				tys.fold_try(acc, |structs, ty| Layout.register(structs, ty))
			},
		)?
		start = List.concat(buffer_items, [List.first(root.params) ?? U32])
		with_out = if (output.access == Surface) start else start.append(root.result)
		with_out.fold_try(from_rows, |structs, ty| Layout.register(structs, ty))
	}

	## The item type of the input buffer `name`.
	slot_item : Code.Row, Str -> Try(Code.Ty, Refusal)
	slot_item = |root, name| {
		inputs = List.get(root.params, 1) ?? U32
		fields = Ty.record_fields(inputs) ?? []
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
				_ => if (Ty.is_named(node.ty, "Wgsl.Buffer")) acc else acc.append(node.ty)
			},
		)

	## Add the structs a type needs. A nominal is its backing; a tuple is a struct of
	## fields `t0`, `t1`, and so on.
	register : List(Struct), Code.Ty -> Try(List(Struct), Refusal)
	register = |structs, ty| match ty {
		Named("Wgsl.Buffer", _, _) => Ok(structs)
		Named(name, _, backing) => match backing {
			Record(_) => Layout.register_record(structs, Layout.short_name(name), backing)
			_ => Layout.register(structs, backing)
		}
		Record(_) => Layout.register_record(structs, "S", ty)
		Tuple(elems) => {
			fields = elems.map_with_index(|elem, index| { name: "t${index.to_str()}", ty: elem })
			Layout.register_fields(structs, "T", fields)
		}
		_ => Ok(structs)
	}

	register_record : List(Struct), Str, Code.Ty -> Try(List(Struct), Refusal)
	register_record = |structs, base, ty| match Ty.record_fields(ty) {
		Ok(fields) => Layout.register_fields(structs, base, fields)
		Err(_) => Ok(structs)
	}

	register_fields : List(Struct), Str, List({ name : Str, ty : Code.Ty }) -> Try(List(Struct), Refusal)
	register_fields = |structs, base, fields| {
		if fields.is_empty() {
			return Err(BadType("an empty record has no WGSL struct"))
		}
		nested = fields.fold_try(structs, |acc, field| Layout.register(acc, field.ty))?
		typed = fields.map_try(|field| Ok({ name: Ident.ident(field.name), wgsl: Layout.type_in(nested, field.ty)? }))?
		key = Layout.key_of(typed)
		if nested.any(|s| s.key == key) {
			Ok(nested)
		} else {
			name = Layout.fresh_name(nested, base)
			Ok(nested.append({ key, name, fields: typed }))
		}
	}

	key_of : List({ name : Str, wgsl : Str }) -> Str
	key_of = |fields| Str.join_with(fields.map(|field| "${field.name}:${field.wgsl}"), ",")

	fresh_name : List(Struct), Str -> Str
	fresh_name = |structs, base| {
		taken = |candidate| structs.any(|s| s.name == candidate)
		if base != "S" and base != "T" and !taken(base) and !Ident.is_reserved(base) {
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
		Ok(last) => Ident.ident(last)
		Err(_) => "S"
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
		Record(_) => {
			fields = Ty.record_fields(ty) ?? []
			typed = fields.map_try(|field| Ok({ name: Ident.ident(field.name), wgsl: Layout.type_in(structs, field.ty)? }))?
			Layout.struct_named(structs, Layout.key_of(typed))
		}
		Tuple(elems) => {
			typed = elems.map_with_index(|elem, index| (elem, index))
				.map_try(|(elem, index)| Ok({ name: "t${index.to_str()}", wgsl: Layout.type_in(structs, elem)? }))?
			Layout.struct_named(structs, Layout.key_of(typed))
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

	## The binding declaration of one slot. Inputs are `in_<name>`; the result is
	## `result` or `surface`.
	declare : Slot, List(Struct) -> Str
	declare = |slot, structs| {
		at = "@group(0) @binding(${slot.slot.to_str()})"
		item = Layout.slot_type(slot, structs)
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
				[{ kind, name: _ }] => Layout.kind_str(kind)
				_ => "u32"
			}
		} else {
			fields = slot.fields.map(|field| { name: Ident.ident(field.name), wgsl: Layout.kind_str(field.kind) })
			Layout.struct_named(structs, Layout.key_of(fields)) ?? "u32"
		}

	kind_str : [F32, I32, U32] -> Str
	kind_str = |kind| match kind {
		F32 => "f32"
		I32 => "i32"
		U32 => "u32"
	}
}

expect Layout.short_name("FloatExp.Complex") == "Complex"

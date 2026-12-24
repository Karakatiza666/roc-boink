# The parameters and the result of a kernel as bindings.
import Layout
import Refusal
import Ty

Interface :: {}.{

	## One read-only binding per field of the second parameter, in field order.
	input_slots : Code.Ty -> Try(List(Layout.Slot), Refusal)
	input_slots = |ty| {
		fields = match Ty.record_fields(ty) {
			Ok(found) => found
			Err(_) => return Err(BadInterface("the second parameter of a kernel is a record of Wgsl.Buffer fields; this one is `${ty.name()}`"))
		}
		fields.map_with_index(|field, index| (field, index))
			.map_try(
				|(field, index)| match field.ty {
					Named("Wgsl.Buffer", [item], _) => Interface.item_slot(item, field.name, index.to_u32_wrap(), Read)
					_ => Err(BadInterface("`${field.name}` is an input of the kernel, so it is a Wgsl.Buffer; this one is `${field.ty.name()}`"))
				},
			)
	}

	## The outputs of a result type: one item (`Wgsl.Own` of it is the same), or the
	## `Wgsl.Own` fields of a record, in name order.
	Outputs : [Whole(Code.Ty), Several(List({ name : Str, item : Code.Ty }))]

	outputs_of : Code.Ty -> Try(Outputs, Refusal)
	outputs_of = |ty| {
		match Ty.own_item(ty) {
			Ok(item) => return Ok(Whole(item))
			Err(_) => {}
		}
		fields = Ty.record_fields(ty) ?? []
		if !fields.any(|field| Ty.own_item(field.ty).is_ok()) {
			return Ok(Whole(ty))
		}
		outputs = fields.map_try(
			|field| match Ty.own_item(field.ty) {
				Ok(item) => Ok({ name: field.name, item })
				Err(_) => Err(BadInterface("the field `${field.name}` of a kernel with several outputs is `${field.ty.name()}`; write Wgsl.Own(${field.ty.name()})"))
			},
		)?
		Ok(Several(outputs))
	}

	## The bindings of the result from the binding `first`: a surface for `Wgsl.Rgba`, else
	## one read_write buffer for each output.
	output_slots : Outputs, U32 -> Try(List(Layout.Slot), Refusal)
	output_slots = |outputs, first| match outputs {
		Whole(ty) =>
			if Ty.is_named(ty, "Wgsl.Rgba") {
				Ok([{ slot: first, name: "surface", access: Surface, role: Surface, atomic: NotAtomic, stride: 0, type_name: "", fields: [], scalar: Bool.False }])
			} else {
				Ok([Interface.item_slot(ty, "result", first, ReadWrite)?])
			}
		Several(fields) =>
			fields.map_with_index(|field, index| (field, index))
				.map_try(|(field, index)| Interface.item_slot(field.item, "out_${field.name}", first + index.to_u32_wrap(), ReadWrite))
	}

	## A buffer item: an F32, I32 or U32, or a record or tuple of them, of Bools and of
	## such records and tuples. Each leaf is 4 bytes, so std430 adds no padding. A `Read`
	## slot is an input, `in_<name>`; another is the result. `type_name` waits for the structs.
	item_slot : Code.Ty, Str, U32, [Read, ReadWrite, Surface] -> Try(Layout.Slot, Refusal)
	item_slot = |ty, name, slot, access| {
		(binding, role) = if (access == Read) ("in_${name}", Input) else (name, Own)
		empty = { slot, name: binding, access, role, atomic: NotAtomic, stride: 4, type_name: "", fields: [], scalar: Bool.True }
		if Ty.own_item(ty).is_ok() {
			return Err(BadType("an item of `${name}` is a Wgsl.Own; Own is a whole output of a kernel"))
		}
		refused = BadType("an item of `${name}` is an F32, I32, U32 or a record or tuple of them and of Bools; this one is `${ty.name()}`")
		match Ty.scalar_kind(ty) {
			Ok(Bool) => Err(refused)
			Ok(kind) => Ok({ ..empty, fields: [{ path: "value", kind, offset: 0 }] })
			Err(_) => {
				members = match Ty.members(ty) {
					Ok(found) => found
					Err(_) => return Err(refused)
				}
				found = Interface.leaves(members, name, "", [])?
				if found.is_empty() {
					return Err(BadType("an item of `${name}` has no fields"))
				}
				Ok({ ..empty, stride: 4 * found.len().to_u32_wrap(), fields: found, scalar: Bool.False })
			}
		}
	}

	## The leaves of the fields of an item, depth first, so in layout order. A path is
	## the field names from the item down, joined by `.`.
	leaves : List({ name : Str, ty : Code.Ty }), Str, Str, List({ path : Str, kind : [F32, I32, U32, Bool], offset : U32 }) -> Try(List({ path : Str, kind : [F32, I32, U32, Bool], offset : U32 }), Refusal)
	leaves = |members, item, prefix, found| members.fold_try(
		found,
		|acc, field| {
			path = "${prefix}${field.name}"
			match Ty.scalar_kind(field.ty) {
				Ok(kind) => Ok(acc.append({ path, kind, offset: 4 * acc.len().to_u32_wrap() }))
				Err(_) => match Ty.members(field.ty) {
					Ok(inner) => Interface.leaves(inner, item, "${path}.", acc)
					Err(_) => Err(BadType("the field `${path}` of an item of `${item}` is `${field.ty.name()}`; a buffer item holds only F32, I32, U32, Bool and records or tuples of them"))
				}
			}
		},
	)

	## The layout of an item type with no kernel: binding 0, read, with no name.
	layout_of : Code.Ty -> Try(Layout.Slot, Refusal)
	layout_of = |ty| {
		slot = Interface.item_slot(ty, "item", 0, Read)?
		structs = Layout.name_structs(Layout.register([], ty)?)?
		Ok({ ..slot, name: "", type_name: Layout.stored(structs, ty)? })
	}

	## The WGSL structs of item types, as a kernel declares them (with the `_s` struct and
	## the functions of a struct with a Bool): hand-written WGSL that shares a buffer with a
	## kernel puts this text first.
	struct_text : List(Code.Ty) -> Try(Str, Refusal)
	struct_text = |tys| {
		found = tys.fold_try(
			[],
			|acc, ty| {
				_ = Interface.item_slot(ty, "item", 0, Read)?
				Layout.register(acc, ty)
			},
		)?
		structs = Layout.name_structs(found)?
		Ok(Str.join_with(structs.map(|s| "${Layout.struct_decl(structs, s)}\n"), ""))
	}
}

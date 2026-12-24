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

	## The result: a surface for `Wgsl.Rgba`, else one read_write buffer.
	output_slot : Code.Ty, U32 -> Try(Layout.Slot, Refusal)
	output_slot = |ty, slot|
		if Ty.is_named(ty, "Wgsl.Rgba") {
			Ok({ slot, name: "surface", access: Surface, role: Surface, atomic: NotAtomic, stride: 0, type_name: "", fields: [], scalar: Bool.False })
		} else {
			Interface.item_slot(ty, "result", slot, ReadWrite)
		}

	## A buffer item: a scalar, or a record of 4-byte scalars with no padding. A `Read` slot
	## is an input, `in_<name>`; another is the result. `type_name` waits for the structs.
	item_slot : Code.Ty, Str, U32, [Read, ReadWrite, Surface] -> Try(Layout.Slot, Refusal)
	item_slot = |ty, name, slot, access| {
		(binding, role) = if (access == Read) ("in_${name}", Input) else (name, Own)
		empty = { slot, name: binding, access, role, atomic: NotAtomic, stride: 4, type_name: "", fields: [], scalar: Bool.True }
		match Ty.scalar_kind(ty) {
			Ok(kind) => Ok({ ..empty, fields: [{ path: "value", kind, offset: 0 }] })
			Err(_) => {
				fields = match Ty.record_fields(ty) {
					Ok(found) => found
					Err(_) => return Err(BadType("an item of `${name}` is an F32, I32, U32 or a record of them; this one is `${ty.name()}`"))
				}
				leaves = fields.map_with_index(|field, index| (field, index)).map_try(
					|(field, index)| match Ty.scalar_kind(field.ty) {
						Ok(kind) => Ok({ path: field.name, kind, offset: 4 * index.to_u32_wrap() })
						Err(_) => Err(BadType("the field `${field.name}` of an item of `${name}` is `${field.ty.name()}`; a buffer item holds only F32, I32 and U32"))
					},
				)?
				if leaves.is_empty() {
					return Err(BadType("an item of `${name}` has no fields"))
				}
				Ok({ ..empty, stride: 4 * leaves.len().to_u32_wrap(), fields: leaves, scalar: Bool.False })
			}
		}
	}

	## The layout of an item type with no kernel: binding 0, read, with no name.
	layout_of : Code.Ty -> Try(Layout.Slot, Refusal)
	layout_of = |ty| {
		slot = Interface.item_slot(ty, "item", 0, Read)?
		structs = Layout.name_structs(Layout.register([], ty)?)?
		Ok({ ..slot, name: "", type_name: Layout.type_in(structs, ty)? })
	}

	## The WGSL structs of item types, as a kernel declares them: hand-written WGSL that
	## shares a buffer with a kernel puts this text first.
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
		Ok(Str.join_with(structs.map(|s| "${Layout.struct_decl(s)}\n"), ""))
	}
}

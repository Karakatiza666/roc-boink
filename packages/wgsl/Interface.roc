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
			Ok({ slot, name: "surface", access: Surface, stride: 0, fields: [], scalar: Bool.False })
		} else {
			Interface.item_slot(ty, "result", slot, ReadWrite)
		}

	## A buffer item: a scalar, or a record of 4-byte scalars with no padding.
	item_slot : Code.Ty, Str, U32, [Read, ReadWrite, Surface] -> Try(Layout.Slot, Refusal)
	item_slot = |ty, name, slot, access| match Ty.scalar_kind(ty) {
		Ok(kind) => Ok({ slot, name, access, stride: 4, fields: [{ name: "value", kind }], scalar: Bool.True })
		Err(_) => {
			fields = match Ty.record_fields(ty) {
				Ok(found) => found
				Err(_) => return Err(BadType("an item of `${name}` is an F32, I32, U32 or a record of them; this one is `${ty.name()}`"))
			}
			kinds = fields.map_try(
				|field| match Ty.scalar_kind(field.ty) {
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
}

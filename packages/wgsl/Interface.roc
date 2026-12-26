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

	## One output: its field (`result` for a whole result), its kind and its item.
	Out : { name : Str, kind : Ty.Kind, item : Code.Ty }

	## The outputs of a result type: a surface, one output (a plain item is `Wgsl.Own` of
	## it), or the output-kind fields of a record, in name order.
	Outputs : [Surface, Whole(Out), Several(List(Out))]

	outputs_of : Code.Ty -> Try(Outputs, Refusal)
	outputs_of = |ty| {
		if Ty.is_named(ty, "Wgsl.Rgba") {
			return Ok(Surface)
		}
		match Ty.out_kind(ty) {
			Ok((kind, item)) => return Ok(Whole({ name: "result", kind, item }))
			Err(_) => {}
		}
		fields = Ty.record_fields(ty) ?? []
		if !fields.any(|field| Ty.out_kind(field.ty).is_ok()) {
			return Ok(Whole({ name: "result", kind: Own, item: ty }))
		}
		outputs = fields.map_try(
			|field| match Ty.out_kind(field.ty) {
				Ok((kind, item)) => Ok({ name: field.name, kind, item })
				Err(_) => Err(BadInterface("the field `${field.name}` of a kernel with several outputs is `${field.ty.name()}`; write Wgsl.Own(${field.ty.name()})"))
			},
		)?
		Ok(Several(outputs))
	}

	## A binding of the result and the item type of its buffer.
	Result : { slot : Layout.Slot, item : Code.Ty }

	## The bindings of the result from the binding `first`, in name order: a surface, or one
	## read_write buffer for each output, and a counter before the items of an `Append`.
	output_slots : Outputs, U32 -> Try(List(Result), Refusal)
	output_slots = |outputs, first| match outputs {
		Surface => Ok([{ slot: { slot: first, name: "surface", access: Surface, role: Surface, atomic: NotAtomic, stride: 0, type_name: "", fields: [], scalar: Bool.False }, item: U32 }])
		Whole(out) => Interface.kind_slots(out, "result", "count", first)
		Several(outs) => {
			found = outs.fold_try(
				[],
				|acc, out| Ok(acc.concat(Interface.kind_slots(out, "out_${out.name}", "out_${out.name}_count", first + acc.len().to_u32_wrap())?)),
			)?
			names = found.map(|r| r.slot.name)
			match names.find_first(|name| names.count_if(|other| other == name) > 1) {
				Ok(twice) => Err(BadInterface("two outputs of the kernel bind `${twice}`: the counter of an Append `x` is `out_x_count`; rename a field"))
				Err(_) => Ok(found)
			}
		}
	}

	## The bindings of one output: `binding` holds the items, `counter` the count of an `Append`.
	kind_slots : Out, Str, Str, U32 -> Try(List(Result), Refusal)
	kind_slots = |out, binding, counter, at| {
		items = |role| Interface.item_slot(out.item, binding, at, ReadWrite).map_ok(|slot| [{ slot: { ..slot, role }, item: out.item }])
		match out.kind {
			Own => items(Own)
			Scatter => items(Scatter)
			Append => {
				count = { slot: at, name: counter, access: ReadWrite, role: AppendCount, atomic: AtomicU32, stride: 4, type_name: "atomic<u32>", fields: [{ path: "value", kind: U32, offset: 0 }], scalar: Bool.True }
				listed = Interface.item_slot(out.item, binding, at + 1, ReadWrite)?
				Ok([{ slot: count, item: U32 }, { slot: { ..listed, role: AppendItems }, item: out.item }])
			}
			Sum | SumWrap | Min | Max | Or => {
				(atomic, wgsl) = match Ty.scalar_kind(out.item) {
					Ok(U32) => (AtomicU32, "atomic<u32>")
					Ok(I32) => (AtomicI32, "atomic<i32>")
					_ => return Err(BadType("a bin of `${binding}` is a U32 or an I32, as WGSL has atomics only on them; this one is `${out.item.name()}`. A sum of F32 values is the reduce skeleton"))
				}
				slot = Interface.item_slot(out.item, binding, at, ReadWrite)?
				Ok([{ slot: { ..slot, role: Bins, atomic, type_name: wgsl }, item: out.item }])
			}
		}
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

# Readers of the types of a description (`Code.Ty`).
Ty :: {}.{

	is_named : Code.Ty, Str -> Bool
	is_named = |ty, wanted| match ty {
		Named(name, _, _) => name == wanted
		_ => Bool.False
	}

	## The fields of a record type, through nominal wrappers.
	record_fields : Code.Ty -> Try(List({ name : Str, ty : Code.Ty }), [NotARecord])
	record_fields = |ty| match ty {
		Record(fields) => Ok(fields.map(|field| { name: field.name, ty: field.ty }))
		Named(_, _, backing) => Ty.record_fields(backing)
		_ => Err(NotARecord)
	}

	## The item of a `Wgsl.Own`: the translator erases the wrapper.
	own_item : Code.Ty -> Try(Code.Ty, [NotOwn])
	own_item = |ty| match ty {
		Named("Wgsl.Own", [item], _) => Ok(item)
		_ => Err(NotOwn)
	}

	## An output kind of `Wgsl` and its item: `Own(a)`, `Scatter(a)`, `Append(a)`, and the
	## combining kinds of bins.
	Kind : [Own, Scatter, Append, Sum, SumWrap, Min, Max, Or]

	out_kind : Code.Ty -> Try((Kind, Code.Ty), [NotAKind])
	out_kind = |ty| match ty {
		Named(name, [item], _) =>
			match name {
				"Wgsl.Own" => Ok((Own, item))
				"Wgsl.Scatter" => Ok((Scatter, item))
				"Wgsl.Append" => Ok((Append, item))
				"Wgsl.Sum" => Ok((Sum, item))
				"Wgsl.SumWrap" => Ok((SumWrap, item))
				"Wgsl.Min" => Ok((Min, item))
				"Wgsl.Max" => Ok((Max, item))
				"Wgsl.Or" => Ok((Or, item))
				_ => Err(NotAKind)
			}
		_ => Err(NotAKind)
	}

	## The name of a kind in a message.
	kind_name : Kind -> Str
	kind_name = |kind| match kind {
		Own => "Own"
		Scatter => "Scatter"
		Append => "Append"
		Sum => "Sum"
		SumWrap => "SumWrap"
		Min => "Min"
		Max => "Max"
		Or => "Or"
	}

	## The fields of a record or a tuple, through nominal wrappers. A tuple's are `0`, `1`,
	## and so on; a `Wgsl.Buffer` and a `Wgsl.Own` have none.
	members : Code.Ty -> Try(List({ name : Str, ty : Code.Ty }), [NotAStruct])
	members = |ty| match ty {
		Record(_) => Ty.record_fields(ty).map_err(|_| NotAStruct)
		Tuple(elems) => Ok(elems.map_with_index(|elem, index| { name: index.to_str(), ty: elem }))
		Named("Wgsl.Buffer", _, _) | Named("Wgsl.Own", _, _) => Err(NotAStruct)
		Named(_, _, backing) => Ty.members(backing)
		_ => Err(NotAStruct)
	}

	scalar_kind : Code.Ty -> Try([F32, I32, U32, Bool], [NotScalar])
	scalar_kind = |ty| match ty {
		F32 => Ok(F32)
		I32 => Ok(I32)
		U32 => Ok(U32)
		Bool => Ok(Bool)
		Named(_, _, backing) => Ty.scalar_kind(backing)
		_ => Err(NotScalar)
	}
}

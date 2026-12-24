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

	scalar_kind : Code.Ty -> Try([F32, I32, U32], [NotScalar])
	scalar_kind = |ty| match ty {
		F32 => Ok(F32)
		I32 => Ok(I32)
		U32 => Ok(U32)
		Named(_, _, backing) => Ty.scalar_kind(backing)
		_ => Err(NotScalar)
	}
}

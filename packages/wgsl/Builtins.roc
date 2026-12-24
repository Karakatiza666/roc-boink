# WGSL text of literals and of builtin calls whose arguments are already written.
import Refusal

Builtins :: {}.{

	emit_literal : Code.Lit, Code.Ty -> Try(Str, Refusal)
	emit_literal = |lit, ty| match lit {
		Frac(number, _) => Builtins.float_lit(number.to_f32_wrap())
		Int(number, lit_ty) => Builtins.int_lit(number, lit_ty)
		Bool(flag) => Ok(if (flag) "true" else "false")
		Numeral(n) => match ty {
			F32 => match F32.from_numeral(n) {
				Ok(f) => Builtins.float_lit(f)
				Err(_) => Err(BadType("this numeral has no F32 value"))
			}
			I32 => match I32.from_numeral(n) {
				Ok(v) => Builtins.int_lit(v.to_i128(), I32)
				Err(_) => Err(BadType("this numeral has no I32 value"))
			}
			U32 => match U32.from_numeral(n) {
				Ok(v) => Builtins.int_lit(v.to_i128(), U32)
				Err(_) => Err(BadType("this numeral has no U32 value"))
			}
			_ => Err(BadType("a numeral of `${ty.name()}` has no WGSL form"))
		}
		Fixed(_) => Err(BadType("Dec is 128-bit fixed point and no GPU has it; annotate this literal as F32"))
		Str(_) => Err(BadType("WGSL has no strings"))
		Bytes(_) => Err(BadType("WGSL has no byte arrays; pass the bytes in a buffer"))
	}

	## An `F32` literal: the shortest text that reads back as the same `F32`.
	float_lit : F32 -> Try(Str, Refusal)
	float_lit = |f|
		if f.is_nan() or f.is_infinite() {
			Err(BadType("WGSL has no literal for NaN or infinity"))
		} else {
			text = f.to_str()
			if (text.starts_with("-")) Ok("(${text}f)") else Ok("${text}f")
		}

	int_lit : I128, Code.Ty -> Try(Str, Refusal)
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
		# The compiler folds the length of a list it knows to a U64 literal.
		U64 => Err(BadType("WGSL has no U64; use I32 or U32. A U64 constant is often a folded `List.len`: a kernel has no lists, so read a Wgsl.Buffer, and pass a count in a params buffer"))
		_ => Err(BadType("WGSL has no ${ty.name()}; use I32 or U32"))
	}

	## Whether a builtin of this owner can have a WGSL form.
	has_owner : Str -> Bool
	has_owner = |owner| owner == "Bool" or owner == "Num.F32" or owner == "Num.I32" or owner == "Num.U32"

	## The text of one builtin call, by its owner and method.
	builtin : { owner : Str, method : Str, .. }, List(Str) -> Try(Str, Refusal)
	builtin = |p, args| {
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
				"List" => {
					count = if (method == "len") ", and pass a count in a params buffer" else ""
					Err(Unsupported("`List.${method}`: a kernel has no lists; read a Wgsl.Buffer${count}"))
				}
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
			"shl_wrap" => Builtins.emit_shift(args, "<<", Bool.False)
			"shr_wrap" => Builtins.emit_shift(args, ">>", Bool.False)
			"shr_zf_wrap" => Builtins.emit_shift(args, ">>", owner == "Num.I32")
			"to_bits" => call("bitcast<u32>")
			"from_bits" => call("bitcast<f32>")
			"to_f32" | "to_f32_wrap" => call("f32")
			"to_i32_wrap" => if (owner == "Num.U32") call("bitcast<i32>") else call("i32")
			"to_u32_wrap" => if (owner == "Num.I32") call("bitcast<u32>") else call("u32")
			"to_i32" | "to_u32" => match args {
				[only] => Ok(only)
				_ => Err(Unsupported("a conversion of more than one value"))
			}
			"pi" => Builtins.float_lit(F32.pi)
			"e" => Builtins.float_lit(F32.e)
			"tau" => Builtins.float_lit(F32.tau)
			_ => Err(Unsupported("`${owner}.${method}` has no WGSL form in this translator"))
		}
	}

	## A shift: WGSL takes the amount as u32. `shr_zf_wrap` of an I32 shifts its bits
	## as a u32.
	emit_shift : List(Str), Str, Bool -> Try(Str, Refusal)
	emit_shift = |args, sym, zero_fill_signed| match args {
		[value, amount] =>
			if zero_fill_signed {
				Ok("bitcast<i32>(bitcast<u32>(${value}) ${sym} u32(${amount}))")
			} else {
				Ok("(${value} ${sym} u32(${amount}))")
			}
		_ => Err(Unsupported("a shift of other than two values"))
	}
}

expect Builtins.float_lit(0.25) == Ok("0.25f")
expect Builtins.float_lit(-2) == Ok("(-2f)")
expect Builtins.float_lit(F32.infinity).is_err()
expect Builtins.int_lit(-2147483648, I32) == Ok("(-2147483647i - 1i)")
expect Builtins.int_lit(7, U32) == Ok("7u")
expect Builtins.int_lit(7, I64).is_err()
expect Builtins.builtin({ owner: "List", method: "len" }, []) == Err(Unsupported("`List.len`: a kernel has no lists; read a Wgsl.Buffer, and pass a count in a params buffer"))
expect Builtins.builtin({ owner: "List", method: "get" }, []) == Err(Unsupported("`List.get`: a kernel has no lists; read a Wgsl.Buffer"))

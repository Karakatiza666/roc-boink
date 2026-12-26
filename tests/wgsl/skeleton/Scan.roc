# The exclusive scan of U32 with a spliced `op`: scan.wgsl.in is the skeleton, `source`
# instantiates it, and `exclusive` is its Roc twin.
import wgsl.Wgsl
import "scan.wgsl.in" as template : Str

Scan :: {}.{

	## The last operand that is not 0, else 0: associative, with identity 0, and not
	## commutative, so a scan that swaps the operands shows.
	latest : U32, U32 -> U32
	latest = |a, b| if (b == 0) a else b

	## The twin: item `i` is `op` over the identity and the items before `i`, from the left.
	exclusive : List(U32), (U32, U32 -> U32), U32 -> List(U32)
	exclusive = |items, op, identity|
		items.fold(
			{ out: [], total: identity },
			|acc, item| { out: acc.out.append(acc.total), total: op(acc.total, item) },
		).out

	## The kernel text: the skeleton with `op` spliced in as `op`. `identity` is WGSL text.
	source : Try(Wgsl.Function, Wgsl.Error), Str -> Try(Str, Wgsl.Error)
	source = |spliced, identity| {
		op = spliced?
		Ok(
			template
				.replace_each("//@splice structs\n", op.structs)
				.replace_each("//@splice op\n", op.source)
				.replace_each("/*@type Item*/", op.result)
				.replace_each("/*@identity*/", identity),
		)
	}
}

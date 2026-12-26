# The exact text of the translator's messages (packages/wgsl).
app [main!] { wgsl: "../../packages/wgsl/main.roc" }

import wgsl.Wgsl

In : { xs : Wgsl.Buffer(U32) }

message : Try(Wgsl.Compiled, Wgsl.Error) -> Str
message = |result| match result {
	Ok(_) => "translated"
	Err(error) => error.to_str()
}

## The compiler folds `found.len()` to a U64 literal, so the message of that literal names it.
listed : Wgsl.Id, In -> U32
listed = |id, inputs| {
	found = [inputs.xs.at(id.index)]
	found.len().to_u32_wrap()
}

expect message(Wgsl.compile(listed)) == "bad type: WGSL has no U64; use I32 or U32. A U64 constant is often a folded `List.len`: a kernel has no lists, so read a Wgsl.Buffer, and pass a count in a params buffer (in the kernel: a U64 literal)"

## A builtin of an owner WGSL lacks is named by its method, not by its result type.
boxed : Wgsl.Id, In -> U32
boxed = |id, inputs| Box.unbox(Box.box(inputs.xs.at(id.index)))

expect message(Wgsl.compile(boxed)) == "unsupported: `Box.box` has no WGSL form; a kernel calls builtins of F32, I32, U32 and Bool, and functions with bodies (in the kernel: `Box.box` of `Wgsl.Buffer.at` of the field `xs`)"

evens : U32 -> U32
evens = |n| [n, n].keep_if(|x| x > 1).len().to_u32_wrap()

helped : Wgsl.Id, In -> U32
helped = |id, inputs| evens(inputs.xs.at(id.index)).plus_wrap(evens(id.index))

expect message(Wgsl.compile(helped)) == "unsupported: WGSL has no growable lists; read a Wgsl.Buffer instead (in helper r1: a list)"

## The innermost node, not the `if` around it.
branched : Wgsl.Id, In -> U32
branched = |id, inputs| {
	var $out = 0
	if inputs.xs.at(id.index) > 1 {
		$out = Box.unbox(Box.box(id.index))
	}
	$out
}

expect message(Wgsl.compile(branched)) == "unsupported: `Box.box` has no WGSL form; a kernel calls builtins of F32, I32, U32 and Bool, and functions with bodies (in the kernel: `Box.box` of the field `index` of a value)"

## An error of the interface has no node, so no chain.
no_id : U32, In -> U32
no_id = |i, inputs| inputs.xs.at(i)

expect message(Wgsl.compile(no_id)) == "bad interface: the first parameter of a kernel is a Wgsl.Id; this one is `U32`"

main! = |_args| Ok({})

# `Wgsl.kernel` stops the build at the Roc line of a refused kernel; tests/wgsl/run.sh checks
# the report of `roc check`.
app [main!] { wgsl: "../../packages/wgsl/main.roc" }

import wgsl.Wgsl

In : { xs : Wgsl.Buffer(U32) }

boxed : Wgsl.Id, In -> U32
boxed = |id, inputs| Box.unbox(Box.box(inputs.xs.at(id.index)))

no_id : U32, In -> U32
no_id = |i, inputs| inputs.xs.at(i)

at_node = Wgsl.kernel(boxed)

no_node = Wgsl.kernel(no_id)

main! = |_args| {
	echo!(at_node.kernel.source)
	echo!(no_node.kernel.source)
	Ok({})
}

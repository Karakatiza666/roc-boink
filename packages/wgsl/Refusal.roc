## Why a function is not a kernel. Every one names the construct. `At` also names the node of
## the description, so that `Wgsl.kernel` can report it at its Roc line.
Refusal := [Unsupported(Str), BadType(Str), BadInterface(Str), At({ row : U32, node : U32, chain : Str }, Refusal)].{
	is_eq : _

	to_str : Refusal -> Str
	to_str = |error| match error {
		Unsupported(why) => "unsupported: ${why}"
		BadType(why) => "bad type: ${why}"
		BadInterface(why) => "bad interface: ${why}"
		At(place, inner) => "${inner.to_str()} (${place.chain})"
	}

	## The node of the error, when it has one.
	node : Refusal -> Try({ row : U32, node : U32 }, [NoNode])
	node = |error| match error {
		At(place, _) => Ok({ row: place.row, node: place.node })
		_ => Err(NoNode)
	}
}

expect Refusal.to_str(At({ row: 0, node: 1, chain: "in the kernel: a list" }, Unsupported("no"))) == "unsupported: no (in the kernel: a list)"
expect Refusal.node(Unsupported("no")) == Err(NoNode)

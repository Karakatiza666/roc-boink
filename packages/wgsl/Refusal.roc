## Why a function is not a kernel. Every one names the construct.
Refusal := [Unsupported(Str), BadType(Str), BadInterface(Str)].{
	is_eq : _

	to_str : Refusal -> Str
	to_str = |error| match error {
		Unsupported(why) => "unsupported: ${why}"
		BadType(why) => "bad type: ${why}"
		BadInterface(why) => "bad interface: ${why}"
	}
}

# What an invocation writes: the bounds test of its index and the write of its result.
Output :: {}.{

	## Where the result goes.
	Kind : [Buffer, Surface, Several(List({ value : Str, binding : Str }))]

	## The bounds test at the start of the entry.
	guard : Kind -> List(Str)
	guard = |kind| match kind {
		Surface => ["\tlet size = textureDimensions(surface);", "\tif (item >= size.x * size.y) {", "\t\treturn;", "\t}"]
		Buffer => Output.guard_of("result")
		# The first output in name order gives the domain.
		Several(outputs) => Output.guard_of(List.first(outputs).map_ok(|o| o.binding) ?? "result")
	}

	guard_of : Str -> List(Str)
	guard_of = |binding| ["\tif (item >= arrayLength(&${binding})) {", "\t\treturn;", "\t}"]

	## The root's result: written at the index, then the invocation ends.
	write : Kind, Str, Str -> List(Str)
	write = |kind, i, value| match kind {
		Buffer => ["${i}result[item] = ${value};", "${i}return;"]
		Several(outputs) => ["${i}let o = ${value};"].concat(outputs.map(|out| "${i}${out.binding}[item] = ${out.value};")).append("${i}return;")
		Surface => ["${i}let px = ${value};", "${i}textureStore(surface, vec2<u32>(item % size.x, item / size.x), vec4<f32>(px.r, px.g, px.b, px.a));", "${i}return;"]
	}
}

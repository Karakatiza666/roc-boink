# What an invocation writes: the bounds test of its index and the write of its result.
Output :: {}.{

	## Where the result goes.
	Kind : [Buffer, Surface]

	## The bounds test at the start of the entry.
	guard : Kind -> List(Str)
	guard = |kind| match kind {
		Surface => ["\tlet size = textureDimensions(surface);", "\tif (item >= size.x * size.y) {", "\t\treturn;", "\t}"]
		Buffer => ["\tif (item >= arrayLength(&result)) {", "\t\treturn;", "\t}"]
	}

	## The root's result: written at the index, then the invocation ends.
	write : Kind, Str, Str -> List(Str)
	write = |kind, i, value| match kind {
		Buffer => ["${i}result[item] = ${value};", "${i}return;"]
		Surface => ["${i}let px = ${value};", "${i}textureStore(surface, vec2<u32>(item % size.x, item / size.x), vec4<f32>(px.r, px.g, px.b, px.a));", "${i}return;"]
	}
}

# What an invocation writes: the bounds test of its index and the write of its result.
Output :: {}.{

	## One output of a result: how it writes, its binding, the counter of an `Append`, the
	## WGSL text of its emit and of the item as its buffer holds it.
	Target : { op : [Own, Scatter, Append, Bins(Str)], binding : Str, counter : Str, emit : Str, stored : Str }

	## Where the result goes: one item at the index, the surface, or the outputs of a value
	## that the entry names first.
	Kind : [Buffer, Surface, Writes(Str, List(Target))]

	## The bounds test at the start of the entry.
	guard : Kind -> List(Str)
	guard = |kind| match kind {
		Surface => ["\tlet size = textureDimensions(surface);", "\tif (item >= size.x * size.y) {", "\t\treturn;", "\t}"]
		Buffer => Output.guard_of("result")
		# The first Own output in name order gives the domain; with none, the kernel guards.
		Writes(_, outs) => match outs.find_first(Output.is_own) {
			Ok(target) => Output.guard_of(target.binding)
			Err(_) => []
		}
	}

	is_own : Target -> Bool
	is_own = |target| match target.op {
		Own => Bool.True
		_ => Bool.False
	}

	guard_of : Str -> List(Str)
	guard_of = |binding| ["\tif (item >= arrayLength(&${binding})) {", "\t\treturn;", "\t}"]

	## The root's result: written, then the invocation ends.
	write : Kind, Str, Str -> List(Str)
	write = |kind, i, value| match kind {
		Buffer => ["${i}result[item] = ${value};", "${i}return;"]
		Writes(name, outs) => ["${i}let ${name} = ${value};"].concat(outs.join_map(|target| Output.store(i, target))).append("${i}return;")
		Surface => ["${i}let px = ${value};", "${i}textureStore(surface, vec2<u32>(item % size.x, item / size.x), vec4<f32>(px.r, px.g, px.b, px.a));", "${i}return;"]
	}

	## The statements of one output. A `Skip` has tag 0; an index past the end is dropped.
	store : Str, Target -> List(Str)
	store = |i, t| match t.op {
		Own => ["${i}${t.binding}[item] = ${t.stored};"]
		Scatter => ["${i}if (${t.emit}.tag == 1u && ${t.emit}.at < arrayLength(&${t.binding})) {", "${i}\t${t.binding}[${t.emit}.at] = ${t.stored};", "${i}}"]
		Append => [
			"${i}if (${t.emit}.tag == 1u) {",
			"${i}\tlet slot = atomicAdd(&${t.counter}[0], 1u);",
			"${i}\tif (slot < arrayLength(&${t.binding})) {",
			"${i}\t\t${t.binding}[slot] = ${t.stored};",
			"${i}\t}",
			"${i}}",
		]
		Bins(op) => ["${i}if (${t.emit}.tag == 1u && ${t.emit}.at < arrayLength(&${t.binding})) {", "${i}\t${op}(&${t.binding}[${t.emit}.at], ${t.stored});", "${i}}"]
	}
}

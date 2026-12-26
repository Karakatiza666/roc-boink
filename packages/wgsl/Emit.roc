# The text of one kernel module: structs, bindings, a WGSL function per helper row of the
# `graph` view, and the `@compute` entry.
import Ident
import Interface
import Layout
import Output
import Refusal
import Ty
import Walk

Emit :: {}.{

	## The ids of `Wgsl.Buffer.at` and `Wgsl.own`, the workgroup size and the binding limit.
	Options : { buffer_prim : Code.PrimId, own_prim : Code.PrimId, workgroup : U32, max_bindings : U32 }

	## The kernel of a described function and the layout of its bindings.
	compile : Code.Graph, Options -> Try(Layout.Compiled, Refusal)
	compile = |graph, options| {
		root = graph.root_row()
		(id_ty, inputs_ty) = match root.params {
			[first, second] => (first, second)
			_ => return Err(BadInterface("a kernel takes two parameters: a Wgsl.Id, then a record of Wgsl.Buffer fields"))
		}
		if !Ty.is_named(id_ty, "Wgsl.Id") {
			return Err(BadInterface("the first parameter of a kernel is a Wgsl.Id; this one is `${id_ty.name()}`"))
		}
		for row in graph.rows() {
			if row.recursive {
				return Err(Unsupported("a kernel cannot call a function that reaches itself, because WGSL has no recursion; write it as a loop"))
			}
		}
		untyped = Interface.input_slots(inputs_ty)?
		outputs = Interface.outputs_of(root.result)?
		results = Interface.output_slots(outputs, untyped.len().to_u32_wrap())?
		surface = results.any(|r| r.slot.access == Surface)
		Emit.within_limit(root, untyped.concat(results.map(|r| r.slot)), options.max_bindings)?
		structs = Layout.collect(graph, untyped, if (surface) Surface else Buffers)?
		inputs = untyped.map_try(|slot| Ok({ ..slot, type_name: Layout.stored(structs, Layout.slot_item(root, slot.name)?)? }))?
		# A surface and an atomic binding have their type already.
		typed = results.map_try(|r| if (surface or r.slot.atomic != NotAtomic) Ok(r.slot) else Ok({ ..r.slot, type_name: Layout.stored(structs, r.item)? }))?
		kind = Emit.output_kind(outputs, structs)?
		layout = inputs.concat(typed)
		globals = layout.map(Layout.declare)
		used = Emit.functions(graph, root, structs, options)?
		helpers = used.map_try(|f| Emit.emit_function(graph, f, Walk.function_name(f.row.id, f.binds), "", structs, options))?
		entry = Emit.emit_entry(graph, root, kind, structs, options)?
		source = Str.join_with(
			[
				Str.join_with(structs.map(|s| Layout.kernel_decl(structs, layout, s)), "\n"),
				Str.join_with(globals, "\n"),
				Str.join_with(helpers, "\n\n"),
				entry,
			].keep_if(|part| !part.is_empty()),
			"\n\n",
		)
		Ok({
			kernel: {
				contract: 1,
				source: "${source}\n",
				entry: "main",
				workgroup: options.workgroup,
				bindings: layout.map(|slot| { slot: slot.slot, access: slot.access, stride: slot.stride }),
			},
			layout,
		})
	}

	## How the entry writes its result.
	output_kind : Interface.Outputs, List(Layout.Struct) -> Try(Output.Kind, Refusal)
	output_kind = |outputs, structs| match outputs {
		Surface => Ok(Surface)
		Whole(out) =>
			match out.kind {
				Own => Ok(Buffer)
				_ => Ok(Writes("e", [Emit.target(structs, out, "result", "count", "e")?]))
			}
		Several(outs) => Ok(Writes("o", outs.map_try(|out| Emit.target(structs, out, "out_${out.name}", "out_${out.name}_count", "o.${Ident.ident(out.name)}"))?))
	}

	## The write of one output whose emit is the WGSL value `emit`.
	target : List(Layout.Struct), Interface.Out, Str, Str, Str -> Try(Output.Target, Refusal)
	target = |structs, out, binding, counter, emit| {
		op = match out.kind {
			Own => Own
			Scatter => Scatter
			Append => Append
			Sum | SumWrap => Bins("atomicAdd")
			Min => Bins("atomicMin")
			Max => Bins("atomicMax")
			Or => Bins("atomicOr")
		}
		# An Own output is the item; the item of another kind is the `value` of its emit.
		item = match out.kind {
			Own => emit
			_ => "${emit}.value"
		}
		Ok({ op, binding, counter, emit, stored: Layout.store(structs, out.item, item)? })
	}

	## One Roc function as the WGSL function `name`, for a hand-written skeleton: its helpers
	## are `<name>_r<id>`, and `structs` are the structs that the text names.
	function : Code.Graph, Str, Options -> Try(Layout.Function, Refusal)
	function = |graph, name, options| {
		if !Ident.is_name(name) {
			return Err(BadInterface("`${name}` is not a name for a WGSL function: letters, digits and `_`, no digit first, and no reserved word"))
		}
		root = graph.root_row()
		for row in graph.rows() {
			if row.recursive {
				return Err(Unsupported("a spliced function cannot call a function that reaches itself, because WGSL has no recursion; write it as a loop"))
			}
		}
		if root.params.any(|ty| Ty.is_named(ty, "Wgsl.Buffer")) {
			return Err(BadInterface("a spliced function takes values, not a Wgsl.Buffer: the skeleton declares the bindings, so read the item there and pass it"))
		}
		found = graph.rows().fold_try(
			[],
			|acc, row| row.params.append(row.result).concat(Layout.row_types(row, Bool.False)).fold_try(acc, |seen, ty| Layout.register(seen, ty)),
		)?
		structs = Layout.name_structs(found)?
		prefix = "${name}_"
		used = Emit.functions(graph, root, structs, options)?
		helpers = used.map_try(|f| Emit.emit_function(graph, f, "${prefix}${Walk.function_name(f.row.id, f.binds)}", prefix, structs, options))?
		own = Emit.emit_function(graph, { row: root, binds: [] }, name, prefix, structs, options)?
		Ok({
			source: "${Str.join_with(helpers.append(own), "\n\n")}\n",
			structs: Str.join_with(structs.map(|s| "${Layout.struct_decl(structs, s)}\n"), ""),
			params: root.params.map_try(|ty| Layout.type_in(structs, ty))?,
			result: Layout.type_in(structs, root.result)?,
		})
	}

	## Refuse more bindings than the limit, at the result of the kernel, naming each.
	within_limit : Code.Row, List(Layout.Slot), U32 -> Try({}, Refusal)
	within_limit = |root, slots, limit| {
		if slots.len() <= limit.to_u64() {
			return Ok({})
		}
		at = match root.body.end {
			Value([Node(n)]) => n
			_ => root.nodes.len().to_u32_wrap().minus_wrap(1)
		}
		names = Str.join_with(slots.map(|slot| slot.name), ", ")
		Err(At({ row: root.id, node: at, chain: "in the kernel: its bindings" }, Unsupported("${slots.len().to_str()} bindings, and a kernel binds at most ${limit.to_str()} (Wgsl.Options.max_bindings): ${names}")))
	}

	## One WGSL function: a helper row and the bindings of its buffer parameters.
	Function : { row : Code.Row, binds : List(Walk.Bind) }

	## The functions of a kernel, in row order: a row with buffer parameters once for
	## each set of bindings the calls give it, any other helper row once.
	functions : Code.Graph, Code.Row, List(Layout.Struct), Options -> Try(List(Function), Refusal)
	functions = |graph, root, structs, options| {
		var $calls = []
		var $next = 0
		var $at = Emit.context(graph, { row: root, binds: [] }, Bool.True, structs, options)
		while Bool.True {
			for node in $at.row.nodes {
				match node.op {
					Call(id) => {
						callee = graph.row(id)
						binds = Walk.call_binds($at, callee, node.args)?
						name = Walk.function_name(id, binds)
						match $calls.find_first(|f| Walk.function_name(f.row.id, f.binds) == name) {
							Ok(other) => if other.binds != binds {
								return Err(Unsupported("two sets of input buffers give one helper function the name `${name}`; rename an input"))
							}
							Err(_) => {
								$calls = $calls.append({ row: callee, binds })
							}
						}
					}
					_ => {}
				}
			}
			match List.get($calls, $next) {
				Ok(f) => {
					$at = Emit.context(graph, f, Bool.False, structs, options)
					$next = $next + 1
				}
				Err(_) => break
			}
		}
		calls = $calls
		Ok(
			graph.rows().keep_if(|row| row.id != root.id).fold(
				[],
				|acc, row| {
					found = calls.keep_if(|f| f.row.id == row.id)
					if found.is_empty() and !row.params.any(|ty| Ty.is_named(ty, "Wgsl.Buffer")) {
						acc.append({ row, binds: [] })
					} else {
						acc.concat(found)
					}
				},
			),
		)
	}

	## What emitting the body of one function knows.
	context : Code.Graph, Function, Bool, List(Layout.Struct), Options -> Walk.Ctx
	context = |graph, f, is_root, structs, options|
		{ graph, buffer_prim: options.buffer_prim, own_prim: options.own_prim, row: f.row, binds: f.binds, structs, root: is_root, output: Buffer, prefix: "", indent: "\t", on_value: Returns, loop: NoLoop, join: NoJoin }

	## The `@compute` entry: the bounds test, the index, then the root row's body.
	emit_entry : Code.Graph, Code.Row, Output.Kind, List(Layout.Struct), Options -> Try(Str, Refusal)
	emit_entry = |graph, root, kind, structs, options| {
		id_type = Layout.type_in(structs, List.first(root.params) ?? U32)?
		ctx = { ..Emit.context(graph, { row: root, binds: [] }, Bool.True, structs, options), output: kind, on_value: Output }
		guard = Output.guard(kind)
		grid = "\tlet item = gid.x + gid.y * (groups.x * ${options.workgroup.to_str()}u);"
		body = Walk.emit_region(ctx, root.body)?
		lines = List.concat(List.concat([grid].concat(guard), ["\tlet p0 = ${id_type}(item);"]), body)
		Ok("@compute @workgroup_size(${options.workgroup.to_str()})\nfn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {\n${Str.join_with(lines, "\n")}\n}")
	}

	## A helper row as a WGSL function. A buffer parameter is not a WGSL parameter: the
	## body reads the module-scope binding that it stands for.
	emit_function : Code.Graph, Function, Str, Str, List(Layout.Struct), Options -> Try(Str, Refusal)
	emit_function = |graph, f, name, prefix, structs, options| {
		row = f.row
		params = row.params.map_with_index(|ty, index| (ty, index))
			.keep_if(|(_, index)| !f.binds.any(|b| b.param == index))
			.map_try(|(ty, index)| Ok("p${index.to_str()} : ${Layout.type_in(structs, ty)?}"))?
		result = Layout.type_in(structs, row.result)?
		ctx = { ..Emit.context(graph, f, Bool.False, structs, options), prefix }
		body = Walk.emit_region(ctx, row.body)?
		Ok("fn ${name}(${Str.join_with(params, ", ")}) -> ${result} {\n${Str.join_with(body, "\n")}\n}")
	}
}

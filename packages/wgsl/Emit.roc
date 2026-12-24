# The text of one kernel module: structs, bindings, a WGSL function per helper row of the
# `graph` view, and the `@compute` entry.
import Interface
import Layout
import Output
import Refusal
import Ty
import Walk

Emit :: {}.{

	## The id of `Wgsl.Buffer.at` and the workgroup size.
	Options : { buffer_prim : Code.PrimId, workgroup : U32 }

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
		inputs = Interface.input_slots(inputs_ty)?
		output = Interface.output_slot(root.result, inputs.len().to_u32_wrap())?
		structs = Layout.collect(graph, inputs, output)?
		globals = inputs.append(output).map(|slot| Layout.declare(slot, structs))
		helpers = graph.rows().keep_if(|row| row.id != root.id).map_try(|row| Emit.emit_function(graph, row, structs, options))?
		entry = Emit.emit_entry(graph, root, output, structs, options)?
		source = Str.join_with(
			[
				Str.join_with(structs.map(Layout.struct_decl), "\n"),
				Str.join_with(globals, "\n"),
				Str.join_with(helpers, "\n\n"),
				entry,
			].keep_if(|part| !part.is_empty()),
			"\n\n",
		)
		layout = inputs.append(output)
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

	## The `@compute` entry: the bounds test, the index, then the root row's body.
	emit_entry : Code.Graph, Code.Row, Layout.Slot, List(Layout.Struct), Options -> Try(Str, Refusal)
	emit_entry = |graph, root, output, structs, options| {
		id_type = Layout.type_in(structs, List.first(root.params) ?? U32)?
		kind = if (output.access == Surface) Surface else Buffer
		ctx = { graph, buffer_prim: options.buffer_prim, row: root, structs, root: Bool.True, output: kind, indent: "\t", on_value: Output, loop: NoLoop, join: NoJoin }
		guard = Output.guard(kind)
		grid = "\tlet item = gid.x + gid.y * (groups.x * ${options.workgroup.to_str()}u);"
		body = Walk.emit_region(ctx, root.body)?
		lines = List.concat(List.concat([grid].concat(guard), ["\tlet p0 = ${id_type}(item);"]), body)
		Ok("@compute @workgroup_size(${options.workgroup.to_str()})\nfn main(@builtin(global_invocation_id) gid : vec3<u32>, @builtin(num_workgroups) groups : vec3<u32>) {\n${Str.join_with(lines, "\n")}\n}")
	}

	## A helper row as a WGSL function `r<id>`.
	emit_function : Code.Graph, Code.Row, List(Layout.Struct), Options -> Try(Str, Refusal)
	emit_function = |graph, row, structs, options| {
		params = row.params.map_with_index(|ty, index| (ty, index))
			.map_try(
				|(ty, index)| match Layout.type_in(structs, ty) {
					Ok(wgsl) => Ok("p${index.to_str()} : ${wgsl}")
					Err(BadType(why)) if Ty.is_named(ty, "Wgsl.Buffer") => Err(Unsupported("a helper function takes a Wgsl.Buffer, and a WGSL function cannot take a binding; use Wgsl.compile_inline (${why})"))
					Err(error) => Err(error)
				},
			)?
		result = Layout.type_in(structs, row.result)?
		ctx = { graph, buffer_prim: options.buffer_prim, row, structs, root: Bool.False, output: Buffer, indent: "\t", on_value: Returns, loop: NoLoop, join: NoJoin }
		body = Walk.emit_region(ctx, row.body)?
		Ok("fn r${row.id.to_str()}(${Str.join_with(params, ", ")}) -> ${result} {\n${Str.join_with(body, "\n")}\n}")
	}
}

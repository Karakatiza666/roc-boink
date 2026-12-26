# The walker of a description: the rows and regions, not a tree. Each node is one WGSL
# `let`, a loop is a WGSL `loop` with one `var` per slot, and an exiting `match` or `if`
# is an `if` chain.
import Builtins
import Ident
import Layout
import Output
import Refusal
import Ty

Walk :: {}.{

	## What emitting a region knows.
	Ctx : {
		graph : Code.Graph,
		buffer_prim : Code.PrimId,
		own_prim : Code.PrimId,
		row : Code.Row,
		binds : List(Bind),
		structs : List(Layout.Struct),
		root : Bool,
		output : Output.Kind,
		# Goes before the names of helper functions: the functions of two splices must differ.
		prefix : Str,
		indent : Str,
		on_value : [Output, Returns, Assign(U32)],
		loop : [NoLoop, InLoop({ node : U32, counted : Bool })],
		join : [NoJoin, InJoin(U32)],
	}

	## A buffer parameter of a helper row and the input binding it stands for.
	Bind : { param : U64, name : Str }

	## The WGSL name of a helper row: one function for each set of bindings it is called with.
	function_name : U32, List(Bind) -> Str
	function_name = |id, binds| Str.join_with(["r${id.to_str()}"].concat(binds.map(|b| "_in_${b.name}")), "")

	## The input binding a value stands for: a buffer field of the root's inputs, or a
	## buffer parameter of a helper.
	binding_of : Ctx, Code.Val -> Try(Str, [NotABinding])
	binding_of = |ctx, v| match v {
		Node(n) =>
			match ctx.row.node(n) {
				{ op: Field(name), args: [Param(1)], ty: _, speculatable: _ } if ctx.root => Ok(name)
				_ => Err(NotABinding)
			}
		Param(k) => ctx.binds.find_first(|b| b.param == k.to_u64()).map_ok(|b| b.name).map_err(|_| NotABinding)
		_ => Err(NotABinding)
	}

	## The bindings one call passes for the buffer parameters of its callee.
	call_binds : Ctx, Code.Row, List(Code.Val) -> Try(List(Bind), Refusal)
	call_binds = |ctx, callee, args|
		callee.params.map_with_index(|ty, param| (ty, param))
			.keep_if(|(ty, _)| Ty.is_named(ty, "Wgsl.Buffer"))
			.map_try(
				|(_, param)| match List.get(args, param) {
					Ok(arg) => match Walk.binding_of(ctx, arg) {
						Ok(name) => Ok({ param, name })
						Err(_) => Err(Unsupported("a helper function takes a Wgsl.Buffer that is not one of the kernel's inputs; a buffer chosen at run time has no WGSL form"))
					}
					Err(_) => Err(Unsupported("a call with too few arguments"))
				},
			)

	## The statements of a region: its nodes, then its end. An exiting switch is
	## emitted by the `Branch` that ends its region.
	emit_region : Ctx, Code.Region -> Try(List(Str), Refusal)
	emit_region = |ctx, reg| {
		stmts = reg.nodes.fold_try(
			[],
			|acc, n| {
				node = ctx.row.node(n)
				if Walk.is_exiting(node) or Walk.is_buffer_read(ctx, n) {
					Ok(acc)
				} else {
					match Walk.node_stmts(ctx, n, node) {
						Ok(lines) => Ok(List.concat(acc, lines))
						Err(error) => Err(Walk.placed(ctx, n, error))
					}
				}
			},
		)?
		Ok(List.concat(stmts, Walk.end_stmts(ctx, reg.end)?))
	}

	## The error with the node it came from. An inner region places it first, so the innermost
	## node stays.
	placed : Ctx, U32, Refusal -> Refusal
	placed = |ctx, n, error| match error {
		At(_, _) => error
		_ => {
			place = if (ctx.root) "in the kernel" else if (ctx.row.id == ctx.graph.root_row().id) "in the function" else "in helper r${ctx.row.id.to_str()}"
			At({ row: ctx.row.id, node: n, chain: "${place}: ${Walk.op_chain(ctx.row, n, 3)}" }, error)
		}
	}

	## The op of a node, and of the node it reads first, up to `depth` ops.
	op_chain : Code.Row, U32, U64 -> Str
	op_chain = |row, n, depth| {
		node = row.node(n)
		name = match node.op {
			Prim(p) => "`${p.owner}.${p.method}`"
			Call(_) => "a call"
			Field(field) => "the field `${field}`"
			Lit(_) => "a ${node.ty.name()} literal"
			Record(_) => "a record"
			Tuple => "a tuple"
			List => "a list"
			Tag(tag) => "the tag `${tag}`"
			Switch(_) => "an `if` or `match`"
			Loop(_) | ForRange(_) | ForList(_) => "a loop"
			And(_) => "an `and`"
			Or(_) => "an `or`"
			Closure(_) | Lambda(_) => "a function value"
			Crash => "a `crash`"
			_ => "a value"
		}
		match node.args {
			[Node(first), ..] if depth > 1 => "${name} of ${Walk.op_chain(row, first, depth - 1)}"
			_ => name
		}
	}

	is_exiting : Code.Node -> Bool
	is_exiting = |node| match node.op {
		Switch(sw) => sw.outputs.is_empty()
		_ => Bool.False
	}

	## A field of the root's second parameter: a binding, which has no WGSL value.
	is_buffer_read : Ctx, U32 -> Bool
	is_buffer_read = |ctx, n|
		ctx.root
			and (
				match ctx.row.node(n) {
					{ op: Field(_), args: [Param(1)], ty: _, speculatable: _ } => Bool.True
					_ => Bool.False
				}
			)

	## Whether a node's value is named `n<i>_0` (a node with outputs) or `n<i>`.
	has_outputs : Code.Node -> Bool
	has_outputs = |node| match node.op {
		Switch(_) | Loop(_) | ForRange(_) | ForList(_) | And(_) | Or(_) => Bool.True
		_ => Bool.False
	}

	## The type of a value that a node reads; `U32` for one that has none here.
	val_ty : Ctx, Code.Val -> Code.Ty
	val_ty = |ctx, v| match v {
		Param(k) => List.get(ctx.row.params, k.to_u64()) ?? U32
		Node(n) => {
			node = ctx.row.node(n)
			match node.op {
				Switch(sw) if !sw.outputs.is_empty() => List.first(sw.outputs) ?? U32
				_ => node.ty
			}
		}
		Out({ node, k }) => match ctx.row.node(node).op {
			Switch(sw) => List.get(sw.outputs, k.to_u64()) ?? U32
			Loop(loop) => List.get(loop.outputs, k.to_u64()) ?? U32
			ForRange(loop) => List.get(loop.body.params, k.to_u64() + 1) ?? U32
			_ => U32
		}
		_ => U32
	}

	## The WGSL text of a value a node reads.
	emit_val : Ctx, Code.Val -> Try(Str, Refusal)
	emit_val = |ctx, v| match v {
		Param(k) =>
			if ctx.root and k == 1 {
				Err(Unsupported("the inputs record is a set of bindings, not a value; read a field of it"))
			} else {
				match Walk.binding_of(ctx, v) {
					Ok(_) => Err(Unsupported("a Wgsl.Buffer is a binding, not a value; read an item with `at`"))
					Err(_) => Ok("p${k.to_str()}")
				}
			}
		Node(n) => {
			node = ctx.row.node(n)
			if Walk.is_buffer_read(ctx, n) {
				Err(Unsupported("a Wgsl.Buffer is a binding, not a value; read an item with `at`"))
			} else if Walk.has_outputs(node) {
				Ok("n${n.to_str()}_0")
			} else {
				Ok("n${n.to_str()}")
			}
		}
		Out({ node, k }) => Ok("n${node.to_str()}_${k.to_str()}")
		Arg({ owner, k }) => Ok("a${owner.to_str()}_${k.to_str()}")
		Input(_) => Err(Unsupported("a value the kernel captures from around it has no WGSL form; pass it in a buffer"))
	}

	emit_vals : Ctx, List(Code.Val) -> Try(List(Str), Refusal)
	emit_vals = |ctx, vs| vs.map_try(|v| Walk.emit_val(ctx, v))

	ty_str : Ctx, Code.Ty -> Try(Str, Refusal)
	ty_str = |ctx, ty| Layout.type_in(ctx.structs, ty)

	deeper : Ctx -> Ctx
	deeper = |ctx| { ..ctx, indent: "${ctx.indent}\t" }

	## The statements of one node.
	node_stmts : Ctx, U32, Code.Node -> Try(List(Str), Refusal)
	node_stmts = |ctx, n, node| {
		i = ctx.indent
		name = "n${n.to_str()}"
		match node.op {
			Switch(sw) => Walk.value_switch(ctx, n, node, sw)
			Loop(loop) => Walk.general_loop(ctx, n, node, loop)
			ForRange(loop) => Walk.range_loop(ctx, n, node, loop)
			ForList(_) => Err(Unsupported("a `for` over a list: WGSL has no lists; loop over a range and read a Wgsl.Buffer"))
			And(regions) => Walk.emit_connective(ctx, n, node, regions, Bool.True)
			Or(regions) => Walk.emit_connective(ctx, n, node, regions, Bool.False)
			_ => {
				expr = Walk.emit_expr(ctx, node)?
				Ok(["${i}let ${name} = ${expr};"])
			}
		}
	}

	## The expression of a node with one output and no regions.
	emit_expr : Ctx, Code.Node -> Try(Str, Refusal)
	emit_expr = |ctx, node| match node.op {
		Lit(lit) => Builtins.emit_literal(lit, node.ty)
		Prim(prim) => Walk.emit_prim(ctx, prim, node)
		Call(id) => {
			callee = ctx.graph.row(id)
			if callee.recursive {
				Err(Unsupported("a kernel cannot call a function that reaches itself, because WGSL has no recursion"))
			} else {
				binds = Walk.call_binds(ctx, callee, node.args)?
				values = node.args.map_with_index(|arg, k| (arg, k))
					.keep_if(|(_, k)| !binds.any(|b| b.param == k))
					.map(|(arg, _)| arg)
				Ok("${ctx.prefix}${Walk.function_name(id, binds)}(${Str.join_with(Walk.emit_vals(ctx, values)?, ", ")})")
			}
		}
		Record(names) => {
			fields = Ty.record_fields(node.ty) ?? []
			values = Walk.emit_vals(ctx, node.args)?
			ordered = fields.map_try(
				|field| match names.find_first_index(|name| name == field.name) {
					Ok(at) => Ok(List.get(values, at) ?? "0")
					Err(_) => Err(BadType("a record with no value for `${field.name}`"))
				},
			)?
			Ok("${Walk.ty_str(ctx, node.ty)?}(${Str.join_with(ordered, ", ")})")
		}
		Tuple => Ok("${Walk.ty_str(ctx, node.ty)?}(${Str.join_with(Walk.emit_vals(ctx, node.args)?, ", ")})")
		Wrap(_) | Unwrap => match node.args {
			[only] => {
				# An Own is erased, so it has no `value` to build it from or to read.
				if Ty.own_item(node.ty).is_ok() or Ty.own_item(Walk.val_ty(ctx, only)).is_ok() {
					return Err(Unsupported("a Wgsl.Own is an output: make it with `Wgsl.own(v)`, and read `v` itself"))
				}
				_ = Walk.ty_str(ctx, node.ty)?
				Walk.emit_val(ctx, only)
			}
			_ => Err(Unsupported("a wrap of more than one value"))
		}
		Field(field) => match node.args {
			[only] => Ok("${Walk.emit_val(ctx, only)?}.${Ident.ident(field)}")
			_ => Err(Unsupported("a field read of more than one value"))
		}
		Index(position) => match node.args {
			[only] => Ok("${Walk.emit_val(ctx, only)?}.t${position.to_str()}")
			_ => Err(Unsupported("a tuple read of more than one value"))
		}
		Crash => Err(Unsupported("`crash` cannot run on a GPU"))
		Closure(_) | Lambda(_) => Err(Unsupported("a kernel cannot hold a function value; WGSL has none"))
		List => Err(Unsupported("WGSL has no growable lists; read a Wgsl.Buffer instead"))
		Item => Err(Unsupported("WGSL has no growable lists to read an item of; read a Wgsl.Buffer instead"))
		Tag(name) => match Layout.emit_of(node.ty) {
			# A tag of an output kind is its struct: `Skip` has tag 0 and zero values.
			Ok(emit) => {
				sname = Walk.ty_str(ctx, node.ty)?
				if name == "Skip" {
					zeros = emit.fields.drop_first(1).map_try(|field| if (field.name == "at") Ok("0u") else Ok("${Walk.ty_str(ctx, field.ty)?}()"))?
					Ok("${sname}(${Str.join_with(["0u"].concat(zeros), ", ")})")
				} else {
					Ok("${sname}(${Str.join_with(["1u"].concat(Walk.emit_vals(ctx, node.args)?), ", ")})")
				}
			}
			Err(_) => Err(Unsupported("WGSL has no tag unions, so `${name}` has no WGSL form; use a U32 code or a Bool"))
		}
		Payload(name, _) => Err(Unsupported("WGSL has no tag unions, so `${name}` has no payload to read; a `?` or a match on a Try needs one"))
		OptField(name) => Err(Unsupported("`${name}` may be absent, and WGSL has no form for a field that is not there"))
		Derived(method, _) => Err(Unsupported("`${method}` is derived by the compiler, and WGSL has no form for it"))
		Switch(_) | Loop(_) | ForRange(_) | ForList(_) | And(_) | Or(_) => Err(Unsupported("a statement where an expression was expected"))
	}

	## A switch with outputs: one `var` per output, then an `if` chain whose arms
	## assign them.
	value_switch : Ctx, U32, Code.Node, _ -> Try(List(Str), Refusal)
	value_switch = |ctx, n, node, sw| {
		decls = sw.outputs.map_with_index(|ty, k| (ty, k))
			.map_try(|(ty, k)| Ok("${ctx.indent}var n${n.to_str()}_${k.to_str()} : ${Walk.ty_str(ctx, ty)?};"))?
		arms = Walk.if_chain({ ..ctx, on_value: Assign(n) }, node, sw.arms)?
		Ok(List.concat(decls, arms))
	}

	## `if` arms for the keys of a switch: a Bool test, or a number against literals
	## with a `Default` arm last.
	if_chain : Ctx, Code.Node, List({ key : Code.Key, region : Code.Region }) -> Try(List(Str), Refusal)
	if_chain = |ctx, node, arms| {
		i = ctx.indent
		test = match node.args {
			[scrutinee] => Walk.emit_val(ctx, scrutinee)?
			_ => return Err(Unsupported("a switch with no scrutinee"))
		}
		inner = Walk.deeper(ctx)
		match arms {
			[{ key: Lit(Bool(Bool.False)), region: no }, { key: Lit(Bool(Bool.True)), region: yes }] => {
				yes_lines = Walk.emit_region(inner, yes)?
				no_lines = Walk.emit_region(inner, no)?
				Ok(List.concat(List.concat(List.concat(["${i}if (${test}) {"], yes_lines), ["${i}} else {"]), List.concat(no_lines, ["${i}}"])))
			}
			_ => {
				parts = arms.fold_try(
					{ lines: [], first: Bool.True },
					|acc, arm| {
						body = Walk.emit_region(inner, arm.region)?
						head = match arm.key {
							Lit(lit) => {
								value = Builtins.emit_literal(lit, node.ty)?
								cond = "(${test} == ${Walk.literal_for(lit, value)})"
								if (acc.first) "${i}if ${cond} {" else "${i}} else if ${cond} {"
							}
							Default => if (acc.first) "${i}{" else "${i}} else {"
							Tag(name) => return Err(Unsupported("WGSL has no tag unions, so a match on `${name}` has no WGSL form; use a U32 code or a Bool"))
							Len(_) | AtLeast(_) => return Err(Unsupported("WGSL has no lists to match on"))
						}
						Ok({ lines: List.concat(List.concat(acc.lines, [head]), body), first: Bool.False })
					},
				)?
				Ok(List.concat(parts.lines, ["${i}}"]))
			}
		}
	}

	## A literal key is typed by the scrutinee; `literal` already wrote it.
	literal_for : Code.Lit, Str -> Str
	literal_for = |_lit, text| text

	## A general loop: a `var` per slot and per output, then `loop { body }`.
	general_loop : Ctx, U32, Code.Node, { body : Code.Region, outputs : List(Code.Ty) } -> Try(List(Str), Refusal)
	general_loop = |ctx, n, node, loop| {
		i = ctx.indent
		inits = Walk.emit_vals(ctx, node.args)?
		slots = List.map2(loop.body.params, inits, |ty, init| (ty, init)).map_with_index(|(ty, init), k| (ty, init, k))
			.map_try(|(ty, init, k)| Ok("${i}var a${n.to_str()}_${k.to_str()} : ${Walk.ty_str(ctx, ty)?} = ${init};"))?
		outs = Walk.output_vars(ctx, n, loop.outputs)?
		body = Walk.emit_region({ ..(Walk.deeper(ctx)), loop: InLoop({ node: n, counted: Bool.False }), join: NoJoin }, loop.body)?
		Ok(List.concat(List.concat(slots, outs), List.concat(List.concat(["${i}loop {"], body), ["${i}}"])))
	}

	## A counted loop: the index is slot 0, the end test is at the top of each turn,
	## and `continue` adds one to the index.
	range_loop : Ctx, U32, Code.Node, { inclusive : Bool, body : Code.Region } -> Try(List(Str), Refusal)
	range_loop = |ctx, n, node, loop| {
		i = ctx.indent
		(start, stop, inits) = match node.args {
			[a, b, .. as rest] => (Walk.emit_val(ctx, a)?, Walk.emit_val(ctx, b)?, Walk.emit_vals(ctx, rest)?)
			_ => return Err(Unsupported("a counted loop with no bounds"))
		}
		index_ty = Walk.ty_str(ctx, List.first(loop.body.params) ?? U32)?
		slot_tys = List.drop_first(loop.body.params, 1)
		slots = List.map2(slot_tys, inits, |ty, init| (ty, init)).map_with_index(|(ty, init), k| (ty, init, k + 1))
			.map_try(|(ty, init, k)| Ok("${i}var a${n.to_str()}_${k.to_str()} : ${Walk.ty_str(ctx, ty)?} = ${init};"))?
		outs = Walk.output_vars(ctx, n, slot_tys)?
		index = "a${n.to_str()}_0"
		op = if (loop.inclusive) "<=" else "<"
		done = inits.map_with_index(|_, k| "${i}\t\tn${n.to_str()}_${k.to_str()} = a${n.to_str()}_${(k + 1).to_str()};")
		exit = List.concat(List.concat(["${i}\tif (!(${index} ${op} ${stop})) {"], done), ["${i}\t\tbreak;", "${i}\t}"])
		body = Walk.emit_region({ ..(Walk.deeper(ctx)), loop: InLoop({ node: n, counted: Bool.True }), join: NoJoin }, loop.body)?
		head = List.concat(List.concat(List.concat(["${i}var ${index} : ${index_ty} = ${start};"], slots), outs), ["${i}loop {"])
		_ = index_ty
		Ok(List.concat(List.concat(head, exit), List.concat(body, ["${i}}"])))
	}

	output_vars : Ctx, U32, List(Code.Ty) -> Try(List(Str), Refusal)
	output_vars = |ctx, n, tys|
		tys.map_with_index(|ty, k| (ty, k))
			.map_try(|(ty, k)| Ok("${ctx.indent}var n${n.to_str()}_${k.to_str()} : ${Walk.ty_str(ctx, ty)?};"))

	## `and` and `or`: the first operand, then each region only while the result is
	## still open.
	emit_connective : Ctx, U32, Code.Node, List(Code.Region), Bool -> Try(List(Str), Refusal)
	emit_connective = |ctx, n, node, regions, is_and| {
		name = "n${n.to_str()}_0"
		first = match node.args {
			[only] => Walk.emit_val(ctx, only)?
			_ => return Err(Unsupported("an `and` or `or` with no first operand"))
		}
		test = if (is_and) name else "!${name}"
		nested = Walk.nest_operands(ctx, test, n, regions)?
		Ok(List.concat(["${ctx.indent}var ${name} : bool = ${first};"], nested))
	}

	## Each operand region inside the `if` of the one before it.
	nest_operands : Ctx, Str, U32, List(Code.Region) -> Try(List(Str), Refusal)
	nest_operands = |ctx, test, n, regions| match regions {
		[] => Ok([])
		[first, .. as rest] => {
			inner = { ..(Walk.deeper(ctx)), on_value: Assign(n) }
			body = Walk.emit_region(inner, first)?
			after = Walk.nest_operands(inner, test, n, rest)?
			Ok(List.concat(List.concat(["${ctx.indent}if (${test}) {"], body), List.concat(after, ["${ctx.indent}}"])))
		}
	}

	## The statements that end a region.
	end_stmts : Ctx, Code.End -> Try(List(Str), Refusal)
	end_stmts = |ctx, end| {
		i = ctx.indent
		match end {
			Value(values) => match ctx.on_value {
				Output => match values {
					[only] => Ok(Output.write(ctx.output, ctx.indent, Walk.item_val(ctx, only)?))
					_ => Err(Unsupported("a kernel returns one value"))
				}
				Returns => match values {
					[only] => Ok(["${i}return ${Walk.emit_val(ctx, only)?};"])
					_ => Err(Unsupported("a function returns one value"))
				}
				Assign(n) => Walk.emit_assign(ctx, "n${n.to_str()}", 0, values)
			}
			Return(value) =>
				if ctx.root {
					Ok(Output.write(ctx.output, ctx.indent, Walk.item_val(ctx, value)?))
				} else {
					Ok(["${i}return ${Walk.emit_val(ctx, value)?};"])
				}
			Continue(values) => match ctx.loop {
				InLoop({ node, counted }) => {
					first = if (counted) 1 else 0
					step = if (counted) ["${i}a${node.to_str()}_0 = a${node.to_str()}_0 + 1;"] else []
					assigned = Walk.emit_assign(ctx, "a${node.to_str()}", first, values)?
					Ok(List.concat(List.concat(assigned, step), ["${i}continue;"]))
				}
				NoLoop => Err(Unsupported("a `continue` outside a loop"))
			}
			Break(values) => match ctx.loop {
				InLoop({ node, counted: _ }) => {
					assigned = Walk.emit_assign(ctx, "n${node.to_str()}", 0, values)?
					Ok(List.concat(assigned, ["${i}break;"]))
				}
				NoLoop => Err(Unsupported("a `break` outside a loop"))
			}
			Jump({ join, args }) => match ctx.join {
				InJoin(owner) =>
					if join == 0 {
						Walk.emit_assign(ctx, "a${owner.to_str()}", 0, args)
					} else {
						Err(Unsupported("a branch with several joins"))
					}
				NoJoin => Err(Unsupported("a jump with no join"))
			}
			Branch(s) => Walk.emit_branch(ctx, s)
		}
	}

	## The root's result as its binding holds it. Several outputs are stored one by one.
	item_val : Ctx, Code.Val -> Try(Str, Refusal)
	item_val = |ctx, v| {
		text = Walk.emit_val(ctx, v)?
		match ctx.output {
			Buffer => Layout.store(ctx.structs, ctx.row.result, text)
			Surface | Writes(_, _) => Ok(text)
		}
	}

	## Assign values to `<prefix>_<first>`, `<prefix>_<first + 1>`, and so on, through
	## temporaries, so that a value that reads a target sees its old value.
	emit_assign : Ctx, Str, U64, List(Code.Val) -> Try(List(Str), Refusal)
	emit_assign = |ctx, prefix, first, values| {
		i = ctx.indent
		texts = Walk.emit_vals(ctx, values)?
		indexed = texts.map_with_index(|text, k| (text, k))
		temps = indexed.map(|(text, k)| "${i}let ${prefix}_t${k.to_str()} = ${text};")
		sets = indexed.map(|(_, k)| "${i}${prefix}_${(k + first).to_str()} = ${prefix}_t${k.to_str()};")
		Ok(List.concat(temps, sets))
	}

	## An exiting switch: one `var` per parameter of its join, the `if` chain, then
	## the join, which ends the region.
	emit_branch : Ctx, U32 -> Try(List(Str), Refusal)
	emit_branch = |ctx, s| {
		node = ctx.row.node(s)
		sw = match node.op {
			Switch(found) => found
			_ => return Err(Unsupported("a branch on a node that is not a switch"))
		}
		match sw.joins {
			[] => match Walk.if_chain(ctx, node, sw.arms) {
				Ok(lines) => Ok(lines)
				Err(error) => Err(Walk.placed(ctx, s, error))
			}
			[join] => {
				decls = join.params.map_with_index(|ty, k| (ty, k))
					.map_try(|(ty, k)| Ok("${ctx.indent}var a${s.to_str()}_${k.to_str()} : ${Walk.ty_str(ctx, ty)?};"))?
				arms = Walk.if_chain({ ..ctx, join: InJoin(s) }, node, sw.arms)?
				after = Walk.emit_region(ctx, join)?
				Ok(List.concat(List.concat(decls, arms), after))
			}
			_ => Err(Unsupported("a branch with several joins"))
		}
	}

	## One builtin call; `Wgsl.Buffer.at` by its id.
	emit_prim : Ctx, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, Code.Node -> Try(Str, Refusal)
	emit_prim = |ctx, p, node| {
		if p.id == ctx.buffer_prim {
			return Walk.buffer_at(ctx, node)
		}
		if p.id == ctx.own_prim {
			return match node.args {
				[value] => Walk.emit_val(ctx, value)
				_ => Err(Unsupported("`Wgsl.own` takes one value"))
			}
		}
		# An owner WGSL lacks names the method: `List.len` says more than its U64 result.
		if !Builtins.has_owner(p.owner) {
			return Builtins.builtin(p, [])
		}
		# A result type WGSL lacks names the type, which says more than the method.
		_ = Walk.ty_str(ctx, node.ty)?
		args = Walk.emit_vals(ctx, node.args)?
		Builtins.builtin(p, args)
	}

	## `buffer.at(index)`: an index into the binding `in_<name>`.
	buffer_at : Ctx, Code.Node -> Try(Str, Refusal)
	buffer_at = |ctx, node| match node.args {
		[buffer, index] =>
			match Walk.binding_of(ctx, buffer) {
				Ok(name) => Layout.load(ctx.structs, node.ty, "in_${name}[${Walk.emit_val(ctx, index)?}]")
				Err(_) => Err(Unsupported("`at` reads a buffer that is a field of the kernel's inputs, or a buffer parameter of a helper function; this buffer is neither"))
			}
		_ => Err(Unsupported("`at` takes a buffer and an index"))
	}
}

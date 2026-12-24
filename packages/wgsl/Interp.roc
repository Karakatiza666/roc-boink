# Evaluate a described kernel on the CPU, one invocation at a time.
#
# A kernel is ordinary Roc, so an `expect` can call it. This runs the description of it
# instead, with the semantics the translator gives each node, so that comparing the two
# checks the description: `F32` math stays `F32`, a checked integer operation that
# overflows is an `Overflow` error as Roc crashes there (the WGSL kernel wraps), and a
# wrapping one wraps. `pack` and `unpack` turn values into the
# bytes of a buffer and back, by the kernel's layout.
import Interface
import Ty
import Wgsl

Interp :: {}.{

	## A value of a kernel. A record keeps its fields by name; a buffer is the name of
	## its input binding.
	Value := [F32(F32), I32(I32), U32(U32), U8(U8), Boolean(Bool), Fields(List({ name : Str, value : Value })), Tuple(List(Value)), Buffer(Str), Unset].{
		to_str : Value -> Str
		to_str = |value| match value {
			F32(f) => f.to_str()
			I32(n) => n.to_str()
			U32(n) => n.to_str()
			U8(n) => n.to_str()
			Boolean(flag) => if (flag) "true" else "false"
			Fields(fields) => "{ ${Str.join_with(fields.map(|field| "${field.name}: ${field.value.to_str()}"), ", ")} }"
			Tuple(items) => "(${Str.join_with(items.map(|item| item.to_str()), ", ")})"
			Buffer(name) => "<buffer ${name}>"
			Unset => "<unset>"
		}

		is_eq : Value, Value -> Bool
		is_eq = |a, b| a.to_str() == b.to_str()

		get_field : Value, Str -> Try(Value, [NoField(Str)])
		get_field = |value, name| match value {
			Fields(fields) => match fields.find_first(|f| f.name == name) {
				Ok(found) => Ok(found.value)
				Err(_) => Err(NoField(name))
			}
			_ => Err(NoField(name))
		}
	}

	## Why an invocation has no value. `Overflow` and `Crashed` are where Roc crashes.
	Error := [Unbound(Str), Unsupported(Str), Overflow(Str), Crashed(Str), OutOfRange(Str)].{
		is_eq : _

		to_str : Error -> Str
		to_str = |error| match error {
			Unbound(why) => "unbound: ${why}"
			Unsupported(why) => "unsupported: ${why}"
			Overflow(why) => "overflow: ${why}"
			Crashed(why) => "crashed: ${why}"
			OutOfRange(why) => "out of range: ${why}"
		}
	}

	## The input buffers of a dispatch, by the field names of the kernel's inputs.
	Buffers : List({ name : Str, items : List(Value) })

	## What one row evaluates in: its arguments, the value of each node, the arguments of
	## each region owner, and the input buffers.
	Env : { args : List(Value), nodes : List(Value), owners : List({ owner : U32, values : List(Value) }), buffers : Buffers }

	## How a region ends after its nodes ran.
	Exit : [Done(List(Value)), Jump(U32, List(Value)), Returned(Value), Next(List(Value)), Stop(List(Value))]

	## One invocation: the root row of `graph` at index `index`.
	run : Code.Graph, Buffers, U32 -> Try(Value, Error)
	run = |graph, buffers, index| {
		root = graph.root_row()
		inputs = match List.get(root.params, 1) {
			Ok(ty) => Interp.buffer_fields(ty)
			Err(_) => []
		}
		args = [Value.Fields([{ name: "index", value: Value.U32(index) }]), Value.Fields(inputs)]
		Interp.call_row(graph, root, args, buffers)
	}

	## Every invocation from 0 to `count - 1`.
	dispatch : Code.Graph, Buffers, U32 -> Try(List(Value), Error)
	dispatch = |graph, buffers, count| {
		var $out = []
		var $i = 0
		while $i < count {
			$out = $out.append(Interp.run(graph, buffers, $i)?)
			$i = $i + 1
		}
		Ok($out)
	}

	## `dispatch`, with the items of each output apart: by the field name for a record of
	## `Wgsl.Own`, else `result` (or `surface`).
	run_outputs : Code.Graph, Buffers, U32 -> Try(List({ name : Str, items : List(Value) }), Error)
	run_outputs = |graph, buffers, count| {
		result = graph.root_row().result
		outputs = match Interface.outputs_of(result) {
			Ok(found) => found
			Err(error) => return Err(Unsupported(error.to_str()))
		}
		values = Interp.dispatch(graph, buffers, count)?
		match outputs {
			Whole(ty) => Ok([{ name: if (Ty.is_named(ty, "Wgsl.Rgba")) "surface" else "result", items: values }])
			Several(fields) => fields.map_try(
				|field| {
					items = values.map_try(
						|value| match value.get_field(field.name) {
							Ok(item) => Ok(item)
							Err(_) => Err(Unbound("output ${field.name}"))
						},
					)?
					Ok({ name: field.name, items })
				},
			)
		}
	}

	buffer_fields : Code.Ty -> List({ name : Str, value : Value })
	buffer_fields = |ty| match ty {
		Record(fields) => fields.map(|f| { name: f.name, value: Value.Buffer(f.name) })
		Named(_, _, backing) => Interp.buffer_fields(backing)
		_ => []
	}

	call_row : Code.Graph, Code.Row, List(Value), Buffers -> Try(Value, Error)
	call_row = |graph, row, args, buffers| {
		env = { args, nodes: List.repeat(Value.Unset, row.nodes.len()), owners: [], buffers }
		(_, exit) = Interp.run_region(graph, row, env, row.body)?
		match exit {
			Done([only]) => Ok(only)
			Returned(value) => Ok(value)
			Done(_) => Err(Unsupported("a row that ends in several values"))
			Jump(_, _) | Next(_) | Stop(_) => Err(Unsupported("a row that ends outside a loop or a join"))
		}
	}

	## Run the nodes of a region, then its end.
	run_region : Code.Graph, Code.Row, Env, Code.Region -> Try((Env, Exit), Error)
	run_region = |graph, row, start, reg| {
		var $env = start
		for n in reg.nodes {
			node = row.node(n)
			exiting = match node.op {
				Switch(sw) => sw.outputs.is_empty()
				_ => Bool.False
			}
			if !exiting {
				match Interp.run_node(graph, row, $env, n, node)? {
					Ok(next) => {
						$env = next
					}
					Err(value) => return Ok(($env, Returned(value)))
				}
			}
		}
		env = $env
		match reg.end {
			Value(values) => Ok((env, Done(Interp.reads(env, values)?)))
			Return(value) => Ok((env, Returned(Interp.read(env, value)?)))
			Continue(values) => Ok((env, Next(Interp.reads(env, values)?)))
			Break(values) => Ok((env, Stop(Interp.reads(env, values)?)))
			Jump({ join, args }) => Ok((env, Jump(join, Interp.reads(env, args)?)))
			Branch(s) => Interp.run_branch(graph, row, env, s)
		}
	}

	## An exiting switch: the arm its test selects; a jump runs the join.
	run_branch : Code.Graph, Code.Row, Env, U32 -> Try((Env, Exit), Error)
	run_branch = |graph, row, env, s| {
		node = row.node(s)
		sw = match node.op {
			Switch(found) => found
			_ => return Err(Unsupported("a branch on a node that is not a switch"))
		}
		arm = Interp.pick_arm(env, node, sw.arms)?
		(after, exit) = Interp.run_region(graph, row, env, arm)?
		match exit {
			Jump(join, args) => match List.get(sw.joins, join.to_u64()) {
				Ok(joined) => Interp.run_region(graph, row, Interp.set_owner(after, s, args), joined)
				Err(_) => Err(Unsupported("a jump to a join the switch does not have"))
			}
			_ => Ok((after, exit))
		}
	}

	## The region of the arm whose key matches the scrutinee.
	pick_arm : Env, Code.Node, List({ key : Code.Key, region : Code.Region }) -> Try(Code.Region, Error)
	pick_arm = |env, node, arms| {
		test = match node.args {
			[scrutinee] => Interp.read(env, scrutinee)?
			_ => return Err(Unsupported("a switch with no scrutinee"))
		}
		var $found = Err(Unsupported("a switch with no arm for ${test.to_str()}"))
		for arm in arms {
			if $found.is_err() {
				hit = match arm.key {
					Lit(lit) => Interp.lit_value(lit, node.ty).map_ok(|v| v.is_eq(test)) ?? Bool.False
					Default => Bool.True
					Tag(_) | Len(_) | AtLeast(_) => Bool.False
				}
				if hit {
					$found = Ok(arm.region)
				}
			}
		}
		$found
	}

	set_owner : Env, U32, List(Value) -> Env
	set_owner = |env, owner, values| {
		rest = env.owners.drop_if(|o| o.owner == owner)
		{ ..env, owners: rest.append({ owner, values }) }
	}

	set_node : Env, U32, Value -> Env
	set_node = |env, n, value| { ..env, nodes: List.set(env.nodes, n.to_u64(), value) ?? env.nodes }

	## Run one node. `Err(value)` is a `return` out of the row from inside the node.
	run_node : Code.Graph, Code.Row, Env, U32, Code.Node -> Try(Try(Env, Value), Error)
	run_node = |graph, row, env, n, nd| match nd.op {
		Switch(sw) => {
			arm = Interp.pick_arm(env, nd, sw.arms)?
			(after, exit) = Interp.run_region(graph, row, env, arm)?
			match exit {
				Done(values) => Ok(Ok(Interp.set_node(after, n, Value.Tuple(values))))
				Returned(value) => Ok(Err(value))
				_ => Err(Unsupported("a value switch whose arm leaves it"))
			}
		}
		Loop(loop) => Interp.run_loop(graph, row, env, n, loop.body, Interp.reads(env, nd.args)?, NoIndex)
		ForRange(loop) => match nd.args {
			[a, b, .. as rest] => {
				start = Interp.read(env, a)?
				stop = Interp.read(env, b)?
				Interp.run_loop(graph, row, env, n, loop.body, Interp.reads(env, rest)?, Index({ at: start, stop, inclusive: loop.inclusive }))
			}
			_ => Err(Unsupported("a counted loop with no bounds"))
		}
		ForList(_) => Err(Unsupported("a `for` over a list"))
		And(regions) => Interp.run_connective(graph, row, env, n, nd, regions, Bool.True)
		Or(regions) => Interp.run_connective(graph, row, env, n, nd, regions, Bool.False)
		_ => Ok(Ok(Interp.set_node(env, n, Interp.eval_expr(graph, env, nd)?)))
	}

	## A loop: the body runs with the slots (after the index of a counted loop) until a
	## `break` gives the outputs or the index reaches its end.
	run_loop : Code.Graph, Code.Row, Env, U32, Code.Region, List(Value), [NoIndex, Index({ at : Value, stop : Value, inclusive : Bool })] -> Try(Try(Env, Value), Error)
	run_loop = |graph, row, env, n, body, init, counter| {
		var $slots = init
		var $counter = counter
		var $env = env
		var $result = Err(Unsupported("a loop that never ended"))
		var $running = Bool.True
		while $running {
			ended = match $counter {
				Index({ at, stop, inclusive }) => !(Interp.in_range(at, stop, inclusive)?)
				NoIndex => Bool.False
			}
			if ended {
				$result = Ok(Ok(Interp.set_node($env, n, Value.Tuple($slots))))
				$running = Bool.False
			} else {
				args = match $counter {
					Index({ at, stop: _, inclusive: _ }) => List.prepend($slots, at)
					NoIndex => $slots
				}
				(after, exit) = Interp.run_region(graph, row, Interp.set_owner($env, n, args), body)?
				$env = after
				match exit {
					Next(values) => {
						$slots = values
						$counter = match $counter {
							Index({ at, stop, inclusive }) => Index({ at: Interp.increment(at)?, stop, inclusive })
							NoIndex => NoIndex
						}
					}
					Stop(values) => {
						$result = Ok(Ok(Interp.set_node($env, n, Value.Tuple(values))))
						$running = Bool.False
					}
					Returned(value) => {
						$result = Ok(Err(value))
						$running = Bool.False
					}
					Done(_) | Jump(_, _) => {
						$result = Err(Unsupported("a loop body that ends in a value"))
						$running = Bool.False
					}
				}
			}
		}
		$result
	}

	in_range : Value, Value, Bool -> Try(Bool, Error)
	in_range = |at, stop, inclusive| match (at, stop) {
		(I32(a), I32(b)) => Ok(if (inclusive) a <= b else a < b)
		(U32(a), U32(b)) => Ok(if (inclusive) a <= b else a < b)
		_ => Err(Unsupported("a counted loop over ${at.to_str()}"))
	}

	increment : Value -> Try(Value, Error)
	increment = |at| match at {
		I32(a) => Ok(Value.I32(a.plus_wrap(1)))
		U32(a) => Ok(Value.U32(a.plus_wrap(1)))
		_ => Err(Unsupported("a counted loop over ${at.to_str()}"))
	}

	run_connective : Code.Graph, Code.Row, Env, U32, Code.Node, List(Code.Region), Bool -> Try(Try(Env, Value), Error)
	run_connective = |graph, row, env, n, nd, regions, is_and| {
		first = match nd.args {
			[only] => Interp.boolean(Interp.read(env, only)?)?
			_ => return Err(Unsupported("an `and` or `or` with no first operand"))
		}
		var $value = first
		var $env = env
		for reg in regions {
			if $value == is_and {
				(after, exit) = Interp.run_region(graph, row, $env, reg)?
				$env = after
				$value = match exit {
					Done([only]) => Interp.boolean(only)?
					_ => return Err(Unsupported("an operand that does not end in one value"))
				}
			}
		}
		Ok(Ok(Interp.set_node($env, n, Value.Tuple([Value.Boolean($value)]))))
	}

	boolean : Value -> Try(Bool, Error)
	boolean = |value| match value {
		Boolean(flag) => Ok(flag)
		_ => Err(Unsupported("a Bool was expected, not ${value.to_str()}"))
	}

	read : Env, Code.Val -> Try(Value, Error)
	read = |env, v| match v {
		Param(k) => match List.get(env.args, k.to_u64()) {
			Ok(value) => Ok(value)
			Err(_) => Err(Unbound("parameter ${k.to_str()}"))
		}
		Node(n) => match List.get(env.nodes, n.to_u64()) {
			Ok(Tuple([only])) => Ok(only)
			Ok(Unset) => Err(Unbound("node ${n.to_str()}"))
			Ok(value) => Ok(value)
			Err(_) => Err(Unbound("node ${n.to_str()}"))
		}
		Out({ node, k }) => match List.get(env.nodes, node.to_u64()) {
			Ok(Tuple(items)) => match List.get(items, k.to_u64()) {
				Ok(value) => Ok(value)
				Err(_) => Err(Unbound("output ${k.to_str()} of node ${node.to_str()}"))
			}
			_ => Err(Unbound("outputs of node ${node.to_str()}"))
		}
		Arg({ owner, k }) => match env.owners.find_first(|o| o.owner == owner) {
			Ok(found) => match List.get(found.values, k.to_u64()) {
				Ok(value) => Ok(value)
				Err(_) => Err(Unbound("argument ${k.to_str()} of node ${owner.to_str()}"))
			}
			Err(_) => Err(Unbound("arguments of node ${owner.to_str()}"))
		}
		Input(k) => Err(Unbound("input slot ${k.to_str()}"))
	}

	reads : Env, List(Code.Val) -> Try(List(Value), Error)
	reads = |env, vs| vs.map_try(|v| Interp.read(env, v))

	## A node with one output and no regions.
	eval_expr : Code.Graph, Env, Code.Node -> Try(Value, Error)
	eval_expr = |graph, env, nd| match nd.op {
		Lit(lit) => Interp.lit_value(lit, nd.ty)
		Prim(p) => Interp.call_prim(env, p, nd)
		Call(id) => Interp.call_row(graph, graph.row(id), Interp.reads(env, nd.args)?, env.buffers)
		Record(names) => {
			values = Interp.reads(env, nd.args)?
			Ok(Value.Fields(List.map2(names, values, |name, value| { name, value })))
		}
		Tuple => Ok(Value.Tuple(Interp.reads(env, nd.args)?))
		Wrap(_) | Unwrap => match nd.args {
			[only] => Interp.read(env, only)
			_ => Err(Unsupported("a wrap of more than one value"))
		}
		Field(name) => match nd.args {
			[only] => match Interp.read(env, only)?.get_field(name) {
				Ok(value) => Ok(value)
				Err(_) => Err(Unbound("field ${name}"))
			}
			_ => Err(Unsupported("a field read of more than one value"))
		}
		Index(position) => match nd.args {
			[only] => match Interp.read(env, only)? {
				Tuple(items) => match List.get(items, position) {
					Ok(value) => Ok(value)
					Err(_) => Err(Unbound("tuple item ${position.to_str()}"))
				}
				_ => Err(Unsupported("a tuple read of a value that is not a tuple"))
			}
			_ => Err(Unsupported("a tuple read of more than one value"))
		}
		Crash => Err(Crashed("crash"))
		_ => Err(Unsupported("a node the translator refuses"))
	}

	lit_value : Code.Lit, Code.Ty -> Try(Value, Error)
	lit_value = |lit, ty| match lit {
		Frac(number, _) => Ok(Value.F32(number.to_f32_wrap()))
		Int(number, lit_ty) => match lit_ty {
			I32 => Ok(Value.I32(number.to_i32_wrap()))
			U32 => Ok(Value.U32(number.to_u32_wrap()))
			U8 => Ok(Value.U8(number.to_u8_wrap()))
			_ => Err(Unsupported("an integer literal of `${lit_ty.name()}`"))
		}
		Bool(flag) => Ok(Value.Boolean(flag))
		Numeral(n) => match ty {
			F32 => F32.from_numeral(n).map_ok(|x| Value.F32(x)).map_err(|_| Unsupported("numeral"))
			I32 => I32.from_numeral(n).map_ok(|x| Value.I32(x)).map_err(|_| Unsupported("numeral"))
			U32 => U32.from_numeral(n).map_ok(|x| Value.U32(x)).map_err(|_| Unsupported("numeral"))
			_ => Err(Unsupported("a numeral of `${ty.name()}`"))
		}
		Fixed(_) | Str(_) | Bytes(_) => Err(Unsupported("a literal with no WGSL form"))
	}

	## One builtin call, with Roc's semantics for each type.
	call_prim : Env, { owner : Str, method : Str, id : Code.PrimId, evidence : List(Code.Evidence) }, Code.Node -> Try(Value, Error)
	call_prim = |env, p, nd| {
		args = Interp.reads(env, nd.args)?
		if p.id == Code.prim(Wgsl.Buffer.at) {
			return Interp.buffer_at(env, args)
		}
		if p.id == Code.prim(Wgsl.own) {
			return match args {
				[value] => Ok(value)
				_ => Err(Unsupported("`Wgsl.own` of more than one value"))
			}
		}
		name = "${p.owner}.${p.method}"
		fold_f = |f| Interp.fold_f32(args, name, f)
		fold_i = |f| Interp.fold_i32(args, name, f)
		fold_u = |f| Interp.fold_u32(args, name, f)
		match (p.method, args) {
			("not", [Boolean(a)]) => Ok(Value.Boolean(!a))
			("is_eq", [Boolean(a), .. as rest]) => Ok(
				Value.Boolean(
					rest.fold(
						a,
						|acc, b| match b {
							Boolean(x) => acc == x
							_ => acc
						},
					),
				),
			) # parity of a chain
			("plus", [F32(_), ..]) => fold_f(|a, b| Ok(a + b))
			("minus", [F32(_), ..]) => fold_f(|a, b| Ok(a - b))
			("times", [F32(_), ..]) => fold_f(|a, b| Ok(a * b))
			("div_by", [F32(_), ..]) => fold_f(|a, b| Ok(a / b))
			("div_trunc_by", [F32(_), ..]) => fold_f(|a, b| Ok(F32.div_trunc_by(a, b)))
			("rem_by", [F32(_), ..]) => fold_f(|a, b| Ok(F32.rem_by(a, b)))
			("min", [F32(_), ..]) => fold_f(|a, b| Ok(F32.min(a, b)))
			("max", [F32(_), ..]) => fold_f(|a, b| Ok(F32.max(a, b)))
			("pow", [F32(_), ..]) => fold_f(|a, b| Ok(F32.pow(a, b)))
			("negate", [F32(a)]) => Ok(Value.F32(-a))
			("abs", [F32(a)]) => Ok(Value.F32(a.abs()))
			("sqrt", [F32(a)]) => Ok(Value.F32(a.sqrt()))
			("sin", [F32(a)]) => Ok(Value.F32(a.sin()))
			("cos", [F32(a)]) => Ok(Value.F32(a.cos()))
			("tan", [F32(a)]) => Ok(Value.F32(a.tan()))
			("asin", [F32(a)]) => Ok(Value.F32(a.asin()))
			("acos", [F32(a)]) => Ok(Value.F32(a.acos()))
			("atan", [F32(a)]) => Ok(Value.F32(a.atan()))
			("is_nan", [F32(a)]) => Ok(Value.Boolean(a.is_nan()))
			("is_zero", [F32(a)]) => Ok(Value.Boolean(a == 0))
			("is_lt", [F32(a), F32(b)]) => Ok(Value.Boolean(a < b))
			("is_lte", [F32(a), F32(b)]) => Ok(Value.Boolean(a <= b))
			("is_gt", [F32(a), F32(b)]) => Ok(Value.Boolean(a > b))
			("is_gte", [F32(a), F32(b)]) => Ok(Value.Boolean(a >= b))
			("is_eq", [F32(a), F32(b)]) => Ok(Value.Boolean(a.is_float_eq(b)))
			("to_bits", [F32(a)]) => Ok(Value.U32(a.to_bits()))
			("from_bits", [U32(a)]) => Ok(Value.F32(F32.from_bits(a)))
			("to_f32", [F32(a)]) | ("to_f32_wrap", [F32(a)]) => Ok(Value.F32(a))
			("to_i32_wrap", [F32(a)]) => Ok(Value.I32(a.to_i32_wrap()))
			("to_u32_wrap", [F32(a)]) => Ok(Value.U32(a.to_u32_wrap()))
			("plus", [I32(_), ..]) => fold_i(|a, b| a.plus_try(b).map_err(|_| Overflow(name)))
			("minus", [I32(_), ..]) => fold_i(|a, b| a.minus_try(b).map_err(|_| Overflow(name)))
			("times", [I32(_), ..]) => fold_i(|a, b| a.times_try(b).map_err(|_| Overflow(name)))
			("plus_wrap", [I32(_), ..]) => fold_i(|a, b| Ok(a.plus_wrap(b)))
			("minus_wrap", [I32(_), ..]) => fold_i(|a, b| Ok(a.minus_wrap(b)))
			("times_wrap", [I32(_), ..]) => fold_i(|a, b| Ok(a.times_wrap(b)))
			("div_by", [I32(_), ..]) | ("div_trunc_by", [I32(_), ..]) => fold_i(|a, b| a.div_try(b).map_err(|_| Crashed(name)))
			("rem_by", [I32(_), ..]) => fold_i(|a, b| if (b == 0) Err(Crashed(name)) else Ok(a.rem_by(b)))
			("min", [I32(_), ..]) => fold_i(|a, b| Ok(a.min(b)))
			("max", [I32(_), ..]) => fold_i(|a, b| Ok(a.max(b)))
			("bitwise_and", [I32(_), ..]) => fold_i(|a, b| Ok(a.bitwise_and(b)))
			("bitwise_or", [I32(_), ..]) => fold_i(|a, b| Ok(a.bitwise_or(b)))
			("bitwise_xor", [I32(_), ..]) => fold_i(|a, b| Ok(a.bitwise_xor(b)))
			("bitwise_not", [I32(a)]) => Ok(Value.I32(a.bitwise_not()))
			("negate", [I32(a)]) => if (a == I32.lowest) Err(Overflow(name)) else Ok(Value.I32(-a))
			("abs", [I32(a)]) => if (a == I32.lowest) Err(Overflow(name)) else Ok(Value.I32(a.abs()))
			("is_zero", [I32(a)]) => Ok(Value.Boolean(a == 0))
			("is_lt", [I32(a), I32(b)]) => Ok(Value.Boolean(a < b))
			("is_lte", [I32(a), I32(b)]) => Ok(Value.Boolean(a <= b))
			("is_gt", [I32(a), I32(b)]) => Ok(Value.Boolean(a > b))
			("is_gte", [I32(a), I32(b)]) => Ok(Value.Boolean(a >= b))
			("is_eq", [I32(a), I32(b)]) => Ok(Value.Boolean(a == b))
			("shl_wrap", [I32(a), U8(s)]) => Ok(Value.I32(a.shl_wrap(s)))
			("shr_wrap", [I32(a), U8(s)]) => Ok(Value.I32(a.shr_wrap(s)))
			("shr_zf_wrap", [I32(a), U8(s)]) => Ok(Value.I32(a.shr_zf_wrap(s)))
			("to_f32", [I32(a)]) => Ok(Value.F32(a.to_f32()))
			("to_u32_wrap", [I32(a)]) => Ok(Value.U32(a.to_u32_wrap()))
			("to_i32", [I32(a)]) | ("to_i32_wrap", [I32(a)]) => Ok(Value.I32(a))
			("plus", [U32(_), ..]) => fold_u(|a, b| a.plus_try(b).map_err(|_| Overflow(name)))
			("minus", [U32(_), ..]) => fold_u(|a, b| a.minus_try(b).map_err(|_| Overflow(name)))
			("times", [U32(_), ..]) => fold_u(|a, b| a.times_try(b).map_err(|_| Overflow(name)))
			("plus_wrap", [U32(_), ..]) => fold_u(|a, b| Ok(a.plus_wrap(b)))
			("minus_wrap", [U32(_), ..]) => fold_u(|a, b| Ok(a.minus_wrap(b)))
			("times_wrap", [U32(_), ..]) => fold_u(|a, b| Ok(a.times_wrap(b)))
			("div_by", [U32(_), ..]) | ("div_trunc_by", [U32(_), ..]) => fold_u(|a, b| a.div_try(b).map_err(|_| Crashed(name)))
			("rem_by", [U32(_), ..]) => fold_u(|a, b| if (b == 0) Err(Crashed(name)) else Ok(a.rem_by(b)))
			("min", [U32(_), ..]) => fold_u(|a, b| Ok(a.min(b)))
			("max", [U32(_), ..]) => fold_u(|a, b| Ok(a.max(b)))
			("bitwise_and", [U32(_), ..]) => fold_u(|a, b| Ok(a.bitwise_and(b)))
			("bitwise_or", [U32(_), ..]) => fold_u(|a, b| Ok(a.bitwise_or(b)))
			("bitwise_xor", [U32(_), ..]) => fold_u(|a, b| Ok(a.bitwise_xor(b)))
			("bitwise_not", [U32(a)]) => Ok(Value.U32(a.bitwise_not()))
			("is_zero", [U32(a)]) => Ok(Value.Boolean(a == 0))
			("is_lt", [U32(a), U32(b)]) => Ok(Value.Boolean(a < b))
			("is_lte", [U32(a), U32(b)]) => Ok(Value.Boolean(a <= b))
			("is_gt", [U32(a), U32(b)]) => Ok(Value.Boolean(a > b))
			("is_gte", [U32(a), U32(b)]) => Ok(Value.Boolean(a >= b))
			("is_eq", [U32(a), U32(b)]) => Ok(Value.Boolean(a == b))
			("shl_wrap", [U32(a), U8(s)]) => Ok(Value.U32(a.shl_wrap(s)))
			("shr_wrap", [U32(a), U8(s)]) => Ok(Value.U32(a.shr_wrap(s)))
			("shr_zf_wrap", [U32(a), U8(s)]) => Ok(Value.U32(a.shr_zf_wrap(s)))
			("to_f32", [U32(a)]) => Ok(Value.F32(a.to_f32()))
			("to_i32_wrap", [U32(a)]) => Ok(Value.I32(a.to_i32_wrap()))
			("to_u32", [U32(a)]) | ("to_u32_wrap", [U32(a)]) => Ok(Value.U32(a))
			("pi", []) => Ok(Value.F32(F32.pi))
			("e", []) => Ok(Value.F32(F32.e))
			("tau", []) => Ok(Value.F32(F32.tau))
			_ => Err(Unsupported(name))
		}
	}

	fold_f32 : List(Value), Str, (F32, F32 -> Try(F32, Error)) -> Try(Value, Error)
	fold_f32 = |args, name, f| match args {
		[F32(first), .. as rest] => rest.fold_try(
			first,
			|acc, v| match v {
				F32(x) => f(acc, x)
				_ => Err(Unsupported(name))
			},
		).map_ok(|x| Value.F32(x))
		_ => Err(Unsupported(name))
	}

	fold_i32 : List(Value), Str, (I32, I32 -> Try(I32, Error)) -> Try(Value, Error)
	fold_i32 = |args, name, f| match args {
		[I32(first), .. as rest] => rest.fold_try(
			first,
			|acc, v| match v {
				I32(x) => f(acc, x)
				_ => Err(Unsupported(name))
			},
		).map_ok(|x| Value.I32(x))
		_ => Err(Unsupported(name))
	}

	fold_u32 : List(Value), Str, (U32, U32 -> Try(U32, Error)) -> Try(Value, Error)
	fold_u32 = |args, name, f| match args {
		[U32(first), .. as rest] => rest.fold_try(
			first,
			|acc, v| match v {
				U32(x) => f(acc, x)
				_ => Err(Unsupported(name))
			},
		).map_ok(|x| Value.U32(x))
		_ => Err(Unsupported(name))
	}

	buffer_at : Env, List(Value) -> Try(Value, Error)
	buffer_at = |env, args| match args {
		[Buffer(name), U32(index)] => match env.buffers.find_first(|b| b.name == name) {
			Ok(found) => match List.get(found.items, index.to_u64()) {
				Ok(item) => Ok(item)
				Err(_) => Err(OutOfRange("${name}[${index.to_str()}]"))
			}
			Err(_) => Err(Unbound("buffer ${name}"))
		}
		_ => Err(Unsupported("`at` of a value that is not an input buffer"))
	}

	# ---- Bytes ----

	## The bytes of a buffer: each leaf of each item at its offset, 4 bytes, little endian.
	pack : Wgsl.Slot, List(Value) -> Try(List(U8), Error)
	pack = |slot, items| items.fold_try(
		[],
		|bytes, item| {
			packed = slot.fields.fold_try(
				List.repeat(0, slot.stride.to_u64()),
				|acc, field| {
					value = if (slot.scalar) item else Interp.leaf(item, field.path)
					word = match (field.kind, value) {
						(F32, F32(f)) => f.to_bits()
						(I32, I32(n)) => n.to_u32_wrap()
						(U32, U32(n)) => n
						(Bool, Boolean(flag)) => if (flag) 1 else 0
						_ => return Err(Unsupported("`${field.path}` is not a ${Interp.kind_name(field.kind)} in ${item.to_str()}"))
					}
					Ok(Interp.put_word(acc, field.offset.to_u64(), word))
				},
			)?
			Ok(List.concat(bytes, packed))
		},
	)

	put_word : List(U8), U64, U32 -> List(U8)
	put_word = |bytes, at, word|
		Interp.le_bytes(word).map_with_index(|byte, k| (byte, k)).fold(bytes, |acc, (byte, k)| List.set(acc, at + k, byte) ?? acc)

	## The items of a buffer from its bytes.
	unpack : Wgsl.Slot, List(U8) -> Try(List(Value), Error)
	unpack = |slot, bytes| {
		if slot.stride == 0 or bytes.len() % slot.stride.to_u64() != 0 {
			return Err(OutOfRange("${bytes.len().to_str()} bytes for a stride of ${slot.stride.to_str()}"))
		}
		count = bytes.len() // slot.stride.to_u64()
		var $items = []
		var $at = 0
		while $at < count {
			base = $at * slot.stride.to_u64()
			fields = slot.fields.map(
				|field| {
					word = Interp.word_at(bytes, base + field.offset.to_u64())
					value = match field.kind {
						F32 => Value.F32(F32.from_bits(word))
						I32 => Value.I32(word.to_i32_wrap())
						U32 => Value.U32(word)
						Bool => Value.Boolean(word != 0)
					}
					{ path: field.path.split_on("."), value }
				},
			)
			item = if (slot.scalar) (List.first(fields).map_ok(|f| f.value) ?? Value.Unset) else Interp.tree(fields)
			$items = $items.append(item)
			$at = $at + 1
		}
		Ok($items)
	}

	## The value at a path of an item: a part names a record field or a tuple index.
	leaf : Value, Str -> Value
	leaf = |item, path| path.split_on(".").fold(
		item,
		|value, part| match value {
			Tuple(items) => List.get(items, U64.from_str(part) ?? items.len()) ?? Value.Unset
			_ => value.get_field(part) ?? Value.Unset
		},
	)

	## The item of its leaves in layout order. Leaves with one first part are next to
	## each other; a part that is a number is a tuple index (no field name is one).
	tree : List({ path : List(Str), value : Value }) -> Value
	tree = |leaves| {
		groups = leaves.fold(
			[],
			|acc, one| {
				head = List.first(one.path) ?? ""
				rest = { path: one.path.drop_first(1), value: one.value }
				match acc.last() {
					Ok(group) if group.name == head => acc.drop_last(1).append({ name: head, leaves: group.leaves.append(rest) })
					_ => acc.append({ name: head, leaves: [rest] })
				}
			},
		)
		children = groups.map(
			|group| {
				value = match group.leaves {
					[{ path: [], value: only }] => only
					_ => Interp.tree(group.leaves)
				}
				{ name: group.name, value }
			},
		)
		match List.first(children) {
			Ok(first) if U64.from_str(first.name).is_ok() => Value.Tuple(children.map(|child| child.value))
			_ => Value.Fields(children)
		}
	}

	kind_name : [F32, I32, U32, Bool] -> Str
	kind_name = |kind| match kind {
		Bool => "Bool"
		F32 => "F32"
		I32 => "I32"
		U32 => "U32"
	}

	le_bytes : U32 -> List(U8)
	le_bytes = |w| [w.bitwise_and(0xFF).to_u8_wrap(), w.shr_zf_wrap(8).bitwise_and(0xFF).to_u8_wrap(), w.shr_zf_wrap(16).bitwise_and(0xFF).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]

	word_at : List(U8), U64 -> U32
	word_at = |bytes, at| {
		b = |k| (List.get(bytes, at + k) ?? 0).to_u32()
		b(0).bitwise_or(b(1).shl_wrap(8)).bitwise_or(b(2).shl_wrap(16)).bitwise_or(b(3).shl_wrap(24))
	}
}

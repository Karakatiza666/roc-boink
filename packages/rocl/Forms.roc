import Doc
import Lex
import Words

## The areas of a map in a `.rocl` file: the constant with the type `Areas(..)` of the package
## `areas`, with the places of all its numbers in the text. An editor changes these numbers, and
## `boink dev` gives them to a running game with no run of the compiler.
Forms :: [].{

	## A number of the text, or other code. `at` is its byte in the file.
	Arg : { at : U64, len : U64, value : [Number(F64), Code(Str)] }

	## `(x, z)`. `at` and `len` are those of the brackets.
	Point : { x : Arg, z : Arg, at : U64, len : U64 }

	## `Hill({ x, z, radius, height })` has no kind, so `kind` of its form is empty.
	Shape : [Outline(List(Point)), Line(Arg, List(Point)), Circle(Arg, Arg, Arg), Hill({ x : Arg, z : Arg, radius : Arg, height : Arg })]

	## One item of the map. `item`: its number in `Doc.items`. `kind`: its first argument, as the
	## text has it. `round` and `soft`: those of its last call, if there is one. `does`: its last call of
	## `level` or `flat` and that of `cut` or `raise`. `is_once`: it is in no `for` and no `if`, so it is one
	## area of the map.
	Form : { item : U64, line : U64, kind : Str, shape : Shape, round : [None, Some(Arg)], soft : [None, Some(Arg)], does : List(Does), is_once : Bool }

	## `level({ at, bank })`, `flat({ by, bank })`, `cut({ depth, bank })` or `raise({ height, bank })`. `size` is
	## the number that is not `bank`.
	Does : { call : Str, size : Arg, bank : Arg }

	## The name of the constant with the type `Areas(..)`.
	map_name : Doc -> Try(Str, [NoMap])
	map_name = |doc| {
		is_map = |item| {
			type_of = Words.whole(doc, item).split_on(":").drop_first(1).map(|t| t.trim())
			match type_of {
				[name] => name.starts_with("Areas(") or name.starts_with("Areas.Areas(")
				_ => False
			}
		}
		found = Doc.items(doc).find_first(|i| i.piece.kind == Annotation and i.depth == 0 and is_map(i))
		found.map_ok(|i| i.piece.name).map_err(|_| NoMap)
	}

	## The `side` of the map, when it is a number.
	side : Doc -> Try(F64, [NoSide])
	side = |doc| {
		name = map_name(doc).map_err(|_| NoSide)?
		item = Doc.items(doc).find_first(|i| i.depth == 0 and i.piece.name == name and i.piece.kind != Annotation).map_err(|_| NoSide)?
		src = Doc.bytes(doc)
		tokens = Words.tokens(src, item.at + item.piece.expr, item.at + item.piece.end)
		at = tokens.find_first_index(|t| word_of(src, t) == "side").map_err(|_| NoSide)?
		match tokens.drop_first(at + 1).take_first(2) {
			[_, number] => F64.from_str(word_of(src, number).replace_each("_", "")).map_err(|_| NoSide)
			_ => Err(NoSide)
		}
	}

	## All areas of the map that the file writes as a call of `Areas.outline`, `line`, `circle` or `hill`.
	read : Doc -> List(Form)
	read = |doc| {
		name = match map_name(doc) {
			Ok(n) => n
			Err(NoMap) => return []
		}
		items = Doc.items(doc)
		root = items.find_first_index(|i| i.depth == 0 and i.piece.name == name and i.piece.kind != Annotation) ?? items.len()
		end = items.get(root).map_ok(|i| i.next) ?? 0
		var $forms = []
		for i in root + 1..<end {
			match items.get(i) {
				Ok(item) if item.piece.kind == Item =>
					match form(doc, item, i, is_once(items, item, 64)) {
						Ok(f) => {
							$forms = $forms.append(f)
						}
						Err(NoForm) => {}
					}
				_ => {}
			}
		}
		$forms
	}

	points : Shape -> List(Point)
	points = |shape|
		match shape {
			Outline(list) => list
			Line(_, list) => list
			Circle(_, _, _) => []
			Hill(_) => []
		}

	## All numbers of a form, without `round` and `soft`.
	args : Shape -> List(Arg)
	args = |shape| {
		of_points = |list| list.join_map(|p| [p.x, p.z])
		match shape {
			Outline(list) => of_points(list)
			Line(width, list) => [width].concat(of_points(list))
			Circle(x, z, radius) => [x, z, radius]
			Hill({ x, z, radius, height }) => [x, z, radius, height]
		}
	}

	## Whether the text has a number for each number of the form.
	is_literal : Form -> Bool
	is_literal = |f| args(f.shape).concat(option(f.round)).concat(option(f.soft)).all(is_number)

	## The change of the text at a byte: `removed` goes away and `added` comes in.
	Edit : { at : U64, removed : Str, added : Str }

	## Puts a point behind the point `after` of a form, with the layout of the points around it.
	with_point : Doc, Form, U64, { x : Str, z : Str } -> Try(Edit, [NoPoint])
	with_point = |doc, f, after, { x, z }| {
		list = points(f.shape)
		here = list.get(after).map_err(|_| NoPoint)?
		before = match (list.get(after + 1), if (after > 0) list.get(after - 1) else Err(OutOfBounds)) {
			(Ok(next), _) => part(doc, here.at + here.len, next.at)
			(_, Ok(last)) => part(doc, last.at + last.len, here.at)
			_ => ", "
		}
		# A comment between two points belongs to them.
		between = if (before.contains("#")) ", " else before
		Ok({ at: here.at + here.len, removed: "", added: "${between}(${x}, ${z})" })
	}

	## Takes a point away. An outline keeps 3 points, and a line 2.
	without_point : Doc, Form, U64 -> Try(Edit, [NoPoint, TooFew])
	without_point = |doc, f, index| {
		list = points(f.shape)
		here = list.get(index).map_err(|_| NoPoint)?
		least = match f.shape {
			Outline(_) => 3
			_ => 2
		}
		if list.len() <= least {
			return Err(TooFew)
		}
		(from, to) = match list.get(index + 1) {
			Ok(next) => (here.at, next.at)
			Err(_) => {
				last = list.get(index - 1) ?? here
				(last.at + last.len, here.at + here.len)
			}
		}
		Ok({ at: from, removed: part(doc, from, to), added: "" })
	}

	## For `boink dev`: the forms of all areas that have only numbers, one on each line, as
	## `LINE KIND ROUND SOFT HEIGHTS NUMBERS`. HEIGHTS is `-`, or `level:2.1:5,cut:2:3`. `key` is the rest of the file: two files with one key differ only
	## in these forms. `Err(Slow)`: no such area, or an outline that perhaps crosses itself, which
	## only the compiler tells with its place.
	quick : Doc -> Try({ text : Str, key : Str }, [Slow])
	quick = |doc| {
		forms = read(doc).keep_if(|f| f.is_once and is_literal(f))
		if forms.is_empty() or !Doc.errors(doc).is_empty() or !forms.all(|f| is_sound(f.shape)) {
			return Err(Slow)
		}
		word = |arg| part(doc, arg.at, arg.at + arg.len).replace_each("_", "").replace_each(" ", "")
		number = |given|
			match given {
				Some(arg) => word(arg)
				None => "0"
			}
		text = forms.map(
			|f| {
				kind = match f.shape {
					Outline(_) => "outline"
					Line(_, _) => "line"
					Circle(_, _, _) => "circle"
					Hill(_) => "hill"
				}
				heights = numbers_of(f).map(|d| "${d.call}:${word(d.size)}:${word(d.bank)}")
				Str.join_with([f.line.to_str(), kind, number(f.round), number(f.soft), if (heights.is_empty()) "-" else Str.join_with(heights, ",")].concat(args(f.shape).map(word)), " ")
			},
		)
		holes = forms.join_map(|f| hole(f.shape).concat(option(f.round).concat(option(f.soft)).concat(numbers_of(f).join_map(|d| [d.size, d.bank])).map(|a| (a.at, a.at + a.len)))).sort_with(|(a, _), (b, _)| if (a < b) Before else if (a > b) After else Same)
		(rest, last) = holes.fold(("", 0), |(out, from), (at, end)| ("${out}${part(doc, from, at)}\n", end))
		# The lines are the names of the areas.
		lines = Doc.items(doc).map(|i| i.line.to_str())
		Ok({ text: Str.join_with(text, "\n"), key: "${Str.join_with(lines, " ")}\n${rest}${part(doc, last, Doc.bytes(doc).len())}" })
	}
}

is_number : Forms.Arg -> Bool
is_number = |arg|
	match arg.value {
		Number(_) => True
		Code(_) => False
	}

# The calls for heights with a number for each number. The others stay as code in `key`.
numbers_of : Forms.Form -> List(Forms.Does)
numbers_of = |f| f.does.keep_if(|d| is_number(d.size) and is_number(d.bank))

option : [None, Some(Forms.Arg)] -> List(Forms.Arg)
option = |given|
	match given {
		Some(arg) => [arg]
		None => []
	}

part : Doc, U64, U64 -> Str
part = |doc, from, end| Str.from_utf8_lossy(Doc.bytes(doc).sublist({ start: from, len: end - from }))

# The bytes of the numbers of a form, with all points as one span.
hole : Forms.Shape -> List((U64, U64))
hole = |shape| {
	span = |list|
		match (list.first(), list.last()) {
			(Ok(a), Ok(b)) => [(a.at, b.at + b.len)]
			_ => []
		}
	one = |arg| (arg.at, arg.at + arg.len)
	match shape {
		Outline(list) => span(list)
		Line(width, list) => [one(width)].concat(span(list))
		Circle(x, z, radius) => [one(x), one(z), one(radius)]
		Hill({ x, z, radius, height }) => [one(x), one(z), one(radius), one(height)]
	}
}

# Whether no `for` or `if` is around an item.
is_once : List(Doc.Item), Doc.Item, U64 -> Bool
is_once = |items, item, steps|
	match item.owner {
		Owner(i) if steps > 0 =>
			match items.get(i) {
				Ok(owner) => !(owner.piece.kind == For or owner.piece.kind == If or owner.piece.kind == ElseIf or owner.piece.kind == Else) and is_once(items, owner, steps - 1)
				Err(_) => False
			}
		Owner(_) => False
		Top => True
	}

# Whether an outline has enough points and no two sides of it that are no neighbors come near each other.
is_sound : Forms.Shape -> Bool
is_sound = |shape| {
	at = |p| (value_of(p.x), value_of(p.z))
	match shape {
		Circle(_, _, radius) => value_of(radius) > 0
		Hill({ radius, .. }) => value_of(radius) > 0
		Line(width, list) => value_of(width) > 0 and list.len() >= 2
		Outline(list) => {
			n = list.len()
			ring = list.map(at)
			corner = |i| ring.get(i % n) ?? (0, 0)
			var $is_sound = n >= 3
			for i in 0.U64..<n {
				for j in i + 2..<n {
					if !(i == 0 and j == n - 1) and may_meet(corner(i), corner(i + 1), corner(j), corner(j + 1)) {
						$is_sound = False
					}
				}
			}
			$is_sound
		}
	}
}

value_of : Forms.Arg -> F64
value_of = |arg|
	match arg.value {
		Number(n) => n
		Code(_) => 0
	}

# False only when a line parts the two sides by 1/8 m or more. `areas` rounds each point to 1/16 m.
may_meet : (F64, F64), (F64, F64), (F64, F64), (F64, F64) -> Bool
may_meet = |a, b, c, d| {
	parts = |(px, pz), (qx, qz), (rx, rz), (sx, sz)| {
		(dx, dz) = (qx - px, qz - pz)
		long = (dx * dx + dz * dz).sqrt()
		if long == 0 {
			False
		} else {
			r = (dx * (rz - pz) - dz * (rx - px)) / long
			s = (dx * (sz - pz) - dz * (sx - px)) / long
			(r > 0.125 and s > 0.125) or (r < -0.125 and s < -0.125)
		}
	}
	(ax, az) = a
	(bx, bz) = b
	(cx, cz) = c
	(dx, dz) = d
	boxes_part = ax.max(bx) + 0.125 < cx.min(dx) or cx.max(dx) + 0.125 < ax.min(bx) or az.max(bz) + 0.125 < cz.min(dz) or cz.max(dz) + 0.125 < az.min(bz)
	!(boxes_part or parts(a, b, c, d) or parts(c, d, a, b))
}

Call : { name : Str, args : List(List(Lex.Token)) }

form : Doc, Doc.Item, U64, Bool -> Try(Forms.Form, [NoForm])
form = |doc, item, index, once| {
	src = Doc.bytes(doc)
	tokens = Words.tokens(src, item.at + item.piece.expr, item.at + item.piece.end).keep_if(|t| t.kind != Comment)
	is_areas = match tokens.first() {
		Ok(t) => t.kind == Upper and word_of(src, t) == "Areas"
		Err(_) => False
	}
	all = if (is_areas) calls(src, tokens) else []
	first = all.first().map_err(|_| NoForm)?
	kind = first.args.first().map_err(|_| NoForm)?
	shape = match (first.name, first.args) {
		("outline", [_, list]) => Outline(points_of(src, list)?)
		("line", [_, width, list]) => Line(arg_of(src, width), points_of(src, list)?)
		("circle", [_, x, z, radius]) => Circle(arg_of(src, x), arg_of(src, z), arg_of(src, radius))
		("hill", [record]) => {
			of = |name| field(src, record, name).map_err(|_| NoForm)
			Hill({ x: of("x")?, z: of("z")?, radius: of("radius")?, height: of("height")? })
		}
		_ => return Err(NoForm)
	}
	last = |name|
		match all.find_last(|c| c.name == name).map_ok(|c| c.args) {
			Ok([tokens_of]) => Some(arg_of(src, tokens_of))
			_ => None
		}
	last_of = |pair|
		match all.find_last(|c| pair.any(|(name, _)| c.name == name)) {
			Ok({ name, args: [record] }) => {
				size = pair.find_first(|(call, _)| call == name).map_ok(|(_, main)| main) ?? ""
				match (field(src, record, size), field(src, record, "bank")) {
					(Ok(given), Ok(bank)) => [{ call: name, size: given, bank }]
					_ => []
				}
			}
			_ => []
		}
	does = last_of([("level", "at"), ("flat", "by")]).concat(last_of([("cut", "depth"), ("raise", "height")]))
	Ok({ item: index, line: item.line, kind: if (first.name == "hill") "" else arg_of(src, kind) |> text_of(doc), shape, round: last("round"), soft: last("soft"), does, is_once: once })
}

# The value of a field in the record `{ name: value, .. }`.
field : List(U8), List(Lex.Token), Str -> Try(Forms.Arg, [NoField])
field = |src, record, name|
	match (record.first(), record.last()) {
		(Ok(open), Ok(close)) if word_of(src, open) == "{" and word_of(src, close) == "}" => {
			parts = split(src, record.drop_first(1).drop_last(1), open.depth + 1)
			one = parts.find_first(|p| p.first().map_ok(|t| word_of(src, t)) == Ok(name) and p.get(1).map_ok(|t| word_of(src, t)) == Ok(":")).map_err(|_| NoField)?
			Ok(arg_of(src, one.drop_first(2)))
		}
		_ => Err(NoField)
	}

text_of : Forms.Arg, Doc -> Str
text_of = |arg, doc| part(doc, arg.at, arg.at + arg.len)

word_of : List(U8), Lex.Token -> Str
word_of = |src, t| Str.from_utf8_lossy(Lex.bytes(src, t))

# The calls `.name(..)` outside of brackets, in order.
calls : List(U8), List(Lex.Token) -> List(Call)
calls = |src, tokens| {
	var $calls = []
	var $i = 0
	while $i < tokens.len() {
		match tokens.drop_first($i).take_first(3) {
			[dot, name, open] if dot.kind == Op and dot.depth == 0 and word_of(src, dot) == "." and name.kind == Word and open.kind == Open and open.depth == 0 => {
				inside = tokens.drop_first($i + 3).keep_until(|t| t.kind == Close and t.depth == 0)
				$calls = $calls.append({ name: word_of(src, name), args: split(src, inside, 1) })
				$i = $i + 3 + inside.len()
			}
			_ => {
				$i = $i + 1
			}
		}
	}
	$calls
}

# The parts between the commas that have `depth` brackets around them.
split : List(U8), List(Lex.Token), U64 -> List(List(Lex.Token))
split = |src, tokens, depth| {
	var $parts = []
	var $part = []
	for t in tokens {
		if t.depth == depth and t.kind == Op and word_of(src, t) == "," {
			$parts = $parts.append($part)
			$part = []
		} else {
			$part = $part.append(t)
		}
	}
	if ($part.is_empty()) $parts else $parts.append($part)
}

arg_of : List(U8), List(Lex.Token) -> Forms.Arg
arg_of = |src, tokens| {
	at = tokens.first().map_ok(|t| t.at) ?? 0
	end = tokens.last().map_ok(|t| t.at + t.len) ?? at
	read = |t, sign|
		match F64.from_str(word_of(src, t).replace_each("_", "")) {
			Ok(n) => Number(sign * n)
			Err(_) => Code(word_of(src, t))
		}
	value = match tokens {
		[t] if t.kind == Number => read(t, 1)
		[minus, t] if word_of(src, minus) == "-" and t.kind == Number => read(t, -1)
		_ => Code(Str.from_utf8_lossy(src.sublist({ start: at, len: end - at })))
	}
	{ at, len: end - at, value }
}

# The points of `[(1, 2), (3, 4)]`. Another expression is no form with points.
points_of : List(U8), List(Lex.Token) -> Try(List(Forms.Point), [NoForm])
points_of = |src, tokens|
	match (tokens.first(), tokens.last()) {
		(Ok(open), Ok(close)) if word_of(src, open) == "[" and word_of(src, close) == "]" =>
			split(src, tokens.drop_first(1).drop_last(1), open.depth + 1).map_try(
				|one|
					match (one.first(), one.last(), split(src, one.drop_first(1).drop_last(1), open.depth + 2)) {
						(Ok(a), Ok(b), [x, z]) if word_of(src, a) == "(" and word_of(src, b) == ")" => Ok({ x: arg_of(src, x), z: arg_of(src, z), at: a.at, len: b.at + b.len - a.at })
						_ => Err(NoForm)
					},
			)
		_ => Err(NoForm)
	}

# ------------------------------------------------------------ tests

land : Str
land =
	\\import areas.Areas
	\\
	\\# The land.
	\\land : Areas(Zone)
	\\land = Areas.new({ side: 64, below: Zone.Grass })
	\\	Areas.outline(Zone.Mud, [(6, 30), (15, 27.5), (19, 36)]).round(2) # wet
	\\	wood = Areas.outline(Zone.Wood({ dark: 1 }), [
	\\		(1, 1), # corner
	\\		(-9, 1_0),
	\\		(9, 9),
	\\		(1, 9),
	\\	]).soft(0.5)
	\\		Areas.circle(Zone.Grass, 5, 5, 2)
	\\	for i in 0..<3
	\\		Areas.circle(Zone.Wood, 8 * i, 40, 1)
	\\	Areas.line(Zone.Road, 3, [(0, half), (64, 32)])
	\\	hut(3)
	\\
	\\built : Areas.Built(Zone)
	\\built = land.build()
	\\

expect Forms.side(Doc.read(land)) == Ok(64) and Forms.side(Doc.read(land.replace_each("side: 64", "side: wide"))) == Err(NoSide)

expect Forms.map_name(Doc.read(land)) == Ok("land") and Forms.map_name(Doc.read("a : Areas.Built(Zone)\na = b\n")) == Err(NoMap)

expect {
	forms = Forms.read(Doc.read(land))
	forms.map(|f| (f.line, f.kind, Forms.points(f.shape).len(), f.is_once, Forms.is_literal(f)))
		== [(6, "Zone.Mud", 3, True, True), (7, "Zone.Wood({ dark: 1 })", 4, True, True), (13, "Zone.Grass", 0, True, True), (15, "Zone.Wood", 0, False, False), (16, "Zone.Road", 2, True, False)]
}

# The text has the numbers without `_`, and the key changes with all else.
expect {
	of = |text| Forms.quick(Doc.read(text))
	key = |from, to| of(land.replace_each(from, to)).map_ok(|q| q.key)
	of(land).map_ok(|q| q.text) == Ok("6 outline 2 0 - 6 30 15 27.5 19 36\n7 outline 0 0.5 - 1 1 -9 10 9 9 1 9\n13 circle 0 0 - 5 5 2")
		and [key("27.5", "28"), key("(19, 36)]", "(19, 36), (5, 36)]"), key("round(2)", "round(3)"), key("5, 5, 2", "6, 6, 1")].all(|k| k == key("", ""))
		and [key("Zone.Mud", "Zone.Wood"), key("side: 64", "side: 60"), key("half", "31"), key("8 * i", "9 * i"), key("# The land.", "#\n"), key("dark: 1", "dark: 2"), key(".soft(0.5)", "")].all(|k| k != key("", ""))
}

# The numbers of the calls for heights. A change of the call, or of a number that is code, needs the compiler.
expect {
	with = |calls_of| land.replace_each(".round(2) # wet", "${calls_of} # wet")
	of = |calls_of| Forms.quick(Doc.read(with(calls_of)))
	first = |calls_of| of(calls_of).map_ok(|q| q.text.split_on("\n").first() ?? "")
	key = |calls_of| of(calls_of).map_ok(|q| q.key)
	pond = |at, depth| ".level({ at: ${at}, bank: 5 }).round(2).cut({ bank: 3, depth: ${depth} })"
	first(pond("2.1", "1_0")) == Ok("6 outline 2 0 level:2.1:5,cut:10:3 6 30 15 27.5 19 36")
		and first(".flat({ by: -0.7, bank: 4 })") == Ok("6 outline 0 0 flat:-0.7:4 6 30 15 27.5 19 36")
		and first(".cut({ depth: 1, bank: 1 }).raise({ height: 2, bank: 3 })") == Ok("6 outline 0 0 raise:2:3 6 30 15 27.5 19 36")
		and first(pond("deep", "2")) == Ok("6 outline 2 0 cut:2:3 6 30 15 27.5 19 36")
		and key(pond("2.1", "2")) == key(pond("3", "9")) and key(pond("2.1", "2")).is_ok()
		and key(pond("deep", "2")) != key(pond("high", "2")) and key(".cut({ depth: 1, bank: 1 })") != key(".raise({ height: 1, bank: 1 })")
}

# A hill has its four numbers in any order, and no kind. Each one can change with no compiler.
expect {
	quick = |hill| Forms.quick(Doc.read("m : Areas(Z)\nm = Areas.new({})\n\tAreas.hill(${hill})\n"))
	hill = quick("{ x: 176, z: 300, radius: 46, height: 7 }")
	other = quick("{ x: 1, z: 2, radius: 3, height: -4.5 }")
	hill.map_ok(|q| q.text) == Ok("3 hill 0 0 - 176 300 46 7") and other.map_ok(|q| q.text) == Ok("3 hill 0 0 - 1 2 3 -4.5") and hill.map_ok(|q| q.key) == other.map_ok(|q| q.key)
		and quick("{ height: 7, x: 176, radius: 46, z: 300 }").map_ok(|q| q.text) == Ok("3 hill 0 0 - 176 300 46 7")
		and [quick("{ x: far, z: 2, radius: 3, height: 4 }"), quick("{ x: 1, z: 2, radius: 3 }"), quick("{ x: 1, z: 2, radius: 0, height: 4 }"), quick("high")].all(|q| q.is_err())
}

# An outline that crosses itself or almost touches itself, and too few points, need the compiler.
expect {
	quick = |points| Forms.quick(Doc.read("m : Areas(Z)\nm = Areas.new({})\n\tAreas.outline(Z.A, [${points}])\n")).is_ok()
	[quick("(0, 0), (9, 0), (9, 9), (0, 9)"), quick("(0, 0), (9, 9), (9, 0), (0, 9)"), quick("(0, 0), (9, 0)"), quick("(0, 0), (9, 0), (9, 9), (4, 0.1)"), quick("(0, 0), (9, 0), (9, 9), (4, 1)")] == [True, False, False, False, True]
}

apply : Str, Try(Forms.Edit, e) -> Str
apply = |text, edit|
	match edit {
		Ok({ at, removed, added }) => Doc.text(Doc.change(Doc.read(text), { at, remove: removed.count_utf8_bytes(), insert: added }))
		Err(_) => "no edit"
	}

# A new point has the layout of the list, and a point that goes takes one comma with it.
expect {
	doc = Doc.read(land)
	forms = Forms.read(doc)
	run = |index, f|
		match forms.get(index) {
			Ok(it) => f(it)
			Err(_) => ""
		}
	new = |index, after| run(index, |f| apply(land, Forms.with_point(doc, f, after, { x: "7", z: "8.5" })))
	gone = |index, at| run(index, |f| apply(land, Forms.without_point(doc, f, at)))
	new(0, 0) == land.replace_each("(6, 30), ", "(6, 30), (7, 8.5), ")
		and new(0, 2) == land.replace_each("(19, 36)", "(19, 36), (7, 8.5)")
		and new(1, 1) == land.replace_each("1_0),\n", "1_0),\n\t\t(7, 8.5),\n")
		and new(1, 3) == land.replace_each("(1, 9),\n", "(1, 9),\n\t\t(7, 8.5),\n")
		and gone(1, 2) == land.replace_each("\t\t(9, 9),\n", "")
		and gone(1, 3) == land.replace_each(",\n\t\t(1, 9)", "")
		and gone(0, 1) == "no edit"
		and new(2, 0) == "no edit"
}

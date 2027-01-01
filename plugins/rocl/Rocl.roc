import plugin.BoinkPlugin exposing [Config, Data, Diag, Env, Input, Items, Output, Plugin]
import rocl.Doc
import rocl.Forms
import rocl.Lower
import rocl.Project

Rocl :: [].{

	## `ref`: the module with the type `Ref` for the names of items, `scene.Ref` when there is none.
	## Its package is one of the app header.
	Options : { ref ?: Str }

	State : { ref : Str }

	plugin : Plugin(Options, State)
	plugin = { name: "rocl", version: "0.2.0", configure, transform }
}

configure : Rocl.Options, Env -> Try((Config, Rocl.State), Str)
configure = |options, _| {
	ref = options.?ref ?? "scene.Ref"
	if ref.split_on(".").all(is_name) {
		config : Config
		config = { claims: [".rocl"], virtual: [] }
		Ok((config, { ref: ref }))
	} else {
		Err("`ref` is `${ref}`. It is a module, such as `scene.Ref`.")
	}
}

transform : Rocl.State, Input -> Try(Output, List(Diag))
transform = |st, input| {
	file = input.file.split_on("/").last() ?? input.file
	module = file.drop_suffix(".rocl")
	if is_module(module) {
		doc = Doc.read(input.text)
		made = Lower.module(doc, { module, ref: st.ref })
		if made.errors.is_empty() {
			output : Output
			output = { kind: Roc, text: made.text, runs: made.runs, anchors: made.anchors, deps: [] }
			match (value_names(made.text), Forms.map_name(doc)) {
				([(name, Map)], Ok(authored)) => {
					data = value_data(module, name, Map(authored), made.text)
					match Forms.quick(doc) {
						Ok({ text, key }) => Ok({ ..output, data: { ..data, quick: { file: "${module}.shapes", text, key } } })
						Err(Slow) => Ok({ ..output, data })
					}
				}
				([(name, Level)], _) => {
					data = { ..value_data(module, name, Typed, made.text), names: names_of(made.text) }
					match Lower.pieces(doc, { module, ref: st.ref }, name) {
						Ok(found) => Ok({ ..output, data: { ..data, items: items_of(module, found) } })
						Err(Whole) => Ok({ ..output, data })
					}
				}
				([(name, Table)], _) => Ok({ ..output, data: { ..value_data(module, name, Typed, made.text), names: names_of(made.text) } })
				_ => Ok(output)
			}
		} else {
			Err(made.errors.map(|e| { line: e.line, col: e.col, title: e.title, text: e.text }))
		}
	} else {
		Err([{ line: 1, col: 1, title: "FILE NAME", text: "`${file}` is a Roc module, so its name is a capital letter, then letters and digits: `Yard.rocl`." }])
	}
}

# The constants of a module that a running game can take: built levels, tables and maps of `areas`. The
# definitions of a module of `Lower` have one tab before them.
value_names : Str -> List((Str, [Level, Table, Map]))
value_names = |text|
	text.split_on("\n").map(
		|line|
			match line.split_on(" : ") {
				[name, value_type] if name.starts_with("\t") and is_name(name.drop_prefix("\t")) =>
					if value_type.starts_with("Level.Built(") {
						Ok((name.drop_prefix("\t"), Level))
					} else if value_type.starts_with("Table.Built(") {
						Ok((name.drop_prefix("\t"), Table))
					} else if value_type.starts_with("Areas.Built(") {
						Ok((name.drop_prefix("\t"), Map))
					} else {
						Err(NoValue)
					}
				_ => Err(NoValue)
			},
	).keep_oks(|n| n)

value_data : Str, Str, [Typed, Text, Map(Str), MapText(Str)], Str -> Data
value_data = |module, name, kinds, text| { name, file: "${module}.rows", program: Project.eval_text({ module, name, kinds }, []), key: types_of(text) }

items_of : Str, Lower.Pieces -> Items
items_of = |module, { level, line_name, pieces }| {
	program: Project.items_text({ module, level, spans_word }, []),
	spans_word,
	line_name,
	pieces,
}

spans_word : Str
spans_word = "SPANS"

# The record `names`, which has two lines.
names_of : Str -> Str
names_of = |text| Str.join_with(text.split_on("\n").keep_if(|line| line.starts_with("\tnames ")), "\n")

# The imports and the types with their methods, which other modules use.
types_of : Str -> Str
types_of = |text| {
	kept = text.split_on("\n").fold(
		{ lines: [], in_type: True },
		|{ lines, in_type }, line| {
			keeps =
				match line.to_utf8() {
					['\t', '\t', ..] | ['\t', '}', ..] | ['\t', ')', ..] | ['\t', ']', ..] | [] => in_type
					['\t', first, ..] => first >= 'A' and first <= 'Z'
					_ => True
				}
			{ lines: if (keeps) lines.append(line) else lines, in_type: keeps }
		},
	)
	Str.join_with(kept.lines, "\n")
}

is_module : Str -> Bool
is_module = |name|
	match name.to_utf8() {
		[first, ..] => first >= 'A' and first <= 'Z' and is_name(name)
		[] => False
	}

is_name : Str -> Bool
is_name = |name| name != "" and name.to_utf8().all(|c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_')

expect is_module("Yard2") and !is_module("yard") and !is_module("Yard-2") and !is_module("")

test_input : Str, Str -> Try(Output, List(Diag))
test_input = |file, text| transform({ ref: "scene.Ref" }, { file, text, deps: [] })

expect match test_input("Yard.rocl", "a = 1\n") {
	Ok({ kind: Roc, text, deps: [], .. }) => text.contains("Yard :: [].{")
	_ => False
}

expect match test_input("Yard.rocl", "\ta = f(1)\n") {
	Err([{ line: 1, .. }, ..]) => True
	_ => False
}

expect match test_input("yard.rocl", "a = 1\n") {
	Err([{ title: "FILE NAME", .. }]) => True
	_ => False
}

# A change of a value keeps the key, and a change of a type or a method does not.
expect {
	level = |hp, kind, x| "import scene.Level\n\nKind := [Crate].{\n\thp : Kind -> U32\n\thp = |_| ${hp}\n}\n\nOther : [${kind}]\n\nyard : Level(Kind)\nyard = Level.new({})\n\tThing.wall(${x}, 1, 1)\n\nbuilt : Level.Built(Kind)\nbuilt = yard.build()\n"
	data = |text|
		match test_input("Yard.rocl", text) {
			Ok({ data: d, .. }) => d
			_ => Err(MissingField)
		}
	key = |text| data(text).map_ok(|d| d.key)
	base = level("1", "A", "1")
	data(base).map_ok(|d| (d.name, d.file, d.program.starts_with("app [main!] {\n}\n"), d.program.contains("Yard.built.rows()"))) == Ok(("built", "Yard.rows", True, True))
		and key(level("1", "A", "2")) == key(base) and key(level("2", "A", "1")) != key(base) and key(level("1", "B", "1")) != key(base)
}

# A new name changes only `names`, because only modules that read `names` see it.
expect {
	data : Str -> Try((Str, Str, Str), [NoData])
	data = |name| match test_input("Rules.rocl", "import scene.Table\n\nrules : Table(K)\nrules = Table.new({})\n\t${name} = Table.row(A)\n\nbuilt : Table.Built(K)\nbuilt = rules.build()\n") {
		Ok({ data: Ok(d), .. }) => Ok((d.file, d.key, d.?names ?? ""))
		_ => Err(NoData)
	}
	match (data("one"), data("two")) {
		(Ok((file, key, names)), Ok((_, other_key, other_names))) => file == "Rules.rows" and key == other_key and names != other_names and names.contains("one: Ref.of")
		_ => False
	}
}

# With two values, or none, there is no `data`.
expect value_names("X :: [].{\n\ta : Level.Built(K)\n\tb : Table.Built(K)\n\t\tc : Level.Built(K)\n}\n") == [("a", Level), ("b", Table)]

# A level comes in pieces, and a level that is changed after its build does not.
expect {
	items : Str -> Try(Items, [NoItems])
	items = |built| match test_input("Yard.rocl", "import scene.Level\n\nyard : Level(K)\nyard = Level.new({})\n\tThing.wall(1, 1, 1)\n\tThing.wall(2, 1, 1)\n\nbuilt : Level.Built(K)\nbuilt = ${built}\n") {
		Ok({ data: Ok({ items: Ok(found), .. }), .. }) => Ok(found)
		_ => Err(NoItems)
	}
	items("yard.build()").map_ok(|i| (i.program.contains("Yard.yard.build().parts([SPANS])"), i.pieces.keep_if(|p| p.kind == Item).map(|p| (p.line, p.end)))) == Ok((True, [(5, 6), (6, 8)]))
		and items("yard.build().resolve(f)").is_err()
}

# A map gives its numbers with no run of the compiler. Other text needs the run, and so does an outline
# that crosses itself.
expect {
	map : Str, Str -> Try(Data, [NoData])
	map = |points, kind| match test_input("Depot.rocl", "import areas.Areas\n\ndepot : Areas(Zone)\ndepot = Areas.new({ side: 48, below: Zone.Floor })\n\tAreas.outline(${kind}, [${points}]).round(2)\n\nbuilt : Areas.Built(Zone)\nbuilt = depot.build()\n") {
		Ok({ data: Ok(d), .. }) => Ok(d)
		_ => Err(NoData)
	}
	quick = |points, kind| map(points, kind).map_ok(|d| d.?quick)
	key = |points, kind| quick(points, kind).map_ok(|q| q.map_ok(|it| it.key))
	base = "(6, 30), (15, 27), (19, 36)"
	map(base, "Zone.Mud").map_ok(|d| (d.name, d.file, d.program.contains("Depot.depot.rows()"))) == Ok(("built", "Depot.rows", True))
		and quick(base, "Zone.Mud").map_ok(|q| q.map_ok(|it| (it.file, it.text))) == Ok(Ok(("Depot.shapes", "5 outline 2 0 - 6 30 15 27 19 36")))
		and key("(6, 30), (15, 28), (19, 36)", "Zone.Mud") == key(base, "Zone.Mud")
		and key(base, "Zone.Wood") != key(base, "Zone.Mud")
		and quick("(0, 0), (9, 9), (9, 0), (0, 9)", "Zone.Mud").map_ok(|q| q.is_ok()) == Ok(False)
}

expect configure({ ref: "scene.Ref x" }, { boink: "", schema: "html" }).is_err()
expect configure({}, { boink: "", schema: "html" }).is_ok()

import rocl.Doc
import rocl.Lower

## The Roc of a file, where the examples of the author document do not reach. tests/rocl/check.py
## compares these with the Roc of the document.
LowerTest :: [].{}

lower : Str -> Lower.Output
lower = |text| Lower.module(Doc.read(text), { module: "Yard", ref: "scene.Ref" })

## The module without the line of the type `Yard` and its last line.
body : List(Str) -> List(Str)
body = |lines| {
	all = lower(Str.join_with(lines, "\n")).text.split_on("\n")
	all.keep_if(|l| l != "Yard :: [].{" and l != "}" and l != "" and !l.starts_with("\tnames ") and l != "import scene.Ref")
}

titles : Lower.Output -> List((U32, Str))
titles = |output| output.errors.map(|e| (e.line, e.title))

expect lower("").text == "Yard :: [].{\n}\n"

expect lower("# only\n\nimport a.B\nx = 1\n\n# c\ny = 2 # d\n").text == "import a.B\n\nYard :: [].{\n\tx = 1\n\n\ty = 2\n}\n"

# A name after an operator, and on a line of its own after `.method` lines.
expect body(["y = A.a()", "\tb = c ?? d", "\te = f", "\t\t\t+ g # h", "\ti = -1.x()?", "\tj = K.k()?"]) == [
	"\ty = {",
	"\t\tvar \$p1 = A.a()",
	"\t\t\$p1 = \$p1.own(2, (c ?? d).named(Ref.of(\"b\")))",
	"\t\t\$p1 = \$p1.own(3, (f",
	"\t\t\t+ g)",
	"\t\t\t.named(Ref.of(\"e\")))",
	"\t\t\$p1 = \$p1.own(5, (-1.x()?).named(Ref.of(\"i\")))",
	"\t\t\$p1 = \$p1.own(6, K.k()?.named(Ref.of(\"j\")))",
	"\t\t\$p1",
	"\t}",
]

# The counter of an inner loop goes on in the next turn of the outer one. A loop without names has none.
# In a constant, each outermost loop is in a function of its own.
expect body(["y = A.a()", "\tfor i in b", "\t\tfor k in c", "\t\t\te = D.d(&e.f)", "\t\tif i", "\t\t\tD.d()", "\t\telse if k", "\t\telse", "\t\t\tlet g = 1", "\tfor h in b", "\t\tD.d()"]) == [
	"\ty = {",
	"\t\tvar \$p1 = A.a()",
	"\t\t\$p1 = (|p2| {",
	"\t\t\tvar \$p2 = p2",
	"\t\t\tvar \$n1 = 0.U64",
	"\t\t\tfor i in b {",
	"\t\t\t\tfor k in c {",
	"\t\t\t\t\tn1 = \$n1",
	"\t\t\t\t\t\$n1 = n1 + 1",
	"\t\t\t\t\t\$p2 = \$p2.own(4, D.d(Ref.of(\"e\").nth(n1).inner(Ref.of(\"f\"))).named(Ref.of(\"e\").nth(n1)))",
	"\t\t\t\t}",
	"\t\t\t\tif i {",
	"\t\t\t\t\t\$p2 = \$p2.own(6, D.d())",
	"\t\t\t\t} else if k {",
	"\t\t\t\t} else {",
	"\t\t\t\t\tg = 1",
	"\t\t\t\t}",
	"\t\t\t}",
	"\t\t\t\$p2",
	"\t\t})(\$p1)",
	"\t\t\$p1 = (|p2| {",
	"\t\t\tvar \$p2 = p2",
	"\t\t\tfor h in b {",
	"\t\t\t\t\$p2 = \$p2.own(11, D.d())",
	"\t\t\t}",
	"\t\t\t\$p2",
	"\t\t})(\$p1)",
	"\t\t\$p1",
	"\t}",
]

# A function keeps its loops: a `?` in one of them leaves this function.
expect body(["y = |z| A.a()", "\tfor i in b", "\t\tfor k in c", "\t\t\te = D.d(&e.f)", "\t\tif i", "\t\t\tD.d()", "\t\telse if k", "\t\telse", "\t\t\tlet g = 1", "\tfor h in b", "\t\tD.d()"]) == [
	"\ty = |z| {",
	"\t\tvar \$p1 = A.a()",
	"\t\tvar \$n1 = 0.U64",
	"\t\tfor i in b {",
	"\t\t\tfor k in c {",
	"\t\t\t\tn1 = \$n1",
	"\t\t\t\t\$n1 = n1 + 1",
	"\t\t\t\t\$p1 = \$p1.own(4, D.d(Ref.of(\"e\").nth(n1).inner(Ref.of(\"f\"))).named(Ref.of(\"e\").nth(n1)))",
	"\t\t\t}",
	"\t\t\tif i {",
	"\t\t\t\t\$p1 = \$p1.own(6, D.d())",
	"\t\t\t} else if k {",
	"\t\t\t} else {",
	"\t\t\t\tg = 1",
	"\t\t\t}",
	"\t\t}",
	"\t\tfor h in b {",
	"\t\t\t\$p1 = \$p1.own(11, D.d())",
	"\t\t}",
	"\t\t\$p1",
	"\t}",
]

# Generated names give way to the names of the file.
expect body(["y = A.a()", "\tfor p2 in b", "\t\tB.b(p2)"]).get(2) == Ok("\t\t\$p1_ = (|p2_| {")

expect body(["y = A.a()", "\tlet n1 = 1", "\tB.b(n1)"]) == ["\ty = {", "\t\tvar \$p1_ = A.a()", "\t\tn1 = 1", "\t\t\$p1_ = \$p1_.own(3, B.b(n1))", "\t\t\$p1_", "\t}"]

expect body(["state { a : U8, # x", "\tb : U8 }", "f = &a"]) == [
	"\tat_a : { a : U8, b : U8 }, b, (_, b -> (_, c)) -> ({ a : U8, b : U8 }, c)",
	"\tat_a = |s0_, b_, f_| {",
	"\t\t(a_, c_) = f_(s0_.a, b_)",
	"\t\t({ ..s0_, a: a_ }, c_)",
	"\t}",
	"\tf = at_a",
]

expect body(["state S", "g = &a.b.c"]) == [
	"\tat_a_b_c : S, b, (_, b -> (_, c)) -> (S, c)",
	"\tat_a_b_c = |s0, b, f| {",
	"\t\ts1 = s0.a",
	"\t\ts2 = s1.b",
	"\t\t(a, c) = f(s2.c, b)",
	"\t\t({ ..s0, a: { ..s1, b: { ..s2, c: a } } }, c)",
	"\t}",
	"\tg = at_a_b_c",
]

# An `if` with an `else` is an expression.
expect body(["y = A.a()", "\tif (c) A.a() else B.b()", "\t\tC.c()"]) == [
	"\ty = {",
	"\t\tvar \$p1 = A.a()",
	"\t\t\$p1 = \$p1.own(2, {",
	"\t\t\tvar \$p2 = if (c) A.a() else B.b()",
	"\t\t\t\$p2 = \$p2.own(3, C.c())",
	"\t\t\t\$p2",
	"\t\t})",
	"\t\t\$p1",
	"\t}",
]

# Lines in brackets keep their indentation from the item, in a file with spaces too.
expect body(["y = A.a()", "  B.b({", "    c: 1,", "", "     # d", "    e: 2,", "  })", "      .f(", "        3)"]) == [
	"\ty = {",
	"\t\tvar \$p1 = A.a()",
	"\t\t\$p1 = \$p1.own(2, B.b({",
	"\t\t\tc: 1,",
	"\t\t\t# d",
	"\t\t\te: 2,",
	"\t\t})",
	"\t\t\t.f(",
	"\t\t\t\t3))",
	"\t\t\$p1",
	"\t}",
]

# An item with an error is left out with what it owns, and its name stays. A definition with an error takes its type with it.
expect lower("z : B\nz = (\ny = A.a()\n\tb = B.b(\n\t\tC.c()\n\tD.d(&b)\n").text == "import scene.Ref\n\nYard :: [].{\n\tnames : { b : Ref }\n\tnames = { b: Ref.of(\"b\") }\n\ty = {\n\t\tvar \$p1 = A.a()\n\t\t\$p1 = \$p1.own(6, D.d(Ref.of(\"b\")))\n\t\t\$p1\n\t}\n}\n"

# A definition with no items reads the constant, because the game can call it in each frame.
expect body(["y = A.a()", "\te = B.b(&e)", "z = |x| g(&e.d, x)"]) == ["\ty = {", "\t\tvar \$p1 = A.a()", "\t\t\$p1 = \$p1.own(2, B.b(Ref.of(\"e\")).named(Ref.of(\"e\")))", "\t\t\$p1", "\t}", "\tz = |x| g(names.e.inner(Ref.of(\"d\")), x)"]

# The module of `Ref`.
expect {
	made = lower("import scene.Ref as Name exposing [x]\ny = A.a()\n\tb = B.b(&b.c)\n")
	made.errors.is_empty() and made.text.contains("names : { b : Name }") and made.text.contains(".inner(Name.of(\"c\"))") and !made.text.contains("import scene.Ref\n")
}

expect titles(lower("import other.Ref\nYard := [A]\ny = A.a()\n\tb = B.b()\n")) == [(1, "RESERVED NAME"), (2, "RESERVED NAME")]

expect titles(lower("import other.Ref\ny = A.a(\n")) == [(2, "UNCLOSED BRACKET")]

# The map: inside of a run, after it, and in generated lines.
expect {
	made = lower("y = A.a()\n\n\tb = B.b(\n\t\t\t\tx, &b)\n")
	at = |text, more| {
		before = made.text.split_first(text) ?? { before: "", after: "" }
		lines = before.before.split_on("\n")
		line = lines.len().to_u32_wrap()
		col = ((lines.last() ?? "").count_utf8_bytes() + 1).to_u32_wrap() + more
		Lower.source(made, { line, col })
	}
	at("B.b(", 2) == Ok({ line: 3, col: 8 }) and at("x, ", 0) == Ok({ line: 4, col: 5 }) and at("b\")).named", 0) == Ok({ line: 4, col: 9 }) and at("\$p1.own", 4) == Ok({ line: 3, col: 2 }) and at(".named(", 1) == Ok({ line: 3, col: 2 }) and at("import", 0) == Ok({ line: 3, col: 2 })
}

# The pieces of a level. `b` moved: only its lines are other ones. The `let` of a pattern is in each module, and `hut` with `size`
# only where an item needs them.
pieces_of : List(Str) -> Try(Lower.Pieces, [Whole])
pieces_of = |lines| Lower.pieces(Doc.read(Str.join_with(lines, "\n")), { module: "Yard", ref: "scene.Ref" }, "built")

level_lines : List(Str)
level_lines = [
	"import a.B",
	"size = 2",
	"hut : F32 -> C",
	"hut = |h| B.wall(size, h)",
	"yard : Level(K)",
	"yard = Level.new({})",
	"\tlet w = 3",
	"\ta = B.wall(1, 2)",
	"\tb = hut(w)",
	"\t\tB.ball(&a)",
	"\tif w > 2",
	"\t\tB.ball(1)",
	"\telse",
	"\t\tB.ball(2)",
	"built : Level.Built(K)",
	"built = yard.build()",
]

expect match pieces_of(level_lines) {
	Err(Whole) => False
	Ok({ level, line_name, pieces }) => {
		items = pieces.keep_if(|p| p.kind == Item)
		needs = items.map(|p| p.needs.map(|n| pieces.get(n).map_ok(|q| q.text.trim()) ?? "?"))
		moved = pieces_of(level_lines.take_first(7).concat(["", "\tB.new"]).concat(level_lines.drop_first(7))).map_ok(|other| other.pieces.keep_if(|p| p.kind == Item).drop_first(1)) ?? []

		level == "yard"
			and line_name == "\$l0"
			and items.map(|p| (p.line, p.end)) == [(8, 9), (9, 11), (11, 15)]
			and items.map(|p| p.text) == [
				"\t\t\$p1 = \$p1.own(\$l0, B.wall(1, 2).named(Ref.of(\"a\")))",
				"\t\t\$p1 = \$p1.own(\$l0, {\n\t\t\tvar \$p2 = hut(w).named(Ref.of(\"b\"))\n\t\t\t\$p2 = \$p2.own(\$l0 + 1, B.ball(Ref.of(\"a\")))\n\t\t\t\$p2\n\t\t})",
				"\t\tif w > 2 {\n\t\t\t\$p1 = \$p1.own(\$l0 + 1, B.ball(1))\n\t\t} else {\n\t\t\t\$p1 = \$p1.own(\$l0 + 3, B.ball(2))\n\t\t}",
			]
			and needs == [[], ["size = 2", "hut : F32 -> C", "hut = |h| B.wall(size, h)", "w = 3"], ["w = 3"]]
			# Nothing reads the record `names`.
			and !pieces.any(|p| p.text.contains("names :"))
			and moved.map(|p| (p.text, p.needs)) == items.map(|p| (p.text, p.needs))
	}
}

# All pieces give the module of `Lower.module`, but for the lines and the value `built`.
expect {
	made = pieces_of(level_lines).map_ok(|p| Str.join_with(p.pieces.map(|q| q.text), "\n")) ?? ""
	made.contains("import scene.Ref\nimport a.B\nYard :: [].{") and made.contains("\tyard : Level(K)\n\tyard = {\n\t\tvar \$p1 = Level.new({})\n\t\tvar \$l0 = 0.U32\n\t\tw = 3") and made.ends_with("\t\t\$p1\n\t}\n}\n")
}

expect {
	other = |from, to| pieces_of(level_lines.map(|l| if (l == from) to else l)).is_err()
	other("built = yard.build()", "built = yard.build().resolve(f)") and other("\tb = hut(w)", "\tb = yard.hut") and other("size = 2", "size = built.len()") and !other("size = 2", "size = 3")
}

import rocl.Doc

## What belongs to an item, who owns it, and the errors: section 2 of the author document.
ReadTest :: [].{}

## `LINE:COL TITLE` of each error.
errors : Str -> List(Str)
errors = |text| Doc.errors(Doc.read(text)).map(|e| "${e.line.to_str()}:${e.col.to_str()} ${e.title}")

## `LINE<OWNER name` of each item, with the line of its owner and 0 for none.
tree : Str -> List(Str)
tree = |text| {
	items = Doc.items(Doc.read(text))
	items.keep_if(|i| i.piece.kind != Rest).map(
		|i| {
			owner =
				match i.owner {
					Owner(o) => (items.get(o) ?? i).line
					Top => 0
				}
			"${i.line.to_str()}<${owner.to_str()} ${i.piece.name}"
		},
	)
}

## A file that is good around the lines of the case, which are the items of `yard`, from line 2 on.
inside : List(Str) -> Str
inside = |lines| Str.join_with(["yard = Level.new({})"].concat(lines.map(|l| "\t${l}")), "\n")

below : List(Str) -> List(Str)
below = |lines| errors(inside(lines))

# Owners.
expect tree("a = A.a()\n\tb = B.b()\n\t\tC.c()\n\t\td = D.d()\n\tE.e()\nf = 1\n") == ["1<0 a", "2<1 b", "3<2 ", "4<2 d", "5<1 ", "6<0 f"]

# Blank lines and comments, at any indentation, belong to the next item.
expect tree(inside(["a = A.a()", "", "# x", "\t\t\t# y", "b = B.b()", "# end"])) == ["1<0 yard", "2<1 a", "6<1 b"]

expect below(["a = A.a()", "", "#x", "\t\t# y", "b = B.b()"]) == []

# An item over several lines.
expect tree(inside(["A.a(", "\t1,", "", "\t# note", "\t2,", ")", "B.b()"])) == ["1<0 yard", "2<1 ", "8<1 "]

expect tree(inside(["A.a()", "\t\t.on(1)", "\t\t# note", "\t\t+ 2", "\t\tand b", "\t\tor(b)", "\tB.b()"])) == ["1<0 yard", "2<1 ", "8<2 "]

expect below(["android(1)", "\torder = B.b()", "\toption(2)"]) == []

expect below(["A.a(\"(\", ')', \"\${f(\"}\")}\") # (", "Text.new(", "\t\\\\ a ( \" [", "\t\\\\ b", ")"]) == []

expect below(["A.a(\"\\\"(\", \"\\\\\")", "B.b()"]) == []

expect below(["if a == 3", "\t\tand k > 1", "\tA.a()", "else if b", "\tA.a()", "else", "\tA.a()"]) == []

expect tree(inside(["if (c) A.a() else B.b()", "\tC.c()"])) == ["1<0 yard", "2<1 ", "3<2 "] and below(["if (c) A.a() else B.b()", "\tC.c()"]) == []

expect below(["A.a(match x {", "\t1 => 2", "\t_ => 3", "})", "A.a(if c {", "\t1", "} else {", "\t2", "})"]) == []

# Types and annotations over several lines.
expect errors("A := [\n\tB,\n].{\n\tf : A\n}\ng : U64,\n\tU64 -> U64\n\twhere [a.b : a]\ng = |a, b| a\n") == []

# Continuation lines at the wrong place.
expect below(["A.a()", ".on(1)", "B.b()"]) == ["3:2 CONTINUATION NOT DEEPER"]

expect below(["a = A.a()", "\tB.b()", "\t.on(1)"]) == ["4:3 CONTINUATION NOT DEEPER"]

expect below(["-1", "|x| x", "= 3"]) == ["2:2 EXPRESSION STARTS WITH A SIGN", "3:2 EXPRESSION STARTS WITH A SIGN", "4:2 NO ITEM"]

expect below(["A.a() +", "A.a(),"]) == ["2:8 LINE ENDS WITH `+`", "3:7 LINE ENDS WITH `,`"]

expect below(["if c", "\tA.a()", "else", "\t\t.on(1)"]) == ["5:4 CONTINUATION OF `else`"]

# A missing bracket stays in its item, and what the item owns stays in the tree.
expect below(["A.a(1", "B.b()", "C.c("]) == ["2:5 UNCLOSED BRACKET", "4:5 UNCLOSED BRACKET"]

expect below(["A.a(1", "\tB.b(\"x)"]) == ["2:5 UNCLOSED BRACKET", "3:7 UNCLOSED TEXT"]

expect tree(inside(["a = A.a(1", "\tb = B.b()", "\t\tC.c()", "D.d()"])) == ["1<0 yard", "2<1 a", "3<2 b", "4<3 ", "5<1 "]

expect tree(inside(["a = A.a(1, ", "\tB.b()", "D.d()"])) == ["1<0 yard", "2<1 a", "3<2 ", "4<1 "]

expect tree("yard = Level.new({\n\tA.a()\n\tfor i in b\n\t\tB.b(i)\n") == ["1<0 yard", "2<1 ", "3<1 ", "4<3 "]

expect tree(inside(["A.a([", "\tB.b(1),", "\tB.b(2)", "C.c()"])) == ["1<0 yard", "2<1 ", "5<1 "]

expect tree(inside(["A.a({", "\thx: 1,", "\thy: B.b(1),", "", "C.c()"])) == ["1<0 yard", "2<1 ", "6<1 "]

expect below(["A.a(\"b)", "\tB.b()", "C.c(\"d\", 'x)"]) == ["2:6 UNCLOSED TEXT", "4:11 UNCLOSED CHARACTER"]

# Indentation.
expect errors("a = A.a()\n    B.b()\n        C.c()\n   D.d()\n    E.e()\n\tF.f()\n") == ["4:4 INDENTATION", "6:2 TAB IN THE INDENTATION"]

expect errors("a = A.a()\n\tB.b()\n\t\t\tC.c()\n\t\t\tD.d()\n    E.e()\n") == ["3:4 INDENTATION", "5:5 SPACES IN THE INDENTATION"]

expect Doc.unit(Doc.read("a = A.a()\n B.b()\n  C.c()\n  D.d()\n    E.e()\n  F.f()\n    G.g()\n")) == Spaces(2)

expect errors("a = A.a()\r\n\tB.b()\r\n\r\n\tC.c(\r\n\t\t1\r\n\t)\r\n") == []

expect errors("\u(FEFF)a = A.a()\n\tB.b()\n") == []

# A CR alone is white space.
expect tree("a = A.a()\r\r\n\r# b\n\r\tB.b()\r") == ["1<0 a", "3<1 "]

# Owners that own nothing.
expect errors("\tA.a()\n\tB.b()\n") == ["1:2 NO OWNER"]

expect errors("a : A\n\tB.b()\n\tC.c()\nimport a.B\n\tD.d()\n") == ["2:2 OWNER WITHOUT ITEMS", "5:2 OWNER WITHOUT ITEMS"]

expect below(["let x = 2", "\tA.a()"]) == ["3:3 OWNER WITHOUT ITEMS"]

# Lines at the wrong column.
expect errors("A.a()\nfor i in b\n# c\n)\n") == ["1:1 NO DEFINITION", "2:1 NO DEFINITION", "4:1 BRACKET WITHOUT PARTNER"]

expect below(["a : A", "B := [C]", "import a.B", "state S", "var $x = 2", "expect a"]) == ["2:2 TYPE BELOW COLUMN 0", "3:2 TYPE BELOW COLUMN 0", "4:2 ONLY AT COLUMN 0", "5:2 ONLY AT COLUMN 0", "6:2 STATEMENT", "7:2 ONLY AT COLUMN 0"]

# Lines that are not complete, as while someone types.
expect below(["a =", "let", "let x", "let y =", "for", "for i in", "if", "else"]) == ["2:4 EXPRESSION EXPECTED", "3:2 INCOMPLETE `let`", "4:2 INCOMPLETE `let`", "5:8 EXPRESSION EXPECTED", "6:2 INCOMPLETE `for`", "7:2 INCOMPLETE `for`", "8:2 INCOMPLETE `if`"]

expect errors("a =\nb = |h|\n\tA.a()\nstate\n") == ["1:3 EXPRESSION EXPECTED", "2:7 EXPRESSION EXPECTED", "4:1 TYPE EXPECTED"]

expect below(["for i in b {", "\tA.a()", "}", "if c == D.{ a: 1 }", "for i in (match x { _ => [1] })", "for i in match x { _ => [1] }"]) == ["2:13 BRACES"]

expect below(["else", "\tA.a()", "if a", "B.b()", "else", "if c", "else C.c()"]) == ["2:2 `else` WITHOUT `if`", "6:2 `else` WITHOUT `if`", "8:7 ITEM BEHIND `else`"]

expect below(["(x, z) = f(1)", "let (x, z) = f(1)", "a = b = 2", "a == 2"]) == ["2:9 UNEXPECTED `=`", "4:8 UNEXPECTED `=`"]

# Names.
expect errors("b = 1\na = A.a()\n\tb = B.b()\n\tc = C.c()\n\tc = C.c()\n\tif = C.c()\n\t_d = C.c()\nnames = 2\n") == ["3:2 NAME USED TWICE", "5:2 NAME USED TWICE", "6:2 KEYWORD AS A NAME", "7:2 NAME OF AN ITEM", "8:1 RESERVED NAME"]

expect errors("f = |names| A.a()\n\tB.b()\n") == [] and errors("f = |names| A.a()\n\tb = B.b()\n") == ["1:5 RESERVED NAME"]

expect below(["a = A.a(&b, &a.x)", "b = B.b(&c)", "C.c(&yard)", "C.c(&a.0)", "C.c(& b)"]) == ["3:10 UNKNOWN NAME", "4:6 NO ITEM", "5:6 PATH WITH A NUMBER", "6:6 NAME EXPECTED"]

# A name of a loop counts in its own turn only.
expect below(["for i in b", "\ta = A.a(&a)", "\tfor k in b", "\t\tc = C.c(&a)", "\tB.b(&c)", "B.b(&a)"]) == ["6:7 NAME OF A LOOP", "7:6 NAME OF A LOOP"]

# With a state, a path that is no item is a lens.
expect errors("state S\na = A.a(&x.y)\n\tb = B.b(&b, &x_y)\nat_x_y = 2\nstate T\n") == ["3:14 TWO PATHS WITH ONE NAME", "4:1 RESERVED NAME", "5:1 SECOND `state`"]

# What is left out: an item with an error, what it owns, and an `else` with its `if`.
expect {
	items = Doc.items(Doc.read(inside(["a = A.a(&x)", "\tB.b()", "if (", "\tC.c()", "else", "\tD.d()", "E.e()"])))
	items.map(|i| i.is_left_out) == [False, True, True, True, True, True, True, False]
}

# A change gives the document of the changed text.
expect {
	doc = Doc.change(Doc.read(inside(["a = A.a(&b)", "b = B.b()"])), { at: 35, remove: 1, insert: "cd" })
	Doc.text(doc) == inside(["a = A.a(&b)", "cd = B.b()"]) and Doc.errors(doc).map(|e| (e.line, e.title)) == [(2, "UNKNOWN NAME")]
}

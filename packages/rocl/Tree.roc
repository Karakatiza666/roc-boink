import Doc
import Words

## The items of a file with their owners.
Tree :: [].{

	## An item. `owner` is the line of its owner, 0 at column 0.
	Row : { line : U64, owner : U64, depth : U64, kind : Str, name : Str, code : Str }

	## All lines of code of the file in its order. `code` is the line without its layout.
	rows : Doc -> List(Row)
	rows = |doc| {
		items = Doc.items(doc)
		items.keep_if(|i| i.piece.kind != Rest).map(
			|item| {
				owner =
					match item.owner {
						Owner(o) => items.get(o).map_ok(|i| i.line) ?? 0
						Top => 0
					}
				{ line: item.line, owner, depth: item.depth, kind: kind_name(item), name: item.piece.name, code: Words.whole(doc, item) }
			},
		)
	}

	## One line for each item: its line in the file and its code, indented below its owner.
	text : Doc -> Str
	text = |doc| {
		all = rows(doc)
		digits = (all.last().map_ok(|r| r.line) ?? 0).to_str().count_utf8_bytes()
		lines = all.map(
			|r| {
				number = r.line.to_str()
				"${Str.repeat(" ", digits - number.count_utf8_bytes())}${number}  ${Str.repeat("  ", r.depth)}${Words.short(r.code, 100)}\n"
			},
		)
		Str.join_with(lines, "")
	}

	## A list with one object for each row, with the names of the fields of `Row`.
	json : Doc -> Str
	json = |doc| {
		lines = rows(doc).map(|r| "\n\t{\"line\": ${r.line.to_str()}, \"owner\": ${r.owner.to_str()}, \"depth\": ${r.depth.to_str()}, \"kind\": \"${r.kind}\", \"name\": \"${r.name}\", \"code\": ${Words.json(r.code)}}")
		"[${Str.join_with(lines, ",")}\n]\n"
	}
}

kind_name : Doc.Item -> Str
kind_name = |item|
	match item.piece.kind {
		Import => "import"
		Type => "type"
		Annotation => "annotation"
		Define => "definition"
		State => "state"
		Expect => "expect"
		Item => "item"
		Let => "let"
		For => "for"
		If => "if"
		ElseIf => "else if"
		Else => "else"
		Rest | Unknown => "unknown"
	}

expect Tree.text(Doc.read("import a.B\n\nyard = B.new({})\n\t# a wall\n\twall = B.wall(1,\n\t\t2)\n\t\tB.ball(1)\n\n\tfor i in 0..<2\n\t\tB.ball(i)\n")) == " 1  import a.B\n 3  yard = B.new({})\n 5    wall = B.wall(1, 2)\n 7      B.ball(1)\n 9    for i in 0..<2\n10      B.ball(i)\n"
expect Tree.rows(Doc.read("a = f(1)\n\tb = g(1)\n\t\th(1)\n")).map(|r| (r.owner, r.kind, r.name)) == [(0, "definition", "a"), (1, "item", "b"), (2, "item", "")]

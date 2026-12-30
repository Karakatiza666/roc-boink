import Doc
import Lex
import Scan
import Words

## The standard layout of a `.rocl` file: tabs, the lines of an item that start with `.method` or an
## operator two levels deeper than it, at most one blank line, and each expression as `roc fmt`
## writes it.
##
##     source = Fmt.roc_source(doc)
##     # `source` through `roc fmt --stdin` gives `formatted`.
##     Fmt.with_roc(doc, formatted)
##
## The result has the same items, owners, code and comments as the file. An expression that `roc
## fmt` would change in more than its layout keeps its lines.
Fmt :: [].{

	## The layout without `roc fmt`: the lines of the file with other indentations.
	layout : Doc -> Try(Str, [HasErrors, Unsafe])
	layout = |doc| if (Doc.errors(doc).is_empty()) checked(doc, compose(doc, [])) else Err(HasErrors)

	## Roc code with each expression of the file, for `roc fmt --stdin`.
	roc_source : Doc -> Str
	roc_source = |doc| {
		var $out = []
		var $i = 0
		for item in Doc.items(doc) {
			match form_of(item) {
				AsItIs => {}
				Between(before, after) => {
					text = with_marks(doc, item, before == "")
					$out = $out.append("${mark($i)}\n${before}${text}\n${after}")
				}
			}
			$i = $i + 1
		}
		Str.join_with($out, "")
	}

	## The layout with the output of `roc fmt` for `roc_source`.
	with_roc : Doc, Str -> Try(Str, [HasErrors, Unsafe])
	with_roc = |doc, formatted| {
		if !Doc.errors(doc).is_empty() {
			Err(HasErrors)
		} else {
			match checked(doc, compose(doc, pieces_of(doc, formatted))) {
				Ok(text) => Ok(text)
				Err(_) => layout(doc)
			}
		}
	}
}

mark : U64 -> Str
mark = |i| "# rocl item ${i.to_str()}"

## How an item stands in the Roc code: the text before and after its expression.
form_of : Doc.Item -> [AsItIs, Between(Str, Str)]
form_of = |item|
	match item.piece.kind {
		Item => Between("it = ", "")
		If | ElseIf => Between("it = ", "")
		Let => Between("it = {\n", "{}\n}\n")
		For => Between("it = {\nfor ", "{\n{}\n}\n{}\n}\n")
		State => Between("it : ", "")
		Define | Type | Annotation | Expect => Between("", "")
		Import | Else | Rest | Unknown => AsItIs
	}

## The code of an item from its expression, or from its first word, with a Roc name for each `&`. A
## comment behind the code belongs to it. The `{` of a `for` needs the end of the line, so there the
## comment is left out, and the item keeps its lines.
with_marks : Doc, Doc.Item, Bool -> Str
with_marks = |doc, item, is_whole| {
	p = item.piece
	from = if (is_whole) p.head else p.expr
	src = Doc.bytes(doc)
	end = if (p.kind == For) p.end else p.size
	var $out = []
	var $at = from
	var $number = 0
	for r in p.refs {
		$out = $out.concat(src.sublist({ start: item.at + $at, len: r.at - $at })).concat(stand_in($number).to_utf8())
		$at = r.at + r.len
		$number = $number + 1
	}
	Str.from_utf8_lossy($out.concat(src.sublist({ start: item.at + $at, len: end - $at }))).trim_end()
}

## A Roc name for the `&` number `i` of an item.
stand_in : U64 -> Str
stand_in = |i| "rocl_ref_${i.to_str()}_"

## The lines of an item without its indentation, or `Keep`: its lines in the file.
Piece : [Keep, Lines(List(Str))]

## The output of `roc fmt`, cut at the marks. An item whose code or comments differ keeps its lines.
pieces_of : Doc, Str -> List(Piece)
pieces_of = |doc, formatted| {
	items = Doc.items(doc)
	var $pieces = List.repeat(Keep, items.len())
	var $lines = []
	var $index = items.len()
	for line in formatted.split_on("\n").append(mark(items.len())) {
		match line.drop_prefix("# rocl item ") {
			number if number != line => {
				match items.get($index) {
					Ok(item) => {
						$pieces = $pieces.set($index, piece_of(doc, item, $lines)) ?? []
					}
					Err(_) => {}
				}
				$lines = []
				$index = U64.from_str(number) ?? items.len()
			}
			_ => {
				$lines = $lines.append(line)
			}
		}
	}
	$pieces
}

piece_of : Doc, Doc.Item, List(Str) -> Piece
piece_of = |doc, item, lines| {
	whole = without_blank_end(lines)
	unindented = |list| list.map(|l| l.drop_prefix("\t"))
	expression =
		match item.piece.kind {
			Let => unindented(whole.drop_first(1).drop_last(2))
			For => {
				inside = unindented(whole.drop_first(1).drop_last(4))
				last = inside.last() ?? ""
				inside.drop_last(1).append(last.drop_suffix(" {")).map_with_index(|l, i| if (i == 0) l.drop_prefix("for ") else l)
			}
			_ if form_of(item) == Between("", "") => whole
			State => whole.map_with_index(|l, i| if (i == 0) l.drop_prefix("it : ") else l)
			_ => whole.map_with_index(|l, i| if (i == 0) l.drop_prefix("it = ") else l)
		}
	head = if (form_of(item) == Between("", "")) "" else head_text(doc, item)
	named = expression.map_with_index(|l, i| if (i == 0) "${head}${l}" else l)
	text = item.piece.refs.fold_with_index(Str.join_with(named, "\n"), |t, r, i| t.replace_first(stand_in(i), "&${Str.join_with(r.path, ".")}"))
	if (is_same(doc, item, text)) Lines(text.split_on("\n")) else Keep
}

without_blank_end : List(Str) -> List(Str)
without_blank_end = |lines|
	match lines {
		[.. as before, last] if last.trim() == "" => without_blank_end(before)
		_ => lines
	}

## What stands before the expression of an item, with single spaces.
head_text : Doc, Doc.Item -> Str
head_text = |doc, item|
	match item.piece.kind {
		Item => if (item.piece.name == "") "" else "${item.piece.name} = "
		Let => "let "
		For => "for "
		If => "if "
		ElseIf => "else if "
		State => "state "
		_ => Str.from_utf8_lossy(Doc.bytes(doc).sublist({ start: item.at + item.piece.head, len: item.piece.expr - item.piece.head }))
	}

## Whether the text is one item with the code and the comments of `item`.
is_same : Doc, Doc.Item, Str -> Bool
is_same = |doc, item, text| {
	src = Doc.bytes(doc)
	# At its depth, because the kind of a line depends on it.
	indented = if (item.piece.tabs + item.piece.spaces == 0) text else "\t${text.replace_each("\n", "\n\t")}"
	new = Doc.read(indented)
	match Doc.items(new) {
		[one] => {
			comments = |s, from, end| Words.tokens(s, from, end).keep_if(|t| t.kind == Comment).map(|t| Str.from_utf8_lossy(Lex.bytes(s, t)).trim_end())
			one.piece.kind == item.piece.kind and one.piece.name == item.piece.name and one.piece.faults.is_empty() and Words.of(new, one) == Words.of(doc, item)
				and comments(Doc.bytes(new), 0, one.piece.size) == comments(src, item.at + item.piece.head, item.at + item.piece.size)
		}
		_ => False
	}
}

## The whole file: for each item the comments before it, then its lines.
compose : Doc, List(Piece) -> Str
compose = |doc, pieces| {
	src = Doc.bytes(doc)
	items = Doc.items(doc)
	var $out = []
	var $i = 0
	var $depth_before = 0
	for item in items {
		p = item.piece
		depth = if (p.kind == Rest) 0 else item.depth
		lead = src.sublist({ start: item.at, len: p.head })
		$out = $out.concat(lead_lines(doc, lead, depth, max(depth, $depth_before), $out.is_empty()))
		if p.kind != Rest {
			lines =
				match pieces.get($i) ?? Keep {
					Lines(list) => deeper_chain(list)
					Keep => kept_lines(doc, item)
				}
			indentation = Str.repeat("\t", depth)
			$out = $out.concat(lines.map(|l| if (l == "") "" else "${indentation}${l}"))
		}
		$depth_before = depth
		$i = $i + 1
	}
	Str.join_with(without_blank_end($out).map(|l| "${l}\n"), "")
}

max : U64, U64 -> U64
max = |a, b| if (a > b) a else b

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

## The blank lines and comments before an item. A comment that is deeper than the item, such as one
## at the end of a block, stays deeper, but not deeper than `most` levels.
lead_lines : Doc, List(U8), U64, U64, Bool -> List(Str)
lead_lines = |doc, lead, depth, most, is_start| {
	var $out = []
	var $at = 0
	while $at < lead.len() {
		stop = Lex.line_end(lead, $at)
		line = lead.sublist({ start: $at, len: stop.end - $at })
		# The last part of `lead` is the indentation of the item.
		if stop.next < lead.len() or lead.last() == Ok('\n') or line.contains('#') {
			text = Str.from_utf8_lossy(line).drop_prefix("\u(feff)").trim()
			if text == "" {
				is_second = $out.last() == Ok("") or (is_start and $out.is_empty())
				$out = if (is_second) $out else $out.append("")
			} else {
				tabs = line.keep_until(|b| b != ' ' and b != '\t')
				level = level_of(doc, { tabs: tabs.count_if(|b| b == '\t'), spaces: tabs.count_if(|b| b == ' ') })
				$out = $out.append("${Str.repeat("\t", max(depth, min(level, most)))}${text}")
			}
		}
		$at = stop.next
	}
	$out
}

level_of : Doc, { tabs : U64, spaces : U64 } -> U64
level_of = |doc, i|
	match Doc.unit(doc) {
		Tab => Scan.width(i) // Scan.width({ tabs: 1, spaces: 0 })
		Spaces(n) => i.tabs + i.spaces // n
	}

## The lines of an item from `roc fmt`, with those after a `.method` or an operator one level deeper.
deeper_chain : List(Str) -> List(Str)
deeper_chain = |lines| {
	src = Str.join_with(lines, "\n").to_utf8()
	var $out = []
	var $at = 0
	var $open = []
	var $is_chain = False
	for text in lines {
		line = Lex.line(src, $at, $open)
		head = text.to_utf8().keep_until(|b| b != '\t').len()
		$is_chain = $is_chain or ($at > 0 and $open.is_empty() and Lex.continues(src, $at + head))
		$out = $out.append(if ($is_chain and text != "") "\t${text}" else text)
		$open = line.open
		$at = line.next
	}
	$out
}

## The lines of an item as in the file, with another indentation.
kept_lines : Doc, Doc.Item -> List(Str)
kept_lines = |doc, item| {
	src = Doc.bytes(doc)
	p = item.piece
	unit =
		match Doc.unit(doc) {
			Tab => Scan.width({ tabs: 1, spaces: 0 })
			Spaces(n) => n
		}
	text = |from, end| Str.from_utf8_lossy(src.sublist({ start: item.at + from, len: end - from })).trim_end()
	first = text(p.head, Lex.line_end(src, item.at + p.head).end - item.at)
	var $out = [first]
	for row in p.rows {
		if row.at == row.end {
			$out = if ($out.last() == Ok("")) $out else $out.append("")
		} else {
			tabs = (if (row.tabs > 0) row.tabs + 1 else 0) + row.extra // unit
			$out = $out.append("${Str.repeat("\t", tabs)}${Str.repeat(" ", row.extra % unit)}${text(row.at, row.end)}")
		}
	}
	$out
}

## The text, when it has the same items, owners, code and comments as the file.
checked : Doc, Str -> Try(Str, [HasErrors, Unsafe])
checked = |doc, text| {
	new = Doc.read(text)
	code_items = |d| Doc.items(d).keep_if(|i| i.piece.kind != Rest)
	old_items = code_items(doc)
	new_items = code_items(new)
	is_equal = |a, b| a.piece.kind == b.piece.kind and a.piece.name == b.piece.name and a.owner == b.owner and Words.of(doc, a) == Words.of(new, b)
	is_safe = Doc.errors(new).is_empty() and old_items.len() == new_items.len() and List.map2(old_items, new_items, is_equal).all(|ok| ok) and Words.comments(doc) == Words.comments(new)
	if (is_safe) Ok(text) else Err(Unsafe)
}

expect Fmt.layout(Doc.read("\n\na  = f(1)   \r\n  # one\n  b = g({\n     x: 1,\n\n\n     y: 2\n  }) # two\n    .at(1)\n    # three\n    .at({\n      z: 1 })\n    h(1)\n    # four\n\n\n# five\n  # six")) == Ok("a  = f(1)\n\t# one\n\tb = g({\n\t\t x: 1,\n\n\t\t y: 2\n\t}) # two\n\t\t\t.at(1)\n\t\t\t# three\n\t\t\t.at({\n\t\t\t\tz: 1 })\n\t\th(1)\n\t\t# four\n\n# five\n\t# six\n")
expect Fmt.layout(Doc.read("a = f(1\n")) == Err(HasErrors)
expect Fmt.layout(Doc.read("a = f(1)\n\t\t\t\t\t# deep\n\tg(1)\n")) == Ok("a = f(1)\n\t# deep\n\tg(1)\n")
expect {
	doc = Doc.read("a = A.a()\n\tf(&b,1)\n\t\t\t.at(2)\n\tb = g(1)\n")
	formatted = "# rocl item 0\na = A.a()\n\n# rocl item 1\nit = f(rocl_ref_0_, 1)\n\t.at(2)\n\n# rocl item 2\nit = g(1)\n"
	Fmt.with_roc(doc, formatted) == Ok("a = A.a()\n\tf(&b, 1)\n\t\t\t.at(2)\n\tb = g(1)\n")
}

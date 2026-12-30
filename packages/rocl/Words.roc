import Doc
import Lex
import Scan

## The code of an item without its layout: for messages, and to compare the items of two files.
Words :: [].{

	## The tokens of the bytes from `from` to `end`, comments too. The offsets are those of `src`.
	tokens : List(U8), U64, U64 -> List(Lex.Token)
	tokens = |src, from, end| {
		text = src.take_first(end)
		var $tokens = []
		var $open = []
		var $at = from
		while $at < end {
			row = Lex.line(text, $at, $open)
			$tokens = $tokens.concat(row.tokens)
			$open = row.open
			$at = row.next
		}
		$tokens
	}

	## The words of the expression of an item. Two items with the same words mean the same: a comma
	## before a closing bracket, comments and the layout do not count.
	of : Doc, Doc.Item -> List(Str)
	of = |doc, item| {
		src = Doc.bytes(doc)
		shown(src, code(doc, item)).map(|t| Str.from_utf8_lossy(Lex.bytes(src, t)))
	}

	## The comments of the file, in its order.
	comments : Doc -> List(Str)
	comments = |doc| {
		src = Doc.bytes(doc)
		var $found = []
		for item in Doc.items(doc) {
			for t in tokens(src, item.at, item.at + item.piece.size) {
				if t.kind == Comment {
					$found = $found.append(Str.from_utf8_lossy(Lex.bytes(src, t)).trim_end())
				}
			}
		}
		$found
	}

	## The expression of an item on one line.
	line : Doc, Doc.Item -> Str
	line = |doc, item| {
		src = Doc.bytes(doc)
		join(src, shown(src, code(doc, item)))
	}

	## The words from `first` to before `end` of `Words.of` on one line, with the spaces of the file.
	part : Doc, Doc.Item, U64, U64 -> Str
	part = |doc, item, first, end| {
		src = Doc.bytes(doc)
		join(src, shown(src, code(doc, item)).take_first(end).drop_first(first))
	}

	## An item for a message: its name, else the start of its line. `for`, `if` and `else` are items here.
	label : Doc, Doc.Item -> Str
	label = |doc, item| if (item.piece.name != "" and item.piece.kind != Let) item.piece.name else short(whole(doc, item), 40)

	## An item on one line as the file has it: `mug = Thing.prop(..)`, `for i in 0..<4`, `else`.
	whole : Doc, Doc.Item -> Str
	whole = |doc, item| {
		src = Doc.bytes(doc)
		join(src, shown(src, code_from(src, item, item.piece.head)))
	}

	## The text as a string of JSON.
	json : Str -> Str
	json = |text| {
		escaped = text.to_utf8().fold(
			['"'],
			|out, b|
				match b {
					'"' => out.concat(['\\', '"'])
					'\\' => out.concat(['\\', '\\'])
					'\n' => out.concat(['\\', 'n'])
					'\t' => out.concat(['\\', 't'])
					'\r' => out.concat(['\\', 'r'])
					_ => out.append(if (b < 0x20) ' ' else b)
				},
		)
		Str.from_utf8_lossy(escaped.append('"'))
	}

	## At most `max` characters of the text, with `..` for the rest.
	short : Str, U64 -> Str
	short = |text, max| {
		bytes = text.to_utf8()
		if bytes.len() <= max {
			text
		} else {
			var $end = max - 2
			# Not in the middle of a character.
			while $end > 0 and (bytes.get($end) ?? 0) >= 0x80 and (bytes.get($end) ?? 0) < 0xC0 {
				$end = $end - 1
			}
			"${Str.from_utf8_lossy(bytes.take_first($end))}.."
		}
	}
}

code : Doc, Doc.Item -> List(Lex.Token)
code = |doc, item| code_from(Doc.bytes(doc), item, item.piece.expr)

code_from : List(U8), Doc.Item, U64 -> List(Lex.Token)
code_from = |src, item, from| Words.tokens(src, item.at + from, item.at + item.piece.end).keep_if(|t| t.kind != Comment)

## The tokens without the commas before a closing bracket.
shown : List(U8), List(Lex.Token) -> List(Lex.Token)
shown = |src, tokens| {
	var $out = List.with_capacity(tokens.len())
	var $i = 0
	for t in tokens {
		$i = $i + 1
		is_comma = t.kind == Op and Lex.bytes(src, t) == [',']
		is_last =
			match tokens.get($i) {
				Ok({ kind: Close, .. }) => True
				_ => False
			}
		if !(is_comma and is_last) {
			$out = $out.append(t)
		}
	}
	$out
}

## The tokens on one line. White space with a line break in it goes away inside of brackets and
## before a method.
join : List(U8), List(Lex.Token) -> Str
join = |src, tokens| {
	var $out = []
	var $end = 0
	var $before = Comment
	for t in tokens {
		between = src.sublist({ start: $end, len: t.at.minus_saturated($end) })
		is_break = between.contains('\n')
		is_tight = is_break and ($before == Open or t.kind == Close or src.get(t.at) == Ok('.'))
		has_space = !$out.is_empty() and !between.is_empty() and !is_tight
		$out = (if (has_space) $out.append(' ') else $out).concat(Lex.bytes(src, t))
		$end = t.at + t.len
		$before = t.kind
	}
	Str.from_utf8_lossy($out)
}

test_items : Str -> List(Str)
test_items = |text| {
	doc = Doc.read(text)
	Doc.items(doc).keep_if(|i| i.piece.kind != Rest).map(|i| Words.whole(doc, i))
}

expect test_items("a = f({\n\tx: 1, # one\n\ty: 2,\n})\n\tb = g( 1 )\n\t\t\t.at(2)\n\tfor i in 0..<4\n") == ["a = f({x: 1, y: 2})", "b = g( 1 ).at(2)", "for i in 0..<4"]
expect Words.short("abcdef", 6) == "abcdef" and Words.short("abcdefg", 6) == "abcd.." and Words.short("abcé567", 6) == "abc.."
expect {
	doc = Doc.read("# 1\na = f(1, # 2\n\t2,) # 3\n\n# 4\n")
	Words.comments(doc) == ["# 1", "# 2", "# 3", "# 4"] and Doc.items(doc).map(|i| Words.of(doc, i)) == [["f", "(", "1", ",", "2", ")"], []]
}
expect Words.json("a\"b\\c\n\té") == "\"a\\\"b\\\\c\\n\\té\""

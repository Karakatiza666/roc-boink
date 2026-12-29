import Lex

## Cuts the text into pieces, one for each item, definition or other line. A piece depends only on
## the text from its start on, so an edit can keep the pieces around it.
Scan :: [].{

	## What a piece is. `Rest` is the blank lines and comments at the end of the file. `Unknown` is
	## a line that is none of the others, and it always has a fault.
	Kind : [Import, Type, Annotation, Define, State, Expect, Item, Let, For, If, ElseIf, Else, Rest, Unknown]

	## `&home.lamp`: its place and `["home", "lamp"]`.
	Ref : { at : U64, len : U64, path : List(Str) }

	## A line of the piece after the first one: its text without the indentation. A generated line
	## has `tabs` tabs and `extra` columns more than the first line of the piece.
	Row : { at : U64, end : U64, tabs : U64, extra : U64 }

	## All offsets count from the start of the piece.
	##
	## | Field | Meaning |
	## |---|---|
	## | `size`, `lines` | The bytes and line ends of the piece, with the blank lines and comments before its first line of code |
	## | `seen` | The number of bytes that decide the piece. They go to the end of the next line of code, and further when a bracket is not closed |
	## | `head`, `head_line` | The first character of code, and the number of lines before its line |
	## | `end` | The end of the code, without a comment behind it |
	## | `tabs`, `spaces` | The indentation |
	## | `name`, `name_at` | The name of an item, a definition, a type or a `let` with one name, else `""` |
	## | `expr` | The start of the expression. For `state` the start of the type, for `let` and `for` the start of the pattern |
	## | `body` | As `expr`, but for a function at column 0 the start of its body: after `\|h\|` |
	## | `gap` | A blank line is before the piece |
	## | `chain` | A line starts with `.method` or an operator, outside of brackets |
	## | `loose` | The expression needs `( )` before a method can follow |
	## | `own_names` | A parameter or a local definition is called `names` |
	## | `locals` | The number of `_` that a generated local name needs to differ from the names of the piece |
	Piece : {
		kind : Kind,
		size : U64,
		seen : U64,
		lines : U64,
		head : U64,
		head_line : U64,
		end : U64,
		tabs : U64,
		spaces : U64,
		name : Str,
		name_at : U64,
		expr : U64,
		body : U64,
		gap : Bool,
		chain : Bool,
		loose : Bool,
		own_names : Bool,
		locals : U64,
		refs : List(Ref),
		rows : List(Row),
		faults : List(Lex.Fault),
	}

	## The columns of an indentation when the reader does not know the unit of the file: a tab is 4.
	width : { tabs : U64, spaces : U64, .. } -> U64
	width = |i| i.tabs * tab_columns + i.spaces

	## The first piece of `src`, which is not empty.
	piece : List(U8) -> Piece
	piece = |src| {
		lead = skip(src, 0)
		if lead.head == src.len() {
			{ ..empty, kind: Rest, size: src.len(), seen: src.len(), lines: lead.lines, head: src.len(), head_line: lead.lines, end: src.len(), expr: src.len(), body: src.len(), gap: lead.gap }
		} else {
			classify(src, lead, extent(src, lead))
		}
	}
}

tab_columns : U64
tab_columns = 4

empty : Scan.Piece
empty = {
	kind: Unknown,
	size: 0,
	seen: 0,
	lines: 0,
	head: 0,
	head_line: 0,
	end: 0,
	tabs: 0,
	spaces: 0,
	name: "",
	name_at: 0,
	expr: 0,
	body: 0,
	gap: False,
	chain: False,
	loose: False,
	own_names: False,
	locals: 0,
	refs: [],
	rows: [],
	faults: [],
}

byte : List(U8), U64 -> U8
byte = |src, i| src.get(i) ?? 0

## The next line of code: its start, its first character `head`, its indentation, and the number of
## blank lines and comments before it. At the end of the text, `head` is the size of the text.
Lead : { at : U64, head : U64, tabs : U64, spaces : U64, lines : U64, gap : Bool }

skip : List(U8), U64 -> Lead
skip = |src, from| {
	size = src.len()
	var $at = from
	var $head = from
	var $tabs = 0
	var $spaces = 0
	var $lines = 0
	var $gap = False
	var $looking = from < size
	while $looking {
		# A byte order mark at the start of the file is not code.
		$head = if ($at == 0 and byte(src, 0) == 0xEF and byte(src, 1) == 0xBB and byte(src, 2) == 0xBF) 3 else $at
		$tabs = 0
		$spaces = 0
		while byte(src, $head) == ' ' or byte(src, $head) == '\t' {
			if byte(src, $head) == '\t' {
				$tabs = $tabs + 1
			} else {
				$spaces = $spaces + 1
			}
			$head = $head + 1
		}
		b = byte(src, $head)
		is_blank = $head == size or b == '\n' or (b == '\r' and ($head + 1 == size or byte(src, $head + 1) == '\n'))
		if is_blank or b == '#' {
			next = Lex.line_end(src, $head).next
			$gap = $gap or is_blank
			if next == size {
				$looking = False
				$head = size
				if $head > $at and byte(src, size - 1) == '\n' {
					$lines = $lines + 1
				}
			} else {
				$lines = $lines + 1
				$at = next
			}
		} else {
			$looking = False
		}
	}
	{ at: $at, head: $head, tabs: $tabs, spaces: $spaces, lines: $lines, gap: $gap }
}

## The lines of a piece. `size`: the start of the line after it. `lines`: the line ends in it.
## `tokens`: without comments.
Extent : { size : U64, seen : U64, lines : U64, tokens : List(Lex.Token), rows : List(Scan.Row), faults : List(Lex.Fault), chain : Bool }

## The state of `extent` before a line inside of an open bracket. A broken piece can end there.
Mark : { at : U64, size : U64, lines : U64, tokens : U64, rows : U64, depth : U64 }

extent : List(U8), Lead -> Extent
extent = |src, lead| {
	first = Lex.line(src, lead.head, [])
	first_width = Scan.width(lead)
	var $tokens = code(first.tokens)
	var $open = first.open
	var $faults = first.faults
	var $size = first.next
	var $seen = src.len()
	var $lines = lead.lines + ends(src, first)
	var $rows = []
	var $marks = []
	var $chain = False
	# The generated lines keep their distance from a line of this width, which gets `$from_tabs` tabs
	# more than the first line.
	var $from_width = first_width
	var $from_tabs = 0
	is_typing = first_width == 0 and is_type_line(src, $tokens)
	var $looking = $size < src.len()
	while $looking {
		next = skip(src, $size)
		wide = Scan.width(next)
		is_open = !$open.is_empty()
		b = byte(src, next.head)
		is_closer = b == ')' or b == ']' or b == '}'
		goes_on = Lex.continues(src, next.head)
		belongs =
			if next.head == src.len() {
				False
			} else if is_open {
				wide > first_width or (is_closer and wide == first_width)
			} else {
				wide > first_width and (goes_on or (is_typing and type_goes_on(src, $tokens, next.head)))
			}
		if belongs {
			if is_open {
				$marks = $marks.append({ at: next.at, size: $size, lines: $lines, tokens: $tokens.len(), rows: $rows.len(), depth: $open.len() })
			} else if goes_on {
				$chain = True
				$from_width = wide
				$from_tabs = 1
			}
			line = Lex.line(src, next.at, $open)
			$rows = add_rows($rows, src, $size, next, line.end, $from_width, $from_tabs)
			$tokens = $tokens.concat(code(line.tokens))
			$open = line.open
			$faults = $faults.concat(line.faults)
			$size = line.next
			$lines = $lines + next.lines + ends(src, line)
			$looking = $size < src.len()
		} else {
			$seen = Lex.line_end(src, next.head).next
			$looking = False
		}
	}
	whole = { size: $size, seen: $seen, lines: $lines, tokens: $tokens, rows: $rows, faults: $faults, chain: $chain }
	match $open.last() {
		Err(_) => whole
		Ok(bracket) => unclosed(src, whole, $marks, bracket, $open.len())
	}
}

code : List(Lex.Token) -> List(Lex.Token)
code = |tokens|
	match tokens.last() {
		Ok({ kind: Comment, .. }) => tokens.drop_last(1)
		_ => tokens
	}

ends : List(U8), Lex.Line -> U64
ends = |src, line| if (line.next > line.end and byte(src, line.next - 1) == '\n') 1 else 0

## The rows of the blank lines and comments from `from` on, and of the line of code `lead`.
add_rows : List(Scan.Row), List(U8), U64, Lead, U64, U64, U64 -> List(Scan.Row)
add_rows = |rows, src, from, lead, end, from_width, from_tabs| {
	extra = Scan.width(lead).minus_saturated(from_width)
	var $rows = rows
	var $at = from
	while $at < lead.at {
		stop = Lex.line_end(src, $at)
		var $head = $at
		while $head < stop.end and (byte(src, $head) == ' ' or byte(src, $head) == '\t') {
			$head = $head + 1
		}
		$rows = $rows.append({ at: $head, end: stop.end, tabs: from_tabs, extra })
		$at = stop.next
	}
	$rows.append({ at: lead.head, end, tabs: from_tabs, extra })
}

## A piece with an open bracket. It ends before the first line that looks like an item, so that one
## missing bracket does not take all owned items out of the tree. A line of a list or of a call
## has a comma at its end or before it, and does not look like an item.
unclosed : List(U8), Extent, List(Mark), Lex.Open, U64 -> Extent
unclosed = |src, whole, marks, bracket, depth| {
	open_bracket = {
		at: bracket.at,
		len: if (bracket.mark == '"' or bracket.mark == '\\') 2 else 1,
		title: "UNCLOSED BRACKET",
		text: if (depth == 1) "This bracket is not closed before the next item." else "This bracket is not closed before the next item, and ${(depth - 1).to_str()} more before it.",
	}
	inside = marks.keep_if(|m| m.depth == depth and m.at > bracket.at)
	cut = inside.find_first(|m| looks_like_item(src, whole.tokens, m, m.at == (inside.first() ?? m).at))
	match cut {
		Err(_) => { ..whole, faults: whole.faults.append(open_bracket) }
		Ok(m) => {
			..whole,
			size: m.size,
			lines: m.lines,
			tokens: whole.tokens.take_first(m.tokens),
			rows: whole.rows.take_first(m.rows),
			faults: whole.faults.keep_if(|f| f.at < m.at).append(open_bracket),
		}
	}
}

looks_like_item : List(U8), List(Lex.Token), Mark, Bool -> Bool
looks_like_item = |src, tokens, mark, is_first| {
	head = token(tokens, mark.tokens)
	after = token(tokens, mark.tokens + 1)
	line = Lex.line_end(src, mark.at)
	var $last = mark.tokens
	while token(tokens, $last + 1).kind != Comment and token(tokens, $last + 1).at < line.end {
		$last = $last + 1
	}
	follows_comma = is_op(src, token(tokens, mark.tokens - 1), ',')
	starts =
		match head.kind {
			Word =>
				match Lex.bytes(src, head) {
					['l', 'e', 't'] | ['f', 'o', 'r'] | ['i', 'f'] => True
					_ => is_op(src, after, '=') or is_op(src, after, '.') or after.kind == Open
				}
			Upper => is_op(src, after, '.')
			_ => False
		}
	starts and !is_op(src, token(tokens, $last), ',') and (is_first or !follows_comma)
}

## The token `i`. After the last one: a comment, which no list of tokens here has.
token : List(Lex.Token), U64 -> Lex.Token
token = |tokens, i| tokens.get(i) ?? { kind: Comment, at: 0, len: 0, depth: 0 }

## Whether the token is the operator of this one character.
is_op : List(U8), Lex.Token, U8 -> Bool
is_op = |src, t, b| t.kind == Op and t.len == 1 and byte(src, t.at) == b

## Whether the token is `:`, `:=` or `::`.
is_colon : List(U8), Lex.Token -> Bool
is_colon = |src, t| t.kind == Op and byte(src, t.at) == ':'

## Whether a line at column 0 is an import, a type or an annotation. These may go on after `,`,
## `->` and before `where`.
is_type_line : List(U8), List(Lex.Token) -> Bool
is_type_line = |src, tokens| {
	first = token(tokens, 0)
	first.kind == Upper or (first.kind == Word and is_colon(src, token(tokens, 1)))
}

type_goes_on : List(U8), List(Lex.Token), U64 -> Bool
type_goes_on = |src, tokens, head| {
	last = token(tokens, tokens.len() - 1)
	ends_open = last.kind == Op and [',', '>', ':', '='].contains(byte(src, last.at + last.len - 1))
	next = src.sublist({ start: head, len: 5 })
	ends_open or byte(src, head) == ',' or next.starts_with(['=', '>']) or next == ['w', 'h', 'e', 'r', 'e']
}

## What a line is by its first words.
Head : [Named, Bare, Colon, Import, Expect, State, Let, For, If, Else, Statement, Sign]

head_of : List(U8), List(Lex.Token) -> Head
head_of = |src, tokens| {
	first = token(tokens, 0)
	after = token(tokens, 1)
	if first.kind == Op {
		if (is_op(src, first, '!')) Bare else Sign
	} else if first.kind == Close {
		Sign
	} else if first.kind == Word and is_op(src, after, '=') {
		Named
	} else if first.kind == Word and is_colon(src, after) {
		Colon
	} else if first.kind == Word {
		match Lex.bytes(src, first) {
			['l', 'e', 't'] => Let
			['f', 'o', 'r'] => For
			['i', 'f'] => If
			['e', 'l', 's', 'e'] => Else
			['i', 'm', 'p', 'o', 'r', 't'] => Import
			['e', 'x', 'p', 'e', 'c', 't'] => Expect
			['s', 't', 'a', 't', 'e'] if after.kind == Upper or after.kind == Open or tokens.len() == 1 => State
			['v', 'a', 'r'] | ['r', 'e', 't', 'u', 'r', 'n'] | ['w', 'h', 'i', 'l', 'e'] | ['b', 'r', 'e', 'a', 'k'] | ['d', 'b', 'g'] => Statement
			_ => Bare
		}
	} else if first.kind == Upper and find(tokens, 1, |t| t.depth == 0 and is_colon(src, t)).is_ok() {
		Colon
	} else {
		Bare
	}
}

## The number of the first token from `from` on that `test` accepts.
find : List(Lex.Token), U64, (Lex.Token -> Bool) -> Try(U64, [NotFound])
find = |tokens, from, test| {
	var $i = from
	while $i < tokens.len() and !test(token(tokens, $i)) {
		$i = $i + 1
	}
	if ($i < tokens.len()) Ok($i) else Err(NotFound)
}

classify : List(U8), Lead, Extent -> Scan.Piece
classify = |src, lead, extent_| {
	tokens = extent_.tokens
	last = token(tokens, tokens.len() - 1)
	end = last.at + last.len
	first = token(tokens, 0)
	base = {
		..empty,
		size: extent_.size,
		seen: extent_.seen,
		lines: extent_.lines,
		head: lead.head,
		head_line: lead.lines,
		end,
		tabs: lead.tabs,
		spaces: lead.spaces,
		expr: lead.head,
		body: lead.head,
		gap: lead.gap,
		chain: extent_.chain,
		locals: locals_of(src, tokens),
		refs: refs_of(src, tokens),
		rows: extent_.rows,
		faults: extent_.faults,
	}
	is_deep = Scan.width(lead) > 0
	head = head_of(src, tokens)
	line =
		match head {
			Named => named(src, tokens, base, is_deep)
			Bare => if (is_deep) item(src, tokens, base, 0) else fault(base, first, "NO DEFINITION", "A line at column 0 defines something, as `yard = ...`. To make this line an item, indent it below its owner.")
			Colon => if (is_deep) fault(base, first, "TYPE BELOW COLUMN 0", "Types stand at column 0. An item needs none.") else typed(src, first, base)
			Import => at_column_0(base, first, is_deep, Import, "An import")
			Expect => at_column_0(base, first, is_deep, Expect, "An `expect`")
			State => if (tokens.len() > 1 or is_deep) state(tokens, at_column_0(base, first, is_deep, State, "The line `state`")) else fault({ ..base, kind: State }, first, "TYPE EXPECTED", "Write the type of the state behind the word: `state State`.")
			Let | For | If | Else if !is_deep => fault(base, first, "NO DEFINITION", "`${text(src, first)}` belongs into the block of a definition. Indent it.")
			Let => let_line(src, tokens, base)
			For => for_line(src, tokens, base)
			If => if (find(tokens, 1, |t| is_else(src, t)).is_ok()) item(src, tokens, base, 0) else condition(src, tokens, { ..base, kind: If }, 1)
			Else => else_line(src, tokens, base)
			Statement => fault(base, first, "STATEMENT", statement_text(text(src, first)))
			Sign => sign(src, base, first, is_deep)
		}
	checked = dangling(src, line, last)
	path_faults(src, tokens, checked)
}

text : List(U8), Lex.Token -> Str
text = |src, t| Str.from_utf8_lossy(Lex.bytes(src, t))

## Adds a fault to a piece that has none. An error inside of a line makes the sense of the line
## uncertain, so a second message about its form would mislead.
fault : Scan.Piece, Lex.Token, Str, Str -> Scan.Piece
fault = |p, t, title, sentence| if (p.faults.is_empty()) { ..p, faults: [{ at: t.at, len: t.len, title, text: sentence }] } else p

at_column_0 : Scan.Piece, Lex.Token, Bool, Scan.Kind, Str -> Scan.Piece
at_column_0 = |p, t, is_deep, kind, what| if (is_deep) fault(p, t, "ONLY AT COLUMN 0", "${what} stands at column 0.") else { ..p, kind }

state : List(Lex.Token), Scan.Piece -> Scan.Piece
state = |tokens, p| if (p.kind == State) { ..p, expr: token(tokens, 1).at, body: token(tokens, 1).at } else p

typed : List(U8), Lex.Token, Scan.Piece -> Scan.Piece
typed = |src, first, p| { ..p, kind: if (first.kind == Upper) Type else Annotation, name: text(src, first), name_at: first.at }

statement_text : Str -> Str
statement_text = |word|
	match word {
		"var" => "An item cannot change a value. For a local definition write `let`: `let x = 2`."
		"while" => "A `while` cannot own items. Use `for`: `for i in 0.U64..<4`."
		_ => "A `${word}` is no item. Write it in a function at column 0."
	}

sign : List(U8), Scan.Piece, Lex.Token, Bool -> Scan.Piece
sign = |src, p, t, is_deep| {
	word = text(src, t)
	if Lex.continues(src, t.at) {
		fault(p, t, "CONTINUATION NOT DEEPER", "This line starts with `${word}`, so it goes on with an item above. Indent it deeper than the first line of that item.")
	} else if word == "-" or word == "|" or word == "||" {
		fault(p, t, "EXPRESSION STARTS WITH A SIGN", "A line cannot start with `${word}`. Put the whole expression in `( )`.")
	} else if is_deep {
		fault(p, t, "NO ITEM", "An item cannot start with `${word}`.")
	} else {
		fault(p, t, "NO DEFINITION", "A line at column 0 defines something, and it cannot start with `${word}`.")
	}
}

## `name = expr` at column 0 or deeper.
named : List(U8), List(Lex.Token), Scan.Piece, Bool -> Scan.Piece
named = |src, tokens, base, is_deep| {
	first = token(tokens, 0)
	word = text(src, first)
	named_piece = { ..base, name: word, name_at: first.at }
	if tokens.len() == 2 {
		kind = if (is_deep) Item else Define
		fault({ ..named_piece, kind, expr: base.end, body: base.end }, token(tokens, 1), "EXPRESSION EXPECTED", "Put the expression on the line of the name `${word}`.")
	} else if Lex.is_keyword(word) and word != "state" {
		fault({ ..named_piece, kind: if (is_deep) Item else Define }, first, "KEYWORD AS A NAME", "`${word}` is a keyword. Choose another name.")
	} else if is_deep {
		checked =
			if word.ends_with("!") or word.starts_with("_") {
				fault(named_piece, first, "NAME OF AN ITEM", "The name of an item starts with a small letter and has no `!`.")
			} else {
				named_piece
			}
		item(src, tokens, checked, 2)
	} else {
		define(src, tokens, named_piece)
	}
}

## An item whose expression starts at the token `from`.
item : List(U8), List(Lex.Token), Scan.Piece, U64 -> Scan.Piece
item = |src, tokens, p, from| {
	at = token(tokens, from).at
	whole = { ..p, kind: Item, expr: at, body: at, loose: find(tokens, from, |t| is_loose(src, t)).is_ok() }
	match find(tokens, from, |t| t.depth == 0 and is_op(src, t, '=')) {
		Err(_) => whole
		Ok(i) => fault(whole, token(tokens, i), "UNEXPECTED `=`", "Only one name can stand before an item. For a local definition write `let`, as in `let (x, z) = place(i)`. To compare, write `==`.")
	}
}

## Whether a method after the expression would not count for the whole expression.
is_loose : List(U8), Lex.Token -> Bool
is_loose = |src, t|
	if t.depth > 0 {
		False
	} else if t.kind == Op {
		!is_op(src, t, '.') and !is_op(src, t, '?')
	} else {
		t.kind == Word and Lex.is_keyword(text(src, t)) and text(src, t) != "state"
	}

## A definition at column 0. `body` is behind the parameters `|a, b|`.
define : List(U8), List(Lex.Token), Scan.Piece -> Scan.Piece
define = |src, tokens, p| {
	from = after_parameters(src, tokens, 2)
	with_names = find(tokens.take_first(from), 2, |t| is_names(src, t)).is_ok()
	start = token(tokens, from)
	{ ..p, kind: Define, expr: token(tokens, 2).at, body: if (from < tokens.len()) start.at else p.end, own_names: with_names }
}

after_parameters : List(U8), List(Lex.Token), U64 -> U64
after_parameters = |src, tokens, from| {
	t = token(tokens, from)
	if is_op(src, t, '|') {
		match find(tokens, from + 1, |u| u.depth == t.depth and is_op(src, u, '|')) {
			Ok(i) => after_parameters(src, tokens, i + 1)
			Err(_) => from
		}
	} else if t.kind == Op and t.len == 2 and Lex.bytes(src, t) == ['|', '|'] {
		after_parameters(src, tokens, from + 1)
	} else {
		from
	}
}

is_names : List(U8), Lex.Token -> Bool
is_names = |src, t| t.kind == Word and Lex.bytes(src, t) == ['n', 'a', 'm', 'e', 's']

let_line : List(U8), List(Lex.Token), Scan.Piece -> Scan.Piece
let_line = |src, tokens, base| {
	first = token(tokens, 0)
	p = { ..base, kind: Let, expr: token(tokens, 1).at, body: token(tokens, 1).at }
	match find(tokens, 1, |t| t.depth == 0 and is_op(src, t, '=')) {
		Ok(i) if i > 1 => {
			one = token(tokens, 1)
			is_name = i == 2 and one.kind == Word
			pattern = tokens.take_first(i)
			lined = { ..p, name: if (is_name) text(src, one) else "", name_at: one.at, own_names: find(pattern, 1, |t| is_names(src, t)).is_ok() }
			if i + 1 == tokens.len() {
				fault(lined, token(tokens, i), "EXPRESSION EXPECTED", "Put the expression on the line of the `let`.")
			} else if find(pattern, 1, |t| t.depth == 0 and is_colon(src, t)).is_ok() {
				fault(lined, one, "TYPE BELOW COLUMN 0", "A `let` has no type. Give a number its type with a suffix: `2.F32`.")
			} else {
				lined
			}
		}
		_ => fault(p, first, "INCOMPLETE `let`", "A `let` has a name and an expression: `let x = 2`.")
	}
}

for_line : List(U8), List(Lex.Token), Scan.Piece -> Scan.Piece
for_line = |src, tokens, base| {
	first = token(tokens, 0)
	p = { ..base, kind: For, expr: token(tokens, 1).at, body: token(tokens, 1).at }
	match find(tokens, 1, |t| t.depth == 0 and t.kind == Word and Lex.bytes(src, t) == ['i', 'n']) {
		Ok(i) if i > 1 and i + 1 < tokens.len() => no_braces(src, tokens, { ..p, own_names: find(tokens.take_first(i), 1, |t| is_names(src, t)).is_ok() }, i + 1)
		_ => fault(p, first, "INCOMPLETE `for`", "A `for` has a name and a list or a range: `for i in 0.U64..<4`.")
	}
}

## `if` or `else if`. The condition starts at the token `from`.
condition : List(U8), List(Lex.Token), Scan.Piece, U64 -> Scan.Piece
condition = |src, tokens, p, from|
	if from >= tokens.len() {
		fault({ ..p, expr: p.end, body: p.end }, token(tokens, from - 1), "INCOMPLETE `if`", "Write the condition behind the `if`, on the same line.")
	} else {
		at = token(tokens, from).at
		no_braces(src, tokens, { ..p, expr: at, body: at }, from)
	}

else_line : List(U8), List(Lex.Token), Scan.Piece -> Scan.Piece
else_line = |src, tokens, base| {
	after = token(tokens, 1)
	if tokens.len() == 1 {
		{ ..base, kind: Else, expr: base.end, body: base.end }
	} else if after.kind == Word and Lex.bytes(src, after) == ['i', 'f'] {
		condition(src, tokens, { ..base, kind: ElseIf }, 2)
	} else if Lex.continues(src, after.at) {
		fault({ ..base, kind: Else }, after, "CONTINUATION OF `else`", "An `else` has no expression that a line can continue. Indent this line below an item.")
	} else {
		fault({ ..base, kind: Else }, after, "ITEM BEHIND `else`", "Put this on its own line below the `else`, one level deeper.")
	}
}

is_else : List(U8), Lex.Token -> Bool
is_else = |src, t| t.depth == 0 and t.kind == Word and Lex.bytes(src, t) == ['e', 'l', 's', 'e']

## A `{ }` at the end of a `for` or `if` line, as Roc has it, is an error. `Foo.{ a: 1 }` and the
## braces of a `match` are part of the expression.
no_braces : List(U8), List(Lex.Token), Scan.Piece, U64 -> Scan.Piece
no_braces = |src, tokens, p, from| {
	is_brace = |t| t.depth == 0 and t.kind == Open and byte(src, t.at) == '{'
	has_match = find(tokens, from, |t| t.depth == 0 and t.kind == Word and Lex.bytes(src, t) == ['m', 'a', 't', 'c', 'h']).is_ok()
	match find(tokens, from + 1, is_brace) {
		Ok(i) if !has_match and ends_expression(token(tokens, i - 1)) => fault(p, token(tokens, i), "BRACES", "The indentation shows which items belong to this line. Remove the `{ }`.")
		_ => p
	}
}

ends_expression : Lex.Token -> Bool
ends_expression = |t|
	match t.kind {
		Word | Upper | Var | Number | Text | Char | Close | Ref => True
		_ => False
	}

## A line of code cannot end with an operator or a comma.
dangling : List(U8), Scan.Piece, Lex.Token -> Scan.Piece
dangling = |src, p, last|
	if last.kind != Op or is_op(src, last, '?') {
		p
	} else if is_op(src, last, '|') {
		fault(p, last, "EXPRESSION EXPECTED", "The body of the function starts on this line. Put its first expression behind the `|`.")
	} else {
		word = text(src, last)
		fault(p, last, "LINE ENDS WITH `${word}`", "The expression ends with `${word}`. To go on in the next line, start that line with the sign, or put the expression in `( )`.")
	}

path_faults : List(U8), List(Lex.Token), Scan.Piece -> Scan.Piece
path_faults = |src, tokens, p|
	if p.refs.is_empty() {
		p
	} else {
		match find(tokens, 0, |t| t.kind == Ref and byte(src, t.at + t.len) == '.' and is_digit(byte(src, t.at + t.len + 1))) {
			Ok(i) => fault(p, token(tokens, i), "PATH WITH A NUMBER", "A path behind `&` has names only, as in `&arm.luff`.")
			Err(_) => p
		}
	}

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

refs_of : List(U8), List(Lex.Token) -> List(Scan.Ref)
refs_of = |src, tokens|
	tokens.keep_if(|t| t.kind == Ref).map(
		|t| {
			path = src.sublist({ start: t.at + 1, len: t.len - 1 })
			{ at: t.at, len: t.len, path: path.split_on('.').map(Str.from_utf8_lossy) }
		},
	)

## The most `_` at the end of a name of the form `n1`, `$n1` or `$p1`, and one more. 0 with no such name.
locals_of : List(U8), List(Lex.Token) -> U64
locals_of = |src, tokens| {
	var $most = 0
	var $i = 0
	while $i < tokens.len() {
		t = token(tokens, $i)
		$i = $i + 1
		start = if (t.kind == Var) t.at + 1 else t.at
		b = byte(src, start)
		if (b == 'n' or (b == 'p' and t.kind == Var)) and (t.kind == Var or t.kind == Word) and is_digit(byte(src, start + 1)) {
			$most = max($most, bars(src, start + 1, t.at + t.len))
		}
	}
	$most
}

max : U64, U64 -> U64
max = |a, b| if (a > b) a else b

## For the end of a name from `from` to `end`: digits, then `_`. The number of `_` and one more, or 0
## for another form.
bars : List(U8), U64, U64 -> U64
bars = |src, from, end| {
	var $i = from
	while $i < end and is_digit(byte(src, $i)) {
		$i = $i + 1
	}
	digits_end = $i
	while $i < end and byte(src, $i) == '_' {
		$i = $i + 1
	}
	if ($i == end) $i - digits_end + 1 else 0
}

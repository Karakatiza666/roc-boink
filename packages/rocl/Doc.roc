import Lex
import Scan

## A `.rocl` file as its reader sees it: each byte of the text belongs to one item, and the
## indentation gives the owners. A file with errors has all its items too.
##
##     doc = Doc.read(text)
##     Doc.errors(doc)
##     typed = Doc.change(doc, { at: 120, remove: 0, insert: "x" })
##
## `change` reads only the items around the change again.
Doc :: { src : List(U8), items : List(Item), names : Dict(Str, U64), lenses : List(Lens), unit : Unit, locals : U64 }.{

	## An item, a definition or another line, in the order of the file.
	##
	## | Field | Meaning |
	## |---|---|
	## | `piece` | Its kind, name and parts. The offsets in it count from `at` |
	## | `at` | The byte offset of the piece, which starts with the blank lines and comments before the item |
	## | `line` | The line of its first character of code, from 1 |
	## | `depth` | The number of owners around it |
	## | `owner` | The item, definition or `for` that owns it |
	## | `next` | The first item after it and all that it owns. So `i + 1` to `next` is what item `i` owns, directly or not |
	## | `loop` | The innermost `for` around it |
	## | `is_left_out` | It has an error, or its owner has one, and `Lower` leaves it out |
	## | `faults` | Its errors. Their offsets count from `at` |
	Item : {
		piece : Scan.Piece,
		at : U64,
		line : U64,
		depth : U64,
		owner : [Top, Owner(U64)],
		next : U64,
		loop : [Once, Loop(U64)],
		is_left_out : Bool,
		faults : List(Lex.Fault),
	}

	## One level of indentation: a tab, or this number of spaces.
	Unit : [Tab, Spaces(U64)]

	## A path of the state that the file uses, as `["arm", "luff"]`, the name of its lens, and the
	## first place that uses it.
	Lens : { name : Str, path : List(Str), at : U64 }

	## An error. `line` and `col` count from 1, `col` and `len` in bytes.
	Error : { line : U32, col : U32, len : U32, title : Str, text : Str }

	read : Str -> Doc
	read = |file| {
		src = file.to_utf8()
		build(src, pieces_from(src, 0, []))
	}

	## The text, byte for byte.
	text : Doc -> Str
	text = |doc| Str.from_utf8_lossy(doc.src)

	bytes : Doc -> List(U8)
	bytes = |doc| doc.src

	items : Doc -> List(Item)
	items = |doc| doc.items

	## The items that have a name, by their names.
	names : Doc -> Dict(Str, U64)
	names = |doc| doc.names

	## The same names in the order of their bytes.
	sorted_names : Doc -> List(Str)
	sorted_names = |doc| sorted(doc.names.keys())

	lenses : Doc -> List(Lens)
	lenses = |doc| doc.lenses

	## The name of the lens on a path of the state.
	lens_name : List(Str) -> Str
	lens_name = |path| "at_${Str.join_with(path, "_")}"

	unit : Doc -> Unit
	unit = |doc| doc.unit

	## The number of `_` at the end of each generated local name.
	locals : Doc -> U64
	locals = |doc| doc.locals

	## All errors of the file, by their places.
	errors : Doc -> List(Error)
	errors = |doc| {
		var $out = []
		for item in doc.items {
			if !item.faults.is_empty() {
				in_order = item.faults.sort_with(|a, b| if (a.at < b.at) Before else if (a.at == b.at) Same else After)
				for f in in_order {
					$out = $out.append(error_at(doc.src, item, f))
				}
			}
		}
		$out
	}

	## The document after an edit: at the byte offset `at`, `remove` bytes go away and `insert` comes
	## in. Both ends of the edit are between two characters.
	change : Doc, { at : U64, remove : U64, insert : Str } -> Doc
	change = |doc, edit| {
		size = doc.src.len()
		at = min(edit.at, size)
		removed_end = at + min(edit.remove, size - at)
		insert = edit.insert.to_utf8()
		src = doc.src.take_first(at).concat(insert).concat(doc.src.drop_first(removed_end))
		first = first_to_read(doc.items, at)
		kept = doc.items.take_first(first).map(|i| i.piece)
		start = (doc.items.get(first) ?? no_item).at
		build(src, read_again(src, start, kept, doc.items, first, { new_end: at + insert.len(), old_end: removed_end }))
	}
}

no_item : Doc.Item
no_item = { piece: Scan.piece(['\n']), at: 0, line: 1, depth: 0, owner: Top, next: 0, loop: Once, is_left_out: True, faults: [] }

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

pieces_from : List(U8), U64, List(Scan.Piece) -> List(Scan.Piece)
pieces_from = |src, start, pieces| {
	var $pieces = pieces
	var $at = start
	while $at < src.len() {
		p = Scan.piece(src.drop_first($at))
		$pieces = $pieces.append(p)
		$at = $at + p.size
	}
	$pieces
}

## The first piece that an edit at `at` can change. The end of a piece depends on the next line of
## code, so it is the piece before the one that has the byte before `at`.
first_to_read : List(Doc.Item), U64 -> U64
first_to_read = |list, at| {
	var $low = 0
	var $high = list.len()
	while $low < $high {
		middle = ($low + $high) // 2
		if (list.get(middle) ?? no_item).at < at {
			$low = middle + 1
		} else {
			$high = middle
		}
	}
	$low.minus_saturated(2)
}

## Reads pieces from `start` on until one starts where an old piece behind the edit starts. From
## there on the text is the same, so the old pieces are right.
read_again : List(U8), U64, List(Scan.Piece), List(Doc.Item), U64, { new_end : U64, old_end : U64 } -> List(Scan.Piece)
read_again = |src, start, kept, old, first, ends| {
	var $pieces = kept
	var $at = start
	var $old = first
	var $is_same = False
	while $at < src.len() and !$is_same {
		if $at >= ends.new_end {
			old_at = $at - ends.new_end + ends.old_end
			while $old < old.len() and (old.get($old) ?? no_item).at < old_at {
				$old = $old + 1
			}
			$is_same = $old < old.len() and (old.get($old) ?? no_item).at == old_at
		}
		if !$is_same {
			p = Scan.piece(src.drop_first($at))
			$pieces = $pieces.append(p)
			$at = $at + p.size
		}
	}
	if ($is_same) $pieces.concat(old.drop_first($old).map(|i| i.piece)) else $pieces
}

## The unit that the most steps to a deeper line have. For a correct file it is the indentation of
## the first indented line. A vote keeps the unit while someone edits this line.
unit_of : List(Scan.Piece) -> Doc.Unit
unit_of = |pieces| {
	var $tabs = 0
	var $spaces = 0
	var $before = 0
	var $steps = List.repeat(0, max_unit + 1)
	for p in pieces {
		if p.kind != Rest {
			if p.tabs > 0 {
				$tabs = $tabs + 1
			} else if p.spaces > 0 {
				$spaces = $spaces + 1
				step = p.spaces.minus_saturated($before)
				if step > 0 and step <= max_unit {
					$steps = $steps.update(step, |n| n + 1) ?? []
				}
			}
			$before = p.spaces
		}
	}
	if $tabs >= $spaces {
		Tab
	} else {
		var $best = 0
		var $i = 1
		while $i <= max_unit {
			if ($steps.get($i) ?? 0) >= ($steps.get($best) ?? 0) and $steps.get($i) != Ok(0) {
				$best = $i
			}
			$i = $i + 1
		}
		Spaces(if ($best == 0) 4 else $best)
	}
}

max_unit : U64
max_unit = 16

## The indentation in columns.
columns : Doc.Unit, Scan.Piece -> U64
columns = |unit, p|
	match unit {
		Tab => Scan.width(p)
		Spaces(n) => p.tabs * n + p.spaces
	}

## An item around the current one, while `build` goes through the file.
Around : { index : U64, width : U64, kind : Scan.Kind, is_left_out : Bool, loop : [Once, Loop(U64)] }

build : List(U8), List(Scan.Piece) -> Doc
build = |src, pieces| {
	unit = unit_of(pieces)
	has_state = pieces.any(|p| p.kind == State)
	names = names_of(pieces)
	top_names = pieces.fold(Dict.empty(), |d, p| if (p.kind == Define) d.insert(p.name, {}) else d)
	var $items = List.with_capacity(pieces.len())
	var $around = []
	var $at = 0
	var $line = 1
	var $states = 0
	var $locals = 0
	var $i = 0
	while $i < pieces.len() {
		p = pieces.get($i) ?? no_item.piece
		width = columns(unit, p)
		(around, before) = leave($around, width, NoSibling)
		owner = if (p.kind == Rest) Err(ListWasEmpty) else around.last()
		$states = if (p.kind == State) $states + 1 else $states
		form = form_fault(p, width, unit, owner, before, $states)
		name = name_fault(p, $i, names, top_names)
		faults = p.faults.append_if_ok(form.fault).append_if_ok(name)
		loop =
			match owner {
				Ok(o) => if (o.kind == For) Loop(o.index) else o.loop
				Err(_) => Once
			}
		is_left_out = !p.faults.is_empty() or form.is_left_out or name.is_ok()
		item = {
			piece: p,
			at: $at,
			line: $line + p.head_line,
			depth: around.len(),
			owner: match owner {
				Ok(o) => Owner(o.index)
				Err(_) => Top
			},
			next: pieces.len(),
			loop,
			is_left_out,
			faults,
		}
		$items = $items.append(item)
		$around = around.append({ index: $i, width, kind: p.kind, is_left_out, loop })
		$locals = max($locals, max(p.locals, top_local(p)))
		$at = $at + p.size
		$line = $line + p.lines
		$i = $i + 1
	}
	refer({ src, items: $items, names, lenses: [], unit, locals: $locals }, has_state, top_names)
}

max : U64, U64 -> U64
max = |a, b| if (a > b) a else b

## A definition of the file with the name of a parameter of a generated lens (`a`, `b`, `c`, `f`, `s0`)
## makes the generated names longer, as `Scan.Piece.locals` does.
top_local : Scan.Piece -> U64
top_local = |p|
	if p.kind == Define {
		bare = without_bars(p.name.to_utf8())
		is_local =
			match bare {
				['a'] | ['b'] | ['c'] | ['f'] => True
				['s', .. as digits] => !digits.is_empty() and digits.all(|b| b >= '0' and b <= '9')
				_ => False
			}
		if (is_local) p.name.count_utf8_bytes() - bare.len() + 1 else 0
	} else {
		0
	}

without_bars : List(U8) -> List(U8)
without_bars = |name|
	match name {
		[.. as before, '_'] => without_bars(before)
		_ => name
	}

names_of : List(Scan.Piece) -> Dict(Str, U64)
names_of = |pieces| {
	var $names = Dict.empty()
	var $i = 0
	for p in pieces {
		if p.kind == Item and p.name != "" and !$names.contains(p.name) {
			$names = $names.insert(p.name, $i)
		}
		$i = $i + 1
	}
	$names
}

Sibling : [NoSibling, Sibling(Around)]

## The owners of a line of this width, and the line above it with the same owner and the same width.
leave : List(Around), U64, Sibling -> (List(Around), Sibling)
leave = |around, width, before|
	match around.last() {
		Ok(a) if a.width >= width => leave(around.drop_last(1), width, if (a.width == width) Sibling(a) else NoSibling)
		_ => (around, before)
	}

## An error of the indentation or of the place of a line. Only the first line below a wrong owner
## has the error, because the lines after it have the same cause.
form_fault : Scan.Piece, U64, Doc.Unit, Try(Around, _e), Sibling, U64 -> { fault : Try(Lex.Fault, [NoFault]), is_left_out : Bool }
form_fault = |p, width, unit, owner, before, states| {
	fault = |title, text| Ok({ at: p.head, len: 1, title, text })
	good = { fault: Err(NoFault), is_left_out: False }
	if p.kind == Rest or width == 0 {
		if (p.kind == State and states > 1) { fault: fault("SECOND `state`", "The file has a line `state` above. A file has one state."), is_left_out: True } else good
	} else {
		match owner {
			Err(_) => { fault: if (before == NoSibling) fault("NO OWNER", "No definition is above this line. Items stand below a definition at column 0, such as `yard = ...`.") else Err(NoFault), is_left_out: True }
			Ok(o) =>
				if !may_own(o.kind) {
					{ fault: if (before == NoSibling) fault("OWNER WITHOUT ITEMS", owner_text(o.kind)) else Err(NoFault), is_left_out: True }
				} else {
					has_if =
						match before {
							Sibling(b) => (b.kind == If or b.kind == ElseIf)
							NoSibling => False
						}
					after_left_out =
						match before {
							Sibling(b) => b.is_left_out
							NoSibling => False
						}
					is_else = p.kind == Else or p.kind == ElseIf
					indented = indent_fault(p, width, unit, o, before)
					if is_else and !has_if {
						{ fault: fault("`else` WITHOUT `if`", "Directly above an `else`, at the same indentation, stands an `if` with its items."), is_left_out: True }
					} else {
						{ fault: indented, is_left_out: o.is_left_out or (is_else and after_left_out) }
					}
				}
		}
	}
}

may_own : Scan.Kind -> Bool
may_own = |kind|
	match kind {
		Define | Item | For | If | ElseIf | Else | Unknown => True
		_ => False
	}

owner_text : Scan.Kind -> Str
owner_text = |kind| {
	what =
		match kind {
			Let => "a `let`"
			Import => "an import"
			State => "the line `state`"
			Expect => "an `expect`"
			_ => "a type"
		}
	"The line above is ${what}, which owns no items. Indent this line as deep as its owner needs it, or add the missing owner."
}

## An error of the indentation. The item keeps the owner that the reader found, so only this line is
## marked.
indent_fault : Scan.Piece, U64, Doc.Unit, Around, Sibling -> Try(Lex.Fault, [NoFault])
indent_fault = |p, width, unit, owner, before| {
	fault = |title, text| Ok({ at: p.head, len: 1, title, text })
	(step, level) =
		match unit {
			Tab => (Scan.width({ tabs: 1, spaces: 0 }), "one tab")
			Spaces(1) => (1, "1 space")
			Spaces(n) => (n, "${n.to_str()} spaces")
		}
	is_mixed =
		match unit {
			Tab => p.spaces > 0
			Spaces(_) => p.tabs > 0
		}
	if is_mixed {
		match unit {
			Tab => fault("SPACES IN THE INDENTATION", "The other lines of this file are indented with tabs. Use tabs here too.")
			Spaces(_) => fault("TAB IN THE INDENTATION", "The other lines of this file are indented with spaces. Use spaces here too.")
		}
	} else if width % step != 0 {
		fault("INDENTATION", "A level of this file is ${level}. This line has ${p.spaces.to_str()} spaces, which is no whole number of levels.")
	} else if width > owner.width + step and before == NoSibling {
		fault("INDENTATION", "This line is more than one level deeper than the line that owns it. A level of this file is ${level}.")
	} else {
		Err(NoFault)
	}
}

name_fault : Scan.Piece, U64, Dict(Str, U64), Dict(Str, {}) -> Try(Lex.Fault, [NoFault])
name_fault = |p, index, names, top_names| {
	fault = |title, text| Ok({ at: p.name_at, len: p.name.count_utf8_bytes(), title, text })
	if p.kind == Define and p.name == "names" {
		fault("RESERVED NAME", "The generated module has a definition `names` with the names of all items. Choose another name.")
	} else if p.own_names and !names.is_empty() {
		Ok({ at: p.expr, len: 1, title: "RESERVED NAME", text: "`names` stands for the names of all items of the file. Choose another name for this value." })
	} else if p.kind != Item or p.name == "" {
		Err(NoFault)
	} else if top_names.contains(p.name) {
		fault("NAME USED TWICE", "A definition at column 0 has the name `${p.name}` too. Choose another name for this item.")
	} else if names.get(p.name) != Ok(index) {
		fault("NAME USED TWICE", "Another item above has the name `${p.name}` too. Choose another name.")
	} else {
		Err(NoFault)
	}
}

## The second pass: the end of each item, and the names behind `&`.
refer : Doc, Bool, Dict(Str, {}) -> Doc
refer = |doc, has_state, top_names| {
	nexts = nexts_of(doc.items)
	lenses = if (has_state) lenses_of(doc) else []
	lens_names = lenses.fold(Dict.empty(), |d, l| if (d.contains(l.name)) d else d.insert(l.name, l.path))
	items = doc.items.map_with_index(
		|item, i| {
			p = item.piece
			wrong = p.refs.map(|r| ref_fault(doc, item, r, has_state, top_names, lens_names)).keep_oks(|t| t)
			taken =
				if p.kind == Define and lens_names.contains(p.name) {
					[{ at: p.name_at, len: p.name.count_utf8_bytes(), title: "RESERVED NAME", text: "The generated lens for a path behind `&` has the name `${p.name}` too. Choose another name for this definition." }]
				} else {
					[]
				}
			next = nexts.get(i) ?? i
			if wrong.is_empty() and taken.is_empty() {
				{ ..item, next }
			} else {
				{ ..item, next, is_left_out: True, faults: item.faults.concat(wrong).concat(taken) }
			}
		},
	)
	{ ..doc, items: pass_down(items), lenses }
}

## What an item owns is left out with it, and an `else` with its `if`.
pass_down : List(Doc.Item) -> List(Doc.Item)
pass_down = |items| {
	var $left_out = List.with_capacity(items.len())
	var $out = List.with_capacity(items.len())
	var $i = 0
	while $i < items.len() {
		item = items.get($i) ?? no_item
		owner =
			match item.owner {
				Owner(o) => $left_out.get(o) ?? False
				Top => False
			}
		is_left_out = item.is_left_out or owner
		$left_out = $left_out.append(is_left_out)
		$out = $out.append({ ..item, is_left_out })
		$i = $i + 1
	}
	$out
}

nexts_of : List(Doc.Item) -> List(U64)
nexts_of = |items| {
	count = items.len()
	var $nexts = List.repeat(count, count)
	var $open = []
	var $i = 0
	while $i < count {
		depth = (items.get($i) ?? no_item).depth
		while $open.len() > depth {
			$nexts = $nexts.set($open.last() ?? 0, $i) ?? []
			$open = $open.drop_last(1)
		}
		$open = $open.append($i)
		$i = $i + 1
	}
	$nexts
}

## The paths of the state, each once, in the order of the file.
lenses_of : Doc -> List(Doc.Lens)
lenses_of = |doc| {
	var $seen = Dict.empty()
	var $out = []
	for item in doc.items {
		for r in item.piece.refs {
			head = r.path.first() ?? ""
			path = Str.join_with(r.path, ".")
			if !doc.names.contains(head) and !$seen.contains(path) {
				$seen = $seen.insert(path, {})
				$out = $out.append({ name: Doc.lens_name(r.path), path: r.path, at: item.at + r.at })
			}
		}
	}
	$out
}

ref_fault : Doc, Doc.Item, Scan.Ref, Bool, Dict(Str, {}), Dict(Str, List(Str)) -> Try(Lex.Fault, [NoFault])
ref_fault = |doc, item, r, has_state, top_names, lens_names| {
	fault = |title, text| Ok({ at: r.at, len: r.len, title, text })
	head = r.path.first() ?? ""
	match doc.names.get(head) {
		Ok(target) => {
			loop = (doc.items.get(target) ?? no_item).loop
			if is_in_loop(doc.items, item.loop, loop) {
				Err(NoFault)
			} else {
				fault("NAME OF A LOOP", "`${head}` is an item of a `for`, and there is one for each turn. Outside of this `for` write its number: `names.${head}.nth(0)`.")
			}
		}
		Err(_) =>
			if has_state {
				name = Doc.lens_name(r.path)
				if (lens_names.get(name) ?? r.path) == r.path {
					Err(NoFault)
				} else {
					fault("TWO PATHS WITH ONE NAME", "Another path of this file gives the same name for its generated lens, `${name}`. Rename a field of the state.")
				}
			} else if top_names.contains(head) {
				fault("NO ITEM", "`${head}` is a definition at column 0 and not an item. An `&` stands before the name of an item.")
			} else {
				fault("UNKNOWN NAME", "No item has the name `${head}`.${known(doc.names)}")
			}
	}
}

## Whether something in the loop `inner` is also in the loop `outer`, so that it sees the same turn.
is_in_loop : List(Doc.Item), [Once, Loop(U64)], [Once, Loop(U64)] -> Bool
is_in_loop = |items, inner, outer|
	if inner == outer or outer == Once {
		True
	} else {
		match inner {
			Once => False
			Loop(i) => is_in_loop(items, (items.get(i) ?? no_item).loop, outer)
		}
	}

known : Dict(Str, U64) -> Str
known = |names| {
	list = sorted(names.keys())
	if list.is_empty() {
		" No item of this file has a name yet. A path of the state needs the line `state State` at column 0."
	} else if list.len() <= 10 {
		" The names are ${Str.join_with(list, ", ")}."
	} else {
		" Some names are ${Str.join_with(list.take_first(10), ", ")}."
	}
}

sorted : List(Str) -> List(Str)
sorted = |list| list.map(Str.to_utf8).sort_with(byte_order).map(Str.from_utf8_lossy)

byte_order : List(U8), List(U8) -> [Before, Same, After]
byte_order = |a, b|
	match (a, b) {
		([], []) => Same
		([], _) => Before
		(_, []) => After
		([x, .. as more_a], [y, .. as more_b]) => if (x < y) Before else if (x > y) After else byte_order(more_a, more_b)
	}

error_at : List(U8), Doc.Item, Lex.Fault -> Doc.Error
error_at = |src, item, f| {
	at = item.at + f.at
	first_line = item.line - item.piece.head_line
	place = place_from(src, item.at, first_line, at)
	{ line: place.line.to_u32_wrap(), col: place.col.to_u32_wrap(), len: f.len.to_u32_wrap(), title: f.title, text: f.text }
}

## The line and the column of the offset `at`, from the start `from` of the line number `line`.
place_from : List(U8), U64, U64, U64 -> { line : U64, col : U64 }
place_from = |src, from, line, at| {
	var $i = from
	var $line = line
	var $start = from
	while $i < at {
		if src.get($i) == Ok('\n') {
			$line = $line + 1
			$start = $i + 1
		}
		$i = $i + 1
	}
	{ line: $line, col: at - $start + 1 }
}

import Doc
import Lex
import Scan
import Words

## The Roc module of a `.rocl` file, and the way back from a place in the module to the file.
##
## Items with an error are left out, with all that they own. So the rest of a file with errors
## still gives a module.
Lower :: [].{

	## `module` is the name of the file without `.rocl`. `ref` is the module of the type `Ref` that
	## the names of items have, such as `scene.Ref`.
	Options : { module : Str, ref : Str }

	## A piece of a line that is the same in both texts. Lines and columns count from 1, columns and
	## `len` in bytes. These are the runs of `BoinkPlugin`.
	Run : { out_line : U32, out_col : U32, src_line : U32, src_col : U32, len : U32 }

	## A place in generated text, and the place in the file that it comes from.
	Anchor : { out_line : U32, out_col : U32, src_line : U32, src_col : U32 }

	## `errors`: those of `Doc.errors`, and names of the file that the module needs itself.
	Output : { text : Str, runs : List(Run), anchors : List(Anchor), errors : List(Doc.Error) }

	module : Doc, Options -> Output
	module = |doc, options| {
		alias = ref_alias(doc, options.ref)
		w = work_of(doc, options, alias)
		parts = file(w, options, alias.is_ok())
		made = write(w.src, parts)
		{ text: made.text, runs: made.runs, anchors: made.anchors, errors: Doc.errors(doc).concat(name_errors(w, options)) }
	}

	## A piece of a module that has only some items of a level. The pieces in their order, with a line end after each,
	## are the module.
	##
	## | `kind` | The piece |
	## | --- | --- |
	## | `Always` | each module has it |
	## | `Part` | a definition, a `let` or the record `names`. A module without it is right when no item needs it |
	## | `Item` | an item at the top of the level with all that it owns, a `for`, or an `if` with its `else` |
	##
	## `needs`: the numbers of the parts that the item uses, also through others. `line` and `end`: the lines of
	## an item in the file, up to before `end`. The text has no line number of the item: it counts from the
	## variable `line_name`, so an item that only moved has the same text. A record `names` that no piece
	## reads is `""`.
	Piece : { kind : [Always, Part, Item], text : Str, needs : List(U64), line : U64, end : U64 }

	## The pieces for the level whose rows the constant `built` has. `level`: the name of the level.
	Pieces : { level : Str, line_name : Str, pieces : List(Piece) }

	## For a tool that compiles only the changed items. `Whole`: the file needs all of its items at once,
	## because `built` is more than `level.build()`, or an item uses the level itself.
	##
	## A part that `needs` lacks is an error of the compiler and never another value, because the module of the item
	## does not have it.
	pieces : Doc, Options, Str -> Try(Pieces, [Whole])
	pieces = |doc, options, built| level_pieces(work_of(doc, options, ref_alias(doc, options.ref)), options, built)

	## The place in the file of a place in the module: exact inside of a run, else the last anchor
	## before it.
	source : Output, { line : U32, col : U32 } -> Try({ line : U32, col : U32 }, [NoPlace])
	source = |output, at|
		match output.runs.find_first(|r| r.out_line == at.line and r.out_col <= at.col and at.col < r.out_col + r.len) {
			Ok(r) => Ok({ line: r.src_line, col: r.src_col + (at.col - r.out_col) })
			Err(_) =>
				match output.anchors.find_last(|a| a.out_line < at.line or (a.out_line == at.line and a.out_col <= at.col)) {
					Ok(a) => Ok({ line: a.src_line, col: a.src_col })
					Err(_) => Err(NoPlace)
				}
		}
}

## What all functions below read. `bars`: the end of each generated local name. `ref`: the name of
## the type `Ref` in this file. `counters`: for each `for` whose turns need a number, its number in the
## definition, else 0. `has_items`: whether the definition that is written now owns items (`name_of`).
## `is_constant`: whether it has no parameters (`loop`). `lines`: how `own` writes the line of an item, `From` with
## the variable that has the line `at`.
Work : { doc : Doc, src : List(U8), items : List(Doc.Item), names : Dict(Str, U64), counters : List(U64), bars : Str, ref : Str, has_items : Bool, is_constant : Bool, lines : [Fixed, From({ name : Str, at : U64 })] }

## A part of the module. `Copy` and `Mark` have byte offsets of the file. A `Mark` gives the
## source of the text after it. `Line` starts a line with this number of tabs.
Part : [Text(Str), Copy(U64, U64), Mark(U64), Line(U64)]

work_of : Doc, Lower.Options, Try(Str, [NotImported]) -> Work
work_of = |doc, options, alias| {
	doc,
	src: Doc.bytes(doc),
	items: Doc.items(doc),
	names: Doc.names(doc),
	counters: counters_of(Doc.items(doc)),
	bars: Str.repeat("_", Doc.locals(doc)),
	ref: alias ?? last_name(options.ref),
	has_items: True,
	is_constant: True,
	lines: Fixed,
}

no_piece : Scan.Piece
no_piece = Scan.piece(['\n'])

no_item : Doc.Item
no_item = { piece: no_piece, at: 0, line: 1, depth: 0, owner: Top, next: 0, loop: Once, is_left_out: True, faults: [] }

item_at : Work, U64 -> Doc.Item
item_at = |w, i| w.items.get(i) ?? no_item

counters_of : List(Doc.Item) -> List(U64)
counters_of = |items| {
	var $is_needed = List.repeat(False, items.len())
	for item in items {
		match item.loop {
			Loop(l) if item.piece.kind == Item and item.piece.name != "" and !item.is_left_out => {
				$is_needed = $is_needed.set(l, True) ?? []
			}
			_ => {}
		}
	}
	var $out = List.with_capacity(items.len())
	var $count = 0
	var $i = 0
	for item in items {
		$count = if (item.depth == 0) 0 else $count
		if $is_needed.get($i) == Ok(True) {
			$count = $count + 1
			$out = $out.append($count)
		} else {
			$out = $out.append(0)
		}
		$i = $i + 1
	}
	$out
}

last_name : Str -> Str
last_name = |path| path.split_on(".").last() ?? path

## The module path of an import and the name that the file has for it.
import_of : Work, Doc.Item -> { path : Str, name : Str }
import_of = |w, item| {
	p = item.piece
	line = Lex.line(w.src.sublist({ start: item.at, len: p.end }), p.head, [])
	words = line.tokens.drop_first(1).map(|t| Str.from_utf8_lossy(w.src.sublist({ start: item.at + t.at, len: t.len })))
	path = Str.join_with(words.keep_until(|t| t == "as" or t == "exposing"), "")
	alias =
		match words.find_first_index(|t| t == "as") {
			Ok(i) => words.get(i + 1) ?? last_name(path)
			Err(_) => last_name(path)
		}
	{ path, name: alias }
}

## The name that the file has for the module `ref`, when it imports it.
ref_alias : Doc, Str -> Try(Str, [NotImported])
ref_alias = |doc, ref| {
	w = { doc, src: Doc.bytes(doc), items: Doc.items(doc), names: Dict.empty(), counters: [], bars: "", ref: "", has_items: False, is_constant: True, lines: Fixed }
	match w.items.keep_if(|i| i.piece.kind == Import and !i.is_left_out).map(|i| import_of(w, i)).find_first(|i| i.path == ref) {
		Ok(found) => Ok(found.name)
		Err(_) => Err(NotImported)
	}
}

## The names at column 0 that the module gives to other things.
name_errors : Work, Lower.Options -> List(Doc.Error)
name_errors = |w, options| {
	needs_ref = !w.names.is_empty()
	w.items.keep_if(|i| i.depth == 0 and !i.is_left_out and (i.piece.kind == Type or i.piece.kind == Import)).map(
		|i| {
			(name, path) =
				if i.piece.kind == Import {
					found = import_of(w, i)
					(found.name, found.path)
				} else {
					(i.piece.name, "")
				}
			error = |text| Ok({ line: i.line.to_u32_wrap(), col: 1, len: (i.piece.end - i.piece.head).to_u32_wrap(), title: "RESERVED NAME", text })
			if name == options.module {
				error("The file is the module `${name}`, so nothing in it can have this name. Choose another name.")
			} else if needs_ref and name == w.ref and path != options.ref {
				error("`${name}` is the type of the names of the items, `${options.ref}`. Choose another name.")
			} else {
				Err(NoError)
			}
		},
	).keep_oks(|e| e)
}

file : Work, Lower.Options, Bool -> List(Part)
file = |w, options, has_ref_import| {
	var $parts = List.with_capacity(w.items.len() * 8 + 64)
	var $i = 0
	while $i < w.items.len() {
		item = item_at(w, $i)
		if item.piece.kind == Import and !item.is_left_out {
			$parts = whole(w, $parts.append(Line(0)), item, 0)
		}
		$i = item.next
	}
	has_names = !w.names.is_empty()
	if has_names and !has_ref_import {
		first = w.names.values().fold(w.items.len(), min)
		$parts = $parts.append(Line(0)).append(Mark(item_at(w, first).at + item_at(w, first).piece.name_at)).append(Text("import ${options.ref}"))
	}
	if !$parts.is_empty() {
		$parts = $parts.append(Line(0))
	}
	$parts = $parts.append(Line(0)).append(Text("${options.module} :: [].{"))
	if has_names {
		$parts = names_record(w, $parts)
	}
	var $is_first = !has_names
	$i = 0
	while $i < w.items.len() {
		item = item_at(w, $i)
		if is_written(w, $i, item) {
			if item.piece.gap and !$is_first {
				$parts = $parts.append(Line(0))
			}
			$parts = if (item.piece.kind == State) lenses(w, $parts, item) else definition(w, $parts, $i, item)
			$is_first = False
		}
		$i = item.next
	}
	$parts.append(Line(0)).append(Text("}")).append(Line(0))
}

## Whether a line at column 0 gives something inside of the module. The type of a definition with
## an error is left out with the definition.
is_written : Work, U64, Doc.Item -> Bool
is_written = |w, i, item| {
	after = item_at(w, i + 1)
	if item.is_left_out {
		False
	} else {
		match item.piece.kind {
			Type | Define | Expect => True
			Annotation => !(after.is_left_out and after.piece.kind == Define and after.piece.name == item.piece.name)
			State => !Doc.lenses(w.doc).is_empty()
			_ => False
		}
	}
}

names_record : Work, List(Part) -> List(Part)
names_record = |w, parts| {
	names = Doc.sorted_names(w.doc)
	name_place = |name| {
		item = item_at(w, w.names.get(name) ?? 0)
		(item.at + item.piece.name_at, name.count_utf8_bytes())
	}
	var $parts = parts.append(Line(1)).append(Text("names : { "))
	var $comma = ""
	for name in names {
		(at, len) = name_place(name)
		$parts = $parts.append(Text($comma)).append(Copy(at, len)).append(Text(" : ${w.ref}"))
		$comma = ", "
	}
	$parts = $parts.append(Text(" }")).append(Line(1)).append(Text("names = { "))
	$comma = ""
	for name in names {
		(at, _) = name_place(name)
		$parts = $parts.append(Text($comma)).append(Mark(at)).append(Text("${name}: ${w.ref}.of(\"${name}\")"))
		$comma = ", "
	}
	$parts.append(Text(" }"))
}

## A line at column 0 with no items, as it is.
whole : Work, List(Part), Doc.Item, U64 -> List(Part)
whole = |w, parts, item, tabs| copy({ ..w, has_items: False }, parts.append(Mark(item.at + item.piece.head)), item, item.piece.head, item.piece.end, tabs)

definition : Work, List(Part), U64, Doc.Item -> List(Part)
definition = |w, parts, i, item| {
	p = item.piece
	start = parts.append(Line(1))
	if has_owned(w, i, item) {
		head = copy(w, start.append(Mark(item.at + p.head)), item, p.head, p.body, 1)
		block({ ..w, is_constant: p.body == p.expr }, head, i, item, 1, 1, False)
	} else {
		whole(w, start, item, 1)
	}
}

## Whether the item owns something that is not left out.
has_owned : Work, U64, Doc.Item -> Bool
has_owned = |w, i, item| {
	var $at = i + 1
	while $at < item.next and item_at(w, $at).is_left_out {
		$at = item_at(w, $at).next
	}
	$at < item.next
}

## `{ var $p1 = .., what the item owns, $p1 }`. `tabs`: the indentation of the line with the `{`.
block : Work, List(Part), U64, Doc.Item, U64, U64, Bool -> List(Part)
block = |w, parts, i, item, tabs, level, is_item| {
	mark = Mark(item.at + item.piece.head)
	value = local(w, "$p", level)
	open = parts.append(Text("{")).append(Line(tabs + 1)).append(mark).append(Text("var ${value} = "))
	first = if (is_item) expression(w, open, item, tabs + 1) else copy(w, open, item, item.piece.body, item.piece.end, tabs + 1)
	owned(w, first, i + 1, item.next, tabs + 1, level).append(Line(tabs + 1)).append(mark).append(Text(value)).append(Line(tabs)).append(mark).append(Text("}"))
}

local : Work, Str, U64 -> Str
local = |w, name, number| "${name}${number.to_str()}${w.bars}"

## The items from `from` to `end` that belong to the value `$p` of this level.
owned : Work, List(Part), U64, U64, U64, U64 -> List(Part)
owned = |w, parts, from, end, tabs, level| {
	var $parts = parts
	var $i = from
	while $i < end {
		item = item_at(w, $i)
		if !item.is_left_out {
			$parts =
				match item.piece.kind {
					Item => own(w, $parts, $i, item, tabs, level)
					Let => copy(w, $parts.append(Line(tabs)).append(Mark(item.at + item.piece.head)), item, item.piece.expr, item.piece.end, tabs)
					For => loop(w, $parts, $i, item, tabs, level)
					If | ElseIf | Else => branch(w, $parts, $i, item, tabs, level)
					_ => $parts
				}
		}
		$i = item.next
	}
	$parts
}

own : Work, List(Part), U64, Doc.Item, U64, U64 -> List(Part)
own = |w, parts, i, item, tabs, level| {
	value = local(w, "$p", level)
	open = parts.append(Line(tabs)).append(Mark(item.at + item.piece.head)).append(Text("${value} = ${value}.own(${line_of(w, item)}, "))
	inside = if (has_owned(w, i, item)) block(w, open, i, item, tabs, level + 1, True) else expression(w, open, item, tabs)
	inside.append(Text(")"))
}

line_of : Work, Doc.Item -> Str
line_of = |w, item|
	match w.lines {
		Fixed => item.line.to_str()
		From({ name, at }) => if (item.line == at) name else "${name} + ${(item.line - at).to_str()}"
	}

## The expression of an item, with its name.
expression : Work, List(Part), Doc.Item, U64 -> List(Part)
expression = |w, parts, item, tabs| {
	p = item.piece
	if p.name == "" {
		copy(w, parts, item, p.expr, p.end, tabs)
	} else {
		value =
			if p.loose {
				copy(w, parts.append(Text("(")), item, p.expr, p.end, tabs).append(Text(")"))
			} else {
				copy(w, parts, item, p.expr, p.end, tabs)
			}
		lined = if (p.chain) value.append(Line(tabs + 1)) else value
		at = item.at + p.name_at
		name_of(w, lined.append(Mark(at)).append(Text(".named(")), at, p.name).append(Text("${turn(w, item.loop)})"))
	}
}

## The name of an item. `at`: where the file has it.
##
## A read of a record with N fields costs the compiler time and memory for all N, so N items that read their
## names from `names` cost N x N. A definition with no items can be a function that the game calls in each
## frame. It reads the constant, because `Ref.of` allocates.
name_of : Work, List(Part), U64, Str -> List(Part)
name_of = |w, parts, at, name| {
	copied = Copy(at, name.count_utf8_bytes())
	if (w.has_items) parts.append(Text("${w.ref}.of(\"")).append(copied).append(Text("\")")) else parts.append(Text("names.")).append(copied)
}

## `.nth(n1)` for an item of a `for`.
turn : Work, [Once, Loop(U64)] -> Str
turn = |w, loop_|
	match loop_ {
		Once => ""
		Loop(l) => ".nth(${local(w, "n", w.counters.get(l) ?? 0)})"
	}

## A `for`. In a constant, each outermost one is in a function that gets the value and gives it back:
## `$p1 = (|p2| { var $p2 = p2, the loop, $p2 })($p1)`.
##
## The compiler evaluates a constant, and N loops that change one variable of it cost it N x N. The
## function gets the line of `lines` as a parameter, because it must not read a variable from outside.
loop : Work, List(Part), U64, Doc.Item, U64, U64 -> List(Part)
loop = |w, parts, i, item, tabs, level| {
	if item.loop == Once and w.is_constant {
		mark = Mark(item.at + item.piece.head)
		(outer, inner, given) = (local(w, "$p", level), local(w, "$p", level + 1), local(w, "p", level + 1))
		line = local(w, "l", 1)
		(params, args, lines) =
			match w.lines {
				Fixed => (given, outer, Fixed)
				From({ name, at }) => ("${given}, ${line}", "${outer}, ${name}", From({ name: line, at }))
			}
		open = parts.append(Line(tabs)).append(mark).append(Text("${outer} = (|${params}| {")).append(Line(tabs + 1)).append(Text("var ${inner} = ${given}"))
		turns({ ..w, lines }, open, i, item, tabs + 1, level + 1).append(Line(tabs + 1)).append(mark).append(Text(inner)).append(Line(tabs)).append(mark).append(Text("})(${args})"))
	} else {
		turns(w, parts, i, item, tabs, level)
	}
}

## The `for` itself. The counters of all turns are in front of the outermost `for`, so that an inner `for`
## goes on to count in the next turn of the outer one.
turns : Work, List(Part), U64, Doc.Item, U64, U64 -> List(Part)
turns = |w, parts, i, item, tabs, level| {
	mark = Mark(item.at + item.piece.head)
	var $parts = parts
	if item.loop == Once {
		var $at = i
		while $at < item.next {
			number = w.counters.get($at) ?? 0
			if number > 0 {
				$parts = $parts.append(Line(tabs)).append(mark).append(Text("var ${local(w, "$n", number)} = 0.U64"))
			}
			$at = $at + 1
		}
	}
	head = copy(w, $parts.append(Line(tabs)).append(mark).append(Text("for ")), item, item.piece.expr, item.piece.end, tabs).append(Text(" {"))
	number = w.counters.get(i) ?? 0
	counted =
		if number > 0 {
			n = local(w, "n", number)
			all = local(w, "$n", number)
			head.append(Line(tabs + 1)).append(Text("${n} = ${all}")).append(Line(tabs + 1)).append(Text("${all} = ${n} + 1"))
		} else {
			head
		}
	owned(w, counted, i + 1, item.next, tabs + 1, level).append(Line(tabs)).append(Text("}"))
}

## An `if`, an `else if` or an `else`. Only the last one of the chain has a closing `}`, because an
## `else` starts with the `}` of the line before it.
branch : Work, List(Part), U64, Doc.Item, U64, U64 -> List(Part)
branch = |w, parts, i, item, tabs, level| {
	mark = Mark(item.at + item.piece.head)
	line = parts.append(Line(tabs)).append(mark)
	open =
		match item.piece.kind {
			If => copy(w, line.append(Text("if ")), item, item.piece.expr, item.piece.end, tabs).append(Text(" {"))
			ElseIf => copy(w, line.append(Text("} else if ")), item, item.piece.expr, item.piece.end, tabs).append(Text(" {"))
			_ => line.append(Text("} else {"))
		}
	inside = owned(w, open, i + 1, item.next, tabs + 1, level)
	after = item_at(w, item.next)
	goes_on = (after.piece.kind == ElseIf or after.piece.kind == Else) and after.owner == item.owner and !after.is_left_out
	if (goes_on) inside else inside.append(Line(tabs)).append(Text("}"))
}

## The text of the piece from `from` to `end`, with its lines indented for `tabs` and each `&`
## replaced.
copy : Work, List(Part), Doc.Item, U64, U64, U64 -> List(Part)
copy = |w, parts, item, from, end, tabs| {
	p = item.piece
	if p.rows.is_empty() {
		segment(w, parts, item, from, end)
	} else {
		unit =
			match Doc.unit(w.doc) {
				Tab => Scan.width({ tabs: 1, spaces: 0 })
				Spaces(n) => n
			}
		first_end = Lex.line_end(w.src, item.at + from).end - item.at
		var $parts = segment(w, parts, item, from, min(end, first_end))
		for row in p.rows {
			if row.at > from and row.at < end {
				if row.at == row.end {
					$parts = $parts.append(Line(0))
				} else {
					spaces = Str.repeat(" ", row.extra % unit)
					line = $parts.append(Line(tabs + row.tabs + row.extra // unit)).append(Text(spaces))
					$parts = segment(w, line, item, row.at, min(end, row.end))
				}
			}
		}
		$parts
	}
}

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

segment : Work, List(Part), Doc.Item, U64, U64 -> List(Part)
segment = |w, parts, item, from, end| {
	var $parts = parts
	var $at = from
	for r in item.piece.refs {
		if r.at >= from and r.at < end {
			$parts = reference(w, $parts.append(Copy(item.at + $at, r.at - $at)), item.at + r.at, r)
			$at = r.at + r.len
		}
	}
	$parts.append(Copy(item.at + $at, end - $at))
}

## `&home.lamp`: the name of an item, or the lens on a path of the state. `at`: its byte offset.
reference : Work, List(Part), U64, Scan.Ref -> List(Part)
reference = |w, parts, at, r| {
	head = r.path.first() ?? ""
	marked = parts.append(Mark(at))
	match w.names.get(head) {
		Err(_) => marked.append(Text(Doc.lens_name(r.path)))
		Ok(target) => {
			size = head.count_utf8_bytes()
			var $parts = name_of(w, marked, at + 1, head).append(Text(turn(w, item_at(w, target).loop)))
			var $at = at + 1 + size + 1
			for name in r.path.drop_first(1) {
				$parts = $parts.append(Text(".inner(${w.ref}.of(\"")).append(Copy($at, name.count_utf8_bytes())).append(Text("\"))"))
				$at = $at + name.count_utf8_bytes() + 1
			}
			$parts
		}
	}
}

## One function for each path of the state that the file uses. It has the form of `Game.Lens` of
## rocconstein.
lenses : Work, List(Part), Doc.Item -> List(Part)
lenses = |w, parts, item| {
	type = type_text(w, item)
	var $parts = parts
	var $is_first = True
	for lens in Doc.lenses(w.doc) {
		if !$is_first {
			$parts = $parts.append(Line(0))
		}
		$is_first = False
		$parts = lens_definition(w, $parts, lens, type)
	}
	$parts
}

## The type behind `state` on one line, without comments.
type_text : Work, Doc.Item -> Str
type_text = |w, item| {
	src = w.src.take_first(item.at + item.piece.end)
	var $lines = []
	var $at = item.at + item.piece.expr
	while $at < src.len() {
		line = Lex.line(src, $at, [])
		code = line.tokens.keep_if(|t| t.kind != Comment)
		match (code.first(), code.last()) {
			(Ok(a), Ok(b)) => {
				$lines = $lines.append(Str.from_utf8_lossy(src.sublist({ start: a.at, len: b.at + b.len - a.at })))
			}
			_ => {}
		}
		$at = line.next
	}
	Str.join_with($lines, " ")
}

lens_definition : Work, List(Part), Doc.Lens, Str -> List(Part)
lens_definition = |w, parts, lens, type| {
	b = w.bars
	depth = lens.path.len()
	record = |i| "s${i.to_str()}${b}"
	mark = Mark(lens.at)
	var $parts = parts.append(Line(1)).append(mark).append(Text("${lens.name} : ${type}, b, (_, b -> (_, c)) -> (${type}, c)"))
	$parts = $parts.append(Line(1)).append(mark).append(Text("${lens.name} = |s0${b}, b${b}, f${b}| {"))
	var $at = lens.at + 1
	var $i = 0
	for name in lens.path {
		field = Copy($at, name.count_utf8_bytes())
		$parts = $parts.append(Line(2)).append(mark)
		$parts =
			if $i + 1 < depth {
				$parts.append(Text("${record($i + 1)} = ${record($i)}.")).append(field)
			} else {
				$parts.append(Text("(a${b}, c${b}) = f${b}(${record($i)}.")).append(field).append(Text(", b${b})"))
			}
		$at = $at + name.count_utf8_bytes() + 1
		$i = $i + 1
	}
	updates = lens.path.map_with_index(|name, i| "{ ..${record(i)}, ${name}: ")
	$parts.append(Line(2)).append(mark).append(Text("(${Str.join_with(updates, "")}a${b}${Str.repeat(" }", depth)}, c${b})")).append(Line(1)).append(Text("}"))
}

Made : { text : Str, runs : List(Lower.Run), anchors : List(Lower.Anchor) }

## The parts as text, with the map.
write : List(U8), List(Part) -> Made
write = |src, parts| {
	starts = line_starts(src)
	var $out = List.with_capacity(src.len() * 2)
	var $runs = List.with_capacity(parts.len() // 4)
	var $anchors = List.with_capacity(parts.len() // 4)
	var $line = 1
	var $start = 0
	for part in parts {
		match part {
			Text(text) => {
				$out = $out.concat(text.to_utf8())
			}
			Line(tabs) => {
				if !$out.is_empty() {
					$out = $out.append('\n')
					$line = $line + 1
					$start = $out.len()
				}
				var $n = tabs
				while $n > 0 {
					$out = $out.append('\t')
					$n = $n - 1
				}
			}
			Mark(at) => {
				from = place(starts, at)
				$anchors = $anchors.append({ out_line: $line.to_u32_wrap(), out_col: ($out.len() - $start + 1).to_u32_wrap(), src_line: from.line, src_col: from.col })
			}
			Copy(at, len) =>
				if len > 0 {
					from = place(starts, at)
					$runs = $runs.append({ out_line: $line.to_u32_wrap(), out_col: ($out.len() - $start + 1).to_u32_wrap(), src_line: from.line, src_col: from.col, len: len.to_u32_wrap() })
					$out = $out.append_sublist(src, { start: at, len })
				}
		}
	}
	{ text: Str.from_utf8_lossy($out), runs: $runs, anchors: $anchors }
}

line_starts : List(U8) -> List(U64)
line_starts = |src| {
	var $starts = [0]
	var $i = 0
	for b in src {
		$i = $i + 1
		if b == '\n' {
			$starts = $starts.append($i)
		}
	}
	$starts
}

place : List(U64), U64 -> { line : U32, col : U32 }
place = |starts, at| {
	var $low = 0
	var $high = starts.len()
	while $low < $high {
		middle = ($low + $high) // 2
		if (starts.get(middle) ?? 0) <= at {
			$low = middle + 1
		} else {
			$high = middle
		}
	}
	{ line: $low.to_u32_wrap(), col: (at - (starts.get($low - 1) ?? 0) + 1).to_u32_wrap() }
}

## A piece before the parts that it needs are known. `name`: what other pieces call it, `""` for none. `has_level`: it
## is the level or `built`, so it may name the level.
Draft : { kind : [Always, Part, Item], name : Str, text : Str, line : U64, end : U64, has_level : Bool }

level_pieces : Work, Lower.Options, Str -> Try(Lower.Pieces, [Whole])
level_pieces = |w, options, built| {
	at = level_of(w, built)?
	level = item_at(w, at)
	line_name = local(w, "$l", 0)
	fixed = |kind, name, text| { kind, name, text, line: 0, end: 0, has_level: False }
	var $types = []
	var $drafts = []
	var $i = 0
	while $i < w.items.len() {
		item = item_at(w, $i)
		match item.piece.kind {
			Type => {
				$types = definition(w, $types, $i, item)
			}
			Annotation | Define | Expect => if item.piece.name != level.piece.name {
				draft = fixed(Part, item.piece.name, text_of(w.src, definition(w, [], $i, item)))
				$drafts = $drafts.append(if (item.piece.name == built) { ..draft, name: "", has_level: True } else draft)
			}
			_ => {}
		}
		$i = item.next
	}
	# The module always imports `ref`, so the first name of the file changes no other piece.
	imports = w.items.keep_if(|i| i.piece.kind == Import)
	head = imports.fold(
		if (imports.any(|i| import_of(w, i).path == options.ref)) [] else [Line(0), Text("import ${options.ref}")],
		|parts, i| whole(w, parts.append(Line(0)), i, 0),
	)
	value = local(w, "$p", 1)
	type_of = w.items.find_first(|i| i.depth == 0 and i.piece.kind == Annotation and i.piece.name == level.piece.name).map_err(|_| Whole)?
	start = whole(w, [Line(1)], type_of, 1).append(Line(1))
	open = copy(w, copy(w, start, level, level.piece.head, level.piece.body, 1).concat([Text("{"), Line(2), Text("var ${value} = ")]), level, level.piece.body, level.piece.end, 2)
	before = [
		fixed(Always, "", text_of(w.src, head.concat([Line(0), Text("${options.module} :: [].{")]).concat($types))),
		fixed(Part, "names", ""),
	]
	opened = { ..fixed(Always, "", text_of(w.src, open.concat([Line(2), Text("var ${line_name} = 0.U32")]))), has_level: True }
	closed = fixed(Always, "", text_of(w.src, [Line(2), Text(value), Line(1), Text("}"), Line(0), Text("}"), Line(0)]))
	drafts = before.concat($drafts).append(opened).concat(items_of(w, at, line_name)).append(closed)
	pieces = needed(drafts, [level.piece.name, built], |{}| text_of(w.src, names_record(w, [])))?
	Ok({ level: level.piece.name, line_name, pieces })
}

## The level `x` of `built = x.build()`, a constant with items.
level_of : Work, Str -> Try(U64, [Whole])
level_of = |w, built| {
	defines = |name| |item| item.depth == 0 and item.piece.kind == Define and item.piece.name == name
	value = w.items.find_first(defines(built)).map_err(|_| Whole)?
	match Words.of(w.doc, value) {
		[name, ".", "build", "(", ")"] => {
			at = w.items.find_first_index(defines(name)).map_err(|_| Whole)?
			level = item_at(w, at)
			if (level.piece.body == level.piece.expr and level.next > at + 1 and Doc.lenses(w.doc).is_empty()) Ok(at) else Err(Whole)
		}
		_ => Err(Whole)
	}
}

items_of : Work, U64, Str -> List(Draft)
items_of = |w, level, line_name| {
	end = item_at(w, level).next
	last_line = if (end < w.items.len()) item_at(w, end).line else 0x7FFF_FFFF
	var $drafts = []
	var $i = level + 1
	while $i < end {
		item = item_at(w, $i)
		var $next = item.next
		if item.piece.kind == If {
			while $next < end and is_else(item_at(w, $next)) {
				$next = item_at(w, $next).next
			}
		}
		lines = { name: line_name, at: item.line }
		text = text_of(w.src, owned({ ..w, lines: From(lines) }, [], $i, $next, 2, 1))
		$drafts = $drafts.append(
			if item.piece.kind == Let {
				# A pattern has no single name to look for.
				{ kind: if (item.piece.name == "") Always else Part, name: item.piece.name, text, line: 0, end: 0, has_level: False }
			} else {
				{ kind: Item, name: "", text, line: item.line, end: if ($next < end) item_at(w, $next).line else last_line, has_level: False }
			},
		)
		$i = $next
	}
	$drafts
}

is_else : Doc.Item -> Bool
is_else = |item| item.piece.kind == ElseIf or item.piece.kind == Else

## The pieces with what each needs. `Whole`: one has a name of `never` and may not. `names`: the text of the record
## `names`. Its thousands of names cost the compiler the most, so it is there only when a piece reads it.
needed : List(Draft), List(Str), ({} -> Str) -> Try(List(Lower.Piece), [Whole])
needed = |drafts, never, names| {
	# The number behind the last piece stands for the names of `never`.
	level = drafts.len()
	parts = drafts.map_with_index(|d, i| (d, i)).keep_if(|(d, _)| d.kind == Part and d.name != "").map(|(d, i)| (d.name.to_utf8(), i))
	known = by_first_byte(parts.concat(never.map(|name| (name.to_utf8(), level))))
	found = drafts.map(|d| used(d.text.to_utf8(), known, []))
	if drafts.map_with_index(|d, i| !d.has_level and (found.get(i) ?? []).contains(level)).any(|x| x) {
		return Err(Whole)
	}
	direct = found.map(|list| list.drop_if(|n| n == level))
	all = |from| closure(direct, from, [])
	# What each module has, each module needs.
	always = all(drafts.map_with_index(|d, i| (d, i)).keep_if(|(d, _)| d.kind == Always).join_map(|(_, i)| direct.get(i) ?? []))
	needs = direct.map(all)
	is_used = |part| direct.any(|list| list.contains(part))
	Ok(
		drafts.map_with_index(
			|d, i| {
				kind: if (always.contains(i)) Always else d.kind,
				text: if (d.kind == Part and d.name == "names" and is_used(i)) names({}) else d.text,
				needs: if (d.kind == Item) (needs.get(i) ?? []).keep_if(|n| !always.contains(n)).sort_with(|a, b| if (a < b) Before else if (a > b) After else Same) else [],
				line: d.line,
				end: d.end,
			},
		),
	)
}

## The names with their numbers, at the number of their first byte.
by_first_byte : List((List(U8), U64)) -> List(List((List(U8), U64)))
by_first_byte = |names|
	names.fold(
		List.repeat([], 256),
		|table, (name, number)| {
			at = (name.first() ?? 0).to_u64()
			table.set(at, (table.get(at) ?? []).append((name, number))) ?? table
		},
	)

closure : List(List(U64)), List(U64), List(U64) -> List(U64)
closure = |direct, open, found|
	match open {
		[] => found
		[i, .. as rest] => if (found.contains(i)) closure(direct, rest, found) else closure(direct, rest.concat(direct.get(i) ?? []), found.append(i))
	}

## The numbers of the names that stand in the text as whole words, also in a comment or in a string. `known`: from
## `by_first_byte`.
used : List(U8), List(List((List(U8), U64))), List(U64) -> List(U64)
used = |text, known, found| {
	var $found = found
	var $at = 0
	while $at < text.len() {
		if is_word(text.get($at) ?? 0) {
			start = $at
			while is_word(text.get($at) ?? 0) {
				$at = $at + 1
			}
			for (name, number) in known.get((text.get(start) ?? 0).to_u64()) ?? [] {
				if name.len() == $at - start and text.sublist({ start, len: name.len() }) == name and !$found.contains(number) {
					$found = $found.append(number)
				}
			}
		} else {
			$at = $at + 1
		}
	}
	$found
}

is_word : U8 -> Bool
is_word = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b >= 0x80

## The parts as text, with no map.
text_of : List(U8), List(Part) -> Str
text_of = |src, parts|
	Str.from_utf8_lossy(
		parts.fold(
			[],
			|out, part|
				match part {
					Text(text) => out.concat(text.to_utf8())
					Copy(start, len) => out.append_sublist(src, { start, len })
					Mark(_) => out
					Line(tabs) => (if (out.is_empty()) out else out.append('\n')).concat(List.repeat('\t', tabs))
				},
		),
	)

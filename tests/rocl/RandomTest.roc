import rocl.Doc
import rocl.Lower

## Files that a generator makes from lines and pieces of lines, most of them damaged. For each file:
##
## - The text comes back byte for byte, and the pieces cover it.
## - After an edit, `Doc.change` gives the same as `Doc.read` of the new text.
## - Each error is at a place of the text.
## - Each run of the module has the same text in the file.
RandomTest :: [].{

	## The files with a problem and what is wrong, of `count` files from the number `first` on.
	failures : U64, U64 -> List((U64, List(Str)))
	failures = |first, count| {
		var $bad = []
		var $n = first
		while $n < first + count {
			wrong = problems($n)
			if !wrong.is_empty() {
				$bad = $bad.append(($n, wrong))
			}
			$n = $n + 1
		}
		$bad
	}

	## The file with this number.
	file : U64 -> Str
	file = |number| made(start_of(number)).text
}

## Lines that a good file can have, and pieces for damage.
starts : List(Str)
starts = ["yard = Level.new({})", "hut = |h| Thing.new(h)", "a = Thing.wall(1, 2)", "b = Thing.new({", "}).at(1)", "let x = 2", "for i in 0.U64..<4", "if x == 1", "else if y", "else", ".at(1, 0)", "+ 2", "and b", "# note (", "", "Kind := [A, B]", "yard : Level(Kind)", "import scene.Ref", "state State", "Look.ball(&a.b)", "c = f(&c, &yard, &s.t)", "Text.new(", "\\\\ line ( \${x}", ")", "hx: 2,", "\"\${f(", ")}\"", "expect a"]

bits : List(Str)
bits = ["(", ")", "[", "]", "{", "}", "\"", "'", "&", "&a", "\${", "\\", "#", "=", " ", "\t", "\n", "\r\n", "\r", ",", ".", "|", "-", "é", "😀", "a", "let ", "n1", "0x1", "\u(FEFF)"]

## A step of a linear congruential generator, and a number below `n` from its upper bits.
Rand : U64

next : Rand -> Rand
next = |r| r.times_wrap(6364136223846793005).plus_wrap(1442695040888963407)

below : Rand, U64 -> U64
below = |r, n| r // 8589934592 % n

start_of : U64 -> Rand
start_of = |number| next(next(number.times_wrap(2654435761).plus_wrap(7)))

pick : List(Str), Rand -> Str
pick = |list, r| list.get(below(r, list.len())) ?? ""

made : Rand -> { text : Str, r : Rand }
made = |r0| {
	r1 = next(r0)
	unit = if (below(r1, 3) == 0) "  " else "\t"
	ending = if (below(next(r1), 5) == 0) "\r\n" else "\n"
	var $r = next(next(r1))
	count = 1 + below($r, 14)
	var $text = ""
	var $i = 0
	while $i < count {
		$r = next($r)
		$text = $text.concat(Str.repeat(unit, below($r, 5)))
		$r = next($r)
		$text = $text.concat(pick(starts, $r))
		$r = next($r)
		if below($r, 4) == 0 {
			$r = next($r)
			$text = $text.concat(pick(bits, $r))
		}
		$i = $i + 1
		$r = next($r)
		if $i < count or below($r, 2) == 0 {
			$text = $text.concat(ending)
		}
	}
	{ text: $text, r: next($r) }
}

## The start of the character that has the byte `at`.
boundary : List(U8), U64 -> U64
boundary = |bytes, at| {
	b = bytes.get(at) ?? 0
	if (b >= 0x80 and b < 0xC0) boundary(bytes, at - 1) else at
}

problems : U64 -> List(Str)
problems = |number| {
	{ text, r } = made(start_of(number))
	doc = Doc.read(text)
	bytes = text.to_utf8()
	r1 = next(r)
	r2 = next(r1)
	at = boundary(bytes, below(r1, bytes.len() + 1))
	end = boundary(bytes, min(bytes.len(), at + (if (below(r2, 2) == 0) 0 else below(next(r2), 30))))
	r3 = next(next(r2))
	insert = if (below(r3, 5) == 0) "" else pick(if (below(r3, 2) == 0) bits else starts, next(r3))
	new_text = Str.from_utf8_lossy(bytes.take_first(at).concat(insert.to_utf8()).concat(bytes.drop_first(end)))
	changed = Doc.change(doc, { at, remove: end - at, insert })
	[
		("text", is_whole(doc, text)),
		("changed text", is_whole(changed, new_text)),
		("change", is_same(changed, Doc.read(new_text))),
		("map", is_mapped(doc, text)),
		("changed map", is_mapped(changed, new_text)),
	].keep_if(|(_, is_good)| !is_good).map(|(name, _)| name)
}

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

is_whole : Doc, Str -> Bool
is_whole = |doc, text| {
	items = Doc.items(doc)
	bytes = text.to_utf8()
	var $at = 0
	var $lines = 0
	var $is_good = True
	var $i = 0
	for item in items {
		p = item.piece
		$is_good = $is_good and item.at == $at and p.size > 0 and p.head <= p.end and p.end <= p.size and item.line == $lines + p.head_line + 1 and item.next > $i and item.next <= items.len()
		$at = $at + p.size
		$lines = $lines + p.lines
		$i = $i + 1
	}
	$is_good and Doc.text(doc) == text and $at == bytes.len() and $lines == bytes.count_if(|b| b == '\n') and Doc.errors(doc).all(|e| is_place(bytes, e.line, e.col))
}

is_same : Doc, Doc -> Bool
is_same = |a, b| Doc.items(a) == Doc.items(b) and Doc.errors(a) == Doc.errors(b) and Doc.lenses(a) == Doc.lenses(b) and Doc.unit(a) == Doc.unit(b) and Doc.locals(a) == Doc.locals(b) and Doc.sorted_names(a) == Doc.sorted_names(b)

line_of : List(U8), U32 -> List(U8)
line_of = |bytes, line| bytes.split_on('\n').get(line.to_u64() - 1) ?? []

is_place : List(U8), U32, U32 -> Bool
is_place = |bytes, line, col| line > 0 and col > 0 and col.to_u64() <= line_of(bytes, line).len() + 1

is_mapped : Doc, Str -> Bool
is_mapped = |doc, text| {
	output = Lower.module(doc, { module: "Yard", ref: "scene.Ref" })
	src = text.to_utf8()
	out = output.text.to_utf8()
	piece = |bytes, line, col, len| line_of(bytes, line).sublist({ start: col.to_u64() - 1, len: len.to_u64() })
	output.runs.all(
		|r| {
			copied = piece(out, r.out_line, r.out_col, r.len)
			copied.len() == r.len.to_u64() and copied == piece(src, r.src_line, r.src_col, r.len)
		},
	) and output.anchors.all(|a| is_place(src, a.src_line, a.src_col) and is_place(out, a.out_line, a.out_col))
}

expect RandomTest.failures(0, 1500) == []

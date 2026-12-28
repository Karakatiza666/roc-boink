## The block parser of the markdown plugin: CommonMark 0.31.2, parts 4 (leaf blocks) and 5
## (container blocks), and boink's block line rule. The input is the bytes of the `.md`
## file; the output is a tree of `Node`s whose text parts are `Seg`s, pieces of source
## lines, so that the renderer can give each output piece its source position.
##
## The parser reads one line at a time and keeps a stack of open containers (the document,
## block quotes, lists, list items) and one open leaf (a paragraph, a code block or an
## HTML block). Each line first continues the open containers it can, then may open new
## blocks, then goes to the leaf: as in the CommonMark spec, appendix A.
##
## Tables (with `tables` on): the pipe tables of the GFM spec's extension. A paragraph line
## (the header row) and, under it, a delimiter row with the same number of cells (`---`,
## `:---`, `---:`, `:---:`, at least one `|` in the row) start a table; the lines before the
## header row stay a paragraph. Each next line is a row, until a blank line or the start of
## another block. Cells are split at each `|` that is not escaped (`\|`) and, with holes on,
## not in a hole.
##
## Block line rule (boink): with holes on, a line that starts with `{#`, `{:`, `{/` or `{@`
## (after at most three spaces) is a boink block line. It is copied as it is, it ends a
## paragraph, and the markdown between such lines is parsed as normal.
import Hole
import Inline
import Tag

Block :: [].{

	## A piece of one source line: the byte offset of its start, its length, and the
	## number of spaces before it that come from a tab only in part.
	Seg : { at : U64, len : U64, pad : U64 }

	## The alignment of a table column.
	Align : [Plain, Left, Center, Right]

	## A block: the byte offset of its start (for the map), its first and last source line
	## (0-based; the list rule of 5.3 compares them), and what it is.
	Node := {
		at : U64,
		first : U64,
		last : U64,
		kind : [
			Para(List(Seg)),
			Heading(U64, List(Seg)),
			Rule,
			Code(Seg, List(Seg)),
			Html(List(Seg)),
			Line(List(Seg)),
			Quote(List(Node)),
			Lst(Bool, U64, Bool, List(Node)),
			Item(List(Node)),
			Table(List(Align), Seg, List(Seg)),
		],
	}

	## The blocks of a file from the byte offset `start` (after its front matter). `holes`:
	## boink block lines are on. `tables`: pipe tables are on.
	parse : List(U8), U64, Bool, Bool -> List(Node)
	parse = |src, start, holes, tables| {
		ranges = lines(src).keep_if(|r| r.s >= start)
		var $st = { src, holes, tables, stack: [doc], leaf: NoLeaf }
		var $k = 0
		while $k < ranges.len() {
			r = ranges.get($k) ?? { s: 0, e: 0 }
			$st = line($st, $k, r.s, r.e)
			$k = $k + 1
		}
		finish($st)
	}

	## The byte after `{` that makes a block line (`{#if}`, `{:else}`, `{/if}`, `{@...}`).
	is_block_mark : U8 -> Bool
	is_block_mark = |b| b == '#' or b == ':' or b == '/' or b == '@'

	## The cells of a table row `s..e`: each `|` that is not escaped, and with `holes` not in
	## a hole, ends a cell; a `|` at the start and at the end of the row is not a cell. Each
	## cell is trimmed of white space.
	cells : List(U8), U64, U64, Bool -> List(Seg)
	cells = |src, s, e0, holes| {
		e = trim_end(src, s, e0)
		first = nonspace(src, s, e)
		var $i = if (first < e and byte(src, first) == '|') first + 1 else first
		var $start = $i
		var $out = []
		while $i < e {
			b = byte(src, $i)
			if b == '\\' {
				$i = $i + 2
			} else if holes and b == '{' {
				$i =
					match Hole.close(src, $i + 1, e) {
						Ok(c) => c + 1
						Err(_) => $i + 1
					}
			} else if b == '|' {
				$out = $out.append(trim_seg(src, $start, $i))
				$i = $i + 1
				$start = $i
			} else {
				$i = $i + 1
			}
		}
		last = trim_seg(src, $start, e)
		if (last.len > 0 or $start == first) $out.append(last) else $out
	}
}

Kind : [Doc, Quote, Lst(Bool, U8, U64), Item(U64)]

## An open container: its kind, start, first line, the last line that it continued (a
## block quote's `>` line counts, though its text may be empty), and its closed blocks.
Open : { kind : Kind, at : U64, first : U64, last : U64, kids : List(Node) }

Leaf : [
	NoLeaf,
	Para({ at : U64, first : U64, last : U64, segs : List(Seg) }),
	Fence({ at : U64, first : U64, last : U64, ch : U8, n : U64, indent : U64, info : Seg, segs : List(Seg) }),
	Indented({ at : U64, first : U64, last : U64, segs : List(Seg), blanks : List(Seg) }),
	Html({ at : U64, first : U64, last : U64, end : U8, segs : List(Seg) }),
	Table({ at : U64, first : U64, last : U64, aligns : List(Block.Align), head : Seg, rows : List(Seg) }),
]

St : { src : List(U8), holes : Bool, tables : Bool, stack : List(Open), leaf : Leaf }

## A place in a line: the byte offset, its visual column, and the spaces left of a tab
## that a container took only in part.
Cur : { off : U64, col : U64, pad : U64 }

doc : Open
doc = { kind: Doc, at: 0, first: 0, last: 0, kids: [] }

## The lines of the text: byte ranges without the line ending (LF or CR LF).
lines : List(U8) -> List({ s : U64, e : U64 })
lines = |src| {
	var $out = []
	var $s = 0
	var $i = 0
	n = src.len()
	while $i < n {
		if byte(src, $i) == '\n' {
			e = if ($i > $s and byte(src, $i - 1) == '\r') $i - 1 else $i
			$out = $out.append({ s: $s, e })
			$s = $i + 1
		}
		$i = $i + 1
	}
	if $s < n {
		e = if (byte(src, n - 1) == '\r') n - 1 else n
		$out = $out.append({ s: $s, e })
	}
	$out
}

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

max : U64, U64 -> U64
max = |a, b| if (a > b) a else b

byte : List(U8), U64 -> U8
byte = |src, i| src.get(i) ?? 0

is_ws : U8 -> Bool
is_ws = |b| b == ' ' or b == '\t'

## The columns of white space at `c` (its pad, spaces, tabs to the next stop of 4).
indent : List(U8), Cur, U64 -> U64
indent = |src, c, e| {
	var $n = c.pad
	var $col = c.col + c.pad
	var $i = c.off
	while $i < e {
		b = byte(src, $i)
		if b == ' ' {
			$n = $n + 1
			$col = $col + 1
		} else if b == '\t' {
			w = 4 - $col % 4
			$n = $n + w
			$col = $col + w
		} else {
			break
		}
		$i = $i + 1
	}
	$n
}

## The offset of the first byte at or after `i` that is not a space or a tab.
nonspace : List(U8), U64, U64 -> U64
nonspace = |src, i, e| {
	var $i = i
	while $i < e and is_ws(byte(src, $i)) {
		$i = $i + 1
	}
	$i
}

## `c` moved `n` columns over white space. A tab that is wider than what is left leaves
## the rest as `pad`.
advance : List(U8), Cur, U64 -> Cur
advance = |src, c, n| {
	var $c = c
	var $n = n
	while $n > 0 {
		if $c.pad > 0 {
			t = min($c.pad, $n)
			$c = { off: $c.off, col: $c.col + t, pad: $c.pad - t }
			$n = $n - t
		} else {
			b = byte(src, $c.off)
			if b == ' ' {
				$c = { off: $c.off + 1, col: $c.col + 1, pad: 0 }
				$n = $n - 1
			} else if b == '\t' {
				w = 4 - $c.col % 4
				if w <= $n {
					$c = { off: $c.off + 1, col: $c.col + w, pad: 0 }
					$n = $n - w
				} else {
					$c = { off: $c.off + 1, col: $c.col + $n, pad: w - $n }
					$n = 0
				}
			} else {
				break
			}
		}
	}
	$c
}

## The cursor past all white space.
skip_ws : List(U8), Cur, U64 -> Cur
skip_ws = |src, c, e| advance(src, c, indent(src, c, e))

## The cursor one byte (not white space) on.
step : Cur -> Cur
step = |c| { off: c.off + 1, col: c.col + c.pad + 1, pad: 0 }

seg_from : Cur, U64 -> Seg
seg_from = |c, e| { at: c.off, len: e - c.off, pad: c.pad }

# ---- the closing of blocks ----

## Add a closed block to the innermost container.
add : St, Node -> St
add = |st, n| {
	k = st.stack.len() - 1
	{ ..st, stack: st.stack.update(k, |o| { ..o, kids: o.kids.append(n) }) ?? st.stack }
}

node : U64, U64, U64, _ -> Node
node = |at, first, last, kind| Block.Node.{ at, first, last, kind }

close_leaf : St -> St
close_leaf = |st| {
	st0 = { ..st, leaf: NoLeaf }
	match st.leaf {
		NoLeaf => st0
		Para(p) => if (p.segs.is_empty()) st0 else add(st0, node(p.at, p.first, p.last, Para(p.segs)))
		Fence(f) => add(st0, node(f.at, f.first, f.last, Code(f.info, f.segs)))
		Indented(c) => add(st0, node(c.at, c.first, c.last, Code({ at: c.at, len: 0, pad: 0 }, c.segs)))
		Html(h) => add(st0, node(h.at, h.first, h.last, Html(h.segs)))
		Table(t) => add(st0, node(t.at, t.first, t.last, Table(t.aligns, t.head, t.rows)))
	}
}

last_line : List(Node), U64 -> U64
last_line = |kids, first|
	match kids.last() {
		Ok(n) => max(first, n.last)
		Err(_) => first
	}

## No two blocks of `kids` have a blank line between them.
no_gap : List(Node) -> Bool
no_gap = |kids| {
	var $prev = None
	var $ok = Bool.True
	for k in kids {
		match $prev {
			Some(p) if k.first > p + 1 => {
				$ok = Bool.False
			}
			_ => {}
		}
		$prev = Some(k.last)
	}
	$ok
}

## Close the innermost container (not the document).
close_top : St -> St
close_top = |st| {
	st1 = close_leaf(st)
	k = st1.stack.len() - 1
	match st1.stack.get(k) {
		Err(_) => st1
		Ok(o) => {
			rest = { ..st1, stack: st1.stack.drop_last(1) }
			last = last_line(o.kids, o.last)
			match o.kind {
				Doc => st1
				Quote => add(rest, node(o.at, o.first, last, Quote(o.kids)))
				Item(_) => add(rest, node(o.at, o.first, last, Item(o.kids)))
				Lst(ordered, _, start) => {
					tight = no_gap(o.kids) and o.kids.all(
						|i| match i.kind {
							Item(ks) => no_gap(ks)
							_ => Bool.True
						},
					)
					add(rest, node(o.at, o.first, last, Lst(ordered, start, tight, o.kids)))
				}
			}
		}
	}
}

## Close the leaf and the containers past the first `n`.
close_to : St, U64 -> St
close_to = |st, n| {
	var $st = close_leaf(st)
	while $st.stack.len() > n {
		$st = close_top($st)
	}
	$st
}

## Before a block that is not a list item: a list that is the innermost container ends.
no_list : St -> St
no_list = |st|
	match st.stack.last() {
		Ok(o) =>
			match o.kind {
				Lst(_, _, _) => close_top(st)
				_ => st
			}
		Err(_) => st
	}

finish : St -> List(Node)
finish = |st| {
	end = close_to(st, 1)
	match end.stack.first() {
		Ok(d) => d.kids
		Err(_) => []
	}
}

# ---- one line ----

## The open containers that the line continues: their number (with the document) and
## the cursor after their markers.
continues : St, Cur, U64 -> (U64, Cur, List(U64))
continues = |st, c0, e| {
	src = st.src
	var $seen = []
	var $c = c0
	var $n = 1
	var $go = Bool.True
	nstack = st.stack.len()
	while $go and $n < nstack {
		o = st.stack.get($n) ?? doc
		ind = indent(src, $c, e)
		f = nonspace(src, $c.off, e)
		blank = f == e
		match o.kind {
			Quote =>
				if ind <= 3 and byte(src, f) == '>' {
					after = step(skip_ws(src, $c, e))
					$c = if (is_ws(byte(src, after.off))) advance(src, after, 1) else after
					$seen = $seen.append($n)
					$n = $n + 1
				} else {
					$go = Bool.False
				}
			Lst(_, _, _) => {
				$n = $n + 1
			}
			Item(ci) =>
				if blank {
					empty = o.kids.is_empty() and $n == nstack - 1 and st.leaf == NoLeaf
					if empty {
						$go = Bool.False
					} else {
						$n = $n + 1
					}
				} else if ind >= ci {
					$c = advance(src, $c, ci)
					$n = $n + 1
				} else {
					$go = Bool.False
				}
			Doc => {
				$n = $n + 1
			}
		}
	}
	($n, $c, $seen)
}

line : St, U64, U64, U64 -> St
line = |st0, k, s, e| {
	c0 = { off: s, col: 0, pad: 0 }
	(matched, c1, quotes) = continues(st0, c0, e)
	# The block quotes whose `>` the line has end at this line or later.
	st0b = { ..st0, stack: quotes.fold(st0.stack, |acc, q| acc.update(q, |o| { ..o, last: k }) ?? acc) }
	# The leaves that take the line as it is, when it continued all containers.
	raw = if (matched == st0b.stack.len()) raw_leaf(st0b, k, c1, e) else NotRaw(st0b)
	match raw {
		Took(st) => st
		NotRaw(st1) => starts(st1, k, matched, c1, e)
	}
}

## A fenced code block, an indented code block or an HTML block that the line continues.
raw_leaf : St, U64, Cur, U64 -> [Took(St), NotRaw(St)]
raw_leaf = |st, k, c, e| {
	src = st.src
	ind = indent(src, c, e)
	f = nonspace(src, c.off, e)
	blank = f == e
	match st.leaf {
		Fence(fc) =>
			if ind <= 3 and fence_close(src, f, e, fc.ch, fc.n) {
				Took(close_leaf({ ..st, leaf: Fence({ ..fc, last: k }) }))
			} else {
				c2 = advance(src, c, min(ind, fc.indent))
				Took({ ..st, leaf: Fence({ ..fc, last: k, segs: fc.segs.append(seg_from(c2, e)) }) })
			}
		Indented(ic) =>
			if blank {
				c2 = advance(src, c, min(ind, 4))
				Took({ ..st, leaf: Indented({ ..ic, blanks: ic.blanks.append(seg_from(c2, e)) }) })
			} else if ind >= 4 {
				c2 = advance(src, c, 4)
				Took({ ..st, leaf: Indented({ ..ic, last: k, segs: ic.segs.concat(ic.blanks).append(seg_from(c2, e)), blanks: [] }) })
			} else {
				NotRaw(close_leaf(st))
			}
		Html(h) =>
			if blank and h.end >= 6 {
				Took(close_leaf(st))
			} else {
				h2 = { ..h, last: k, segs: h.segs.append(seg_from(c, e)) }
				if html_end(src, c.off, e, h.end) {
					Took(close_leaf({ ..st, leaf: Html(h2) }))
				} else {
					Took({ ..st, leaf: Html(h2) })
				}
			}
		_ => NotRaw(st)
	}
}

## The number of lines at the start of a paragraph that are link reference definitions.
def_lines : List(U8), List(Seg) -> U64
def_lines = |src, segs| {
	bytes = segs.fold([], |acc, sg| acc.concat(src.sublist({ start: sg.at, len: sg.len })).append('\n'))
	(_, start) = Inline.defs({ bytes, pos: [] })
	bytes.take_first(start).count_if(|b| b == '\n')
}

## A paragraph of link reference definitions only: a setext underline after it is text.
only_defs : List(U8), Leaf -> Bool
only_defs = |src, leaf|
	match leaf {
		Para(p) => def_lines(src, p.segs) == p.segs.len()
		_ => Bool.False
	}

## New blocks that the line opens, then its text.
starts : St, U64, U64, Cur, U64 -> St
starts = |st0, k, matched, c0, e| {
	src = st0.src
	var $st = st0
	var $c = c0
	var $opened = Bool.False
	var $done = Bool.False
	var $go = Bool.True
	all = matched == st0.stack.len()
	while $go {
		c = $c
		ind = indent(src, c, e)
		f = nonspace(src, c.off, e)
		b = byte(src, f)
		para = !$opened and is_para($st.leaf)
		table = !$opened and is_table($st.leaf)
		header = if (para and all and $st.tables and ind < 4) table_start($st, f, e) else Err(No)
		# Close the containers that the line did not continue, once, before a new block.
		opened = $opened
		open_new = |st| if (opened) st else close_to(st, matched)
		at_marker = |cc| step(skip_ws(src, cc, e))
		if f == e {
			$go = Bool.False
		} else if ind >= 4 {
			if para or table {
				$go = Bool.False
			} else {
				st1 = no_list(open_new($st))
				c2 = advance(src, c, 4)
				$st = { ..st1, leaf: Indented({ at: f, first: k, last: k, segs: [seg_from(c2, e)], blanks: [] }) }
				$done = Bool.True
				$go = Bool.False
			}
		} else if header.is_ok() {
			$st = to_table($st, k, header ?? [])
			$done = Bool.True
			$go = Bool.False
		} else if b == '>' {
			st1 = no_list(open_new($st))
			$st = { ..st1, stack: st1.stack.append({ kind: Quote, at: f, first: k, last: k, kids: [] }) }
			$opened = Bool.True
			after = at_marker(c)
			$c = if (is_ws(byte(src, after.off))) advance(src, after, 1) else after
		} else {
			match block_start(src, $st.holes, f, e, para, para and all and !only_defs(src, $st.leaf)) {
				Atx(level, cs, ce) => {
					st1 = no_list(open_new($st))
					$st = add(st1, node(f, k, k, Heading(level, if (ce > cs) [{ at: cs, len: ce - cs, pad: 0 }] else [])))
					$done = Bool.True
					$go = Bool.False
				}
				FenceOpen(ch, n, is, ie) => {
					st1 = no_list(open_new($st))
					$st = { ..st1, leaf: Fence({ at: f, first: k, last: k, ch, n, indent: ind, info: { at: is, len: ie - is, pad: 0 }, segs: [] }) }
					$done = Bool.True
					$go = Bool.False
				}
				HtmlStart(t) => {
					st1 = no_list(open_new($st))
					h = { at: f, first: k, last: k, end: t, segs: [seg_from(c, e)] }
					$st = if (html_end(src, f, e, t)) close_leaf({ ..st1, leaf: Html(h) }) else { ..st1, leaf: Html(h) }
					$done = Bool.True
					$go = Bool.False
				}
				Setext(level) => {
					$st = match $st.leaf {
						Para(p) => close_leaf({ ..$st, leaf: Para({ ..p, last: k }) }) |> retitle(level)
						_ => $st
					}
					$done = Bool.True
					$go = Bool.False
				}
				ThematicBreak => {
					st1 = no_list(open_new($st))
					$st = add(st1, node(f, k, k, Rule))
					$done = Bool.True
					$go = Bool.False
				}
				ListItem(ordered, ch, start, mlen) => {
					st1 = open_new($st)
					# The item's content starts after the marker and 1 to 4 columns of space.
					cm = advance(src, c, ind)
					after = { off: cm.off + mlen, col: cm.col + cm.pad + mlen, pad: 0 }
					w0 = indent(src, after, e)
					rest_blank = nonspace(src, after.off, e) == e
					w = if (rest_blank or w0 >= 5) 1 else w0
					ci = ind + mlen + w
					same =
						match st1.stack.last() {
							Ok(o) =>
								match o.kind {
									Lst(o2, ch2, _) => o2 == ordered and ch2 == ch
									_ => Bool.False
								}
							Err(_) => Bool.False
						}
					st2 = if (same) st1 else no_list(st1)
					st3 =
						if same {
							st2
						} else {
							{ ..st2, stack: st2.stack.append({ kind: Lst(ordered, ch, start), at: f, first: k, last: k, kids: [] }) }
						}
					$st = { ..st3, stack: st3.stack.append({ kind: Item(ci), at: f, first: k, last: k, kids: [] }) }
					$opened = Bool.True
					$c = if (rest_blank) { off: e, col: after.col, pad: 0 } else advance(src, after, w)
				}
				BlockLine => {
					st1 = no_list(open_new($st))
					$st = add(st1, node(f, k, k, Line([seg_from(c, e)])))
					$done = Bool.True
					$go = Bool.False
				}
				NoStart => {
					$go = Bool.False
				}
			}
		}
	}
	if $done {
		$st
	} else {
		c = $c
		f = nonspace(src, c.off, e)
		if f == e {
			# A blank line ends a paragraph, and the containers it did not continue.
			if ($opened) $st else close_to($st, matched)
		} else {
			para_seg = { at: f, len: e - f, pad: 0 }
			match $st.leaf {
				Para(p) if !$opened => { ..$st, leaf: Para({ ..p, last: k, segs: p.segs.append(para_seg) }) }
				Table(t) if !$opened and all => { ..$st, leaf: Table({ ..t, last: k, rows: t.rows.append(para_seg) }) }
				_ => {
					st1 = no_list(if ($opened) $st else close_to($st, matched))
					{ ..st1, leaf: Para({ at: f, first: k, last: k, segs: [para_seg] }) }
				}
			}
		}
	}
}

is_para : Leaf -> Bool
is_para = |l|
	match l {
		Para(_) => Bool.True
		_ => Bool.False
	}

is_table : Leaf -> Bool
is_table = |l|
	match l {
		Table(_) => Bool.True
		_ => Bool.False
	}

## The cell `s..e` trimmed of white space.
trim_seg : List(U8), U64, U64 -> Seg
trim_seg = |src, s, e| {
	a = nonspace(src, s, e)
	{ at: a, len: trim_end(src, a, e) - a, pad: 0 }
}

## A delimiter row of a table at `f..e`: the alignment of each cell.
delim_row : List(U8), U64, U64 -> Try(List(Block.Align), [No])
delim_row = |src, f, e| {
	row = src.sublist({ start: f, len: e - f })
	cs = Block.cells(src, f, e, Bool.False)
	aligns = cs.map(
		|c| {
			t = src.sublist({ start: c.at, len: c.len })
			left = t.first() == Ok(':')
			right = t.len() > 1 and t.last() == Ok(':')
			dashes = t.drop_first(if (left) 1 else 0).drop_last(if (right) 1 else 0)
			if dashes.is_empty() or !dashes.all(|x| x == '-') {
				Err(No)
			} else if left and right {
				Ok(Center)
			} else if left {
				Ok(Left)
			} else if right {
				Ok(Right)
			} else {
				Ok(Plain)
			}
		},
	)
	if (row.contains('|') and !cs.is_empty() and aligns.all(|a| a.is_ok())) Ok(aligns.keep_oks(|a| a)) else Err(No)
}

## The last line of the open paragraph is a table's header row, and the line `f..e` its
## delimiter row with as many cells: the alignments.
table_start : St, U64, U64 -> Try(List(Block.Align), [No])
table_start = |st, f, e|
	match st.leaf {
		Para(p) =>
			match (p.segs.last(), delim_row(st.src, f, e)) {
				(Ok(h), Ok(aligns)) if Block.cells(st.src, h.at, h.at + h.len, st.holes).len() == aligns.len() => Ok(aligns)
				_ => Err(No)
			}
		_ => Err(No)
	}

## The open paragraph's last line becomes the header row of a table; the lines before it
## stay a paragraph.
to_table : St, U64, List(Block.Align) -> St
to_table = |st, k, aligns|
	match st.leaf {
		Para(p) =>
			match p.segs.last() {
				Ok(head) => {
					before = p.segs.drop_last(1)
					st1 = if (before.is_empty()) { ..st, leaf: NoLeaf } else close_leaf({ ..st, leaf: Para({ ..p, last: k - 2, segs: before }) })
					{ ..st1, leaf: Table({ at: head.at, first: k - 1, last: k, aligns, head, rows: [] }) }
				}
				Err(_) => st
			}
		_ => st
	}

## The paragraph that `close_leaf` just added becomes a setext heading.
retitle : St, U64 -> St
retitle = |st, level| {
	k = st.stack.len() - 1
	fix = |o|
		match o.kids.last() {
			Ok(n) =>
				match n.kind {
					Para(segs) => {
						# Link reference definitions before the heading's text stay a paragraph.
						d = def_lines(st.src, segs)
						defs = segs.take_first(d)
						text = segs.drop_first(d)
						at = (text.first() |> Try.map_ok(|s| s.at)) ?? n.at
						head = o.kids.drop_last(1)
						kids = if (d == 0) head else head.append(node(n.at, n.first, n.first + d - 1, Para(defs)))
						{ ..o, kids: kids.append(node(at, n.first + d, n.last, Heading(level, text))) }
					}
					_ => o
				}
			Err(_) => o
		}
	{ ..st, stack: st.stack.update(k, fix) ?? st.stack }
}

# ---- block starts (4.1 to 4.6, 5.2) ----

## What the line opens at `f`, its first byte that is not white space. `para`: a paragraph
## is open that the line could continue; `setext`: that paragraph is in the innermost
## container that the line continued.
block_start : List(U8), Bool, U64, U64, Bool, Bool -> [Atx(U64, U64, U64), FenceOpen(U8, U64, U64, U64), HtmlStart(U8), Setext(U64), ThematicBreak, ListItem(Bool, U8, U64, U64), BlockLine, NoStart]
block_start = |src, holes, f, e, para, setext| {
	b = byte(src, f)
	atx_r = if (b == '#') atx(src, f, e) else Err(No)
	fence_r = if (b == '`' or b == '~') fence_open(src, f, e) else Err(No)
	html_r = if (b == '<') html_start(src, f, e, !para, holes) else Err(No)
	setext_r = if (setext and (b == '=' or b == '-')) setext_line(src, f, e) else Err(No)
	rule = (b == '*' or b == '-' or b == '_') and thematic(src, f, e)
	match (atx_r, fence_r, html_r, setext_r) {
		(Ok((l, cs, ce)), _, _, _) => Atx(l, cs, ce)
		(_, Ok((ch, n, is, ie)), _, _) => FenceOpen(ch, n, is, ie)
		(_, _, Ok(t), _) => HtmlStart(t)
		(_, _, _, Ok(l)) => Setext(l)
		_ =>
			if rule {
				ThematicBreak
			} else {
				match list_marker(src, f, e) {
					Ok((ordered, ch, start, mlen)) => {
						rest_blank = nonspace(src, f + mlen, e) == e
						if para and setext and (rest_blank or (ordered and start != 1)) {
							NoStart
						} else {
							ListItem(ordered, ch, start, mlen)
						}
					}
					Err(_) =>
						if holes and b == '{' and Block.is_block_mark(byte(src, f + 1)) {
							BlockLine
						} else {
							NoStart
						}
				}
			}
	}
}

## An ATX heading (4.2): its level and the byte range of its content.
atx : List(U8), U64, U64 -> Try((U64, U64, U64), [No])
atx = |src, f, e| {
	var $n = 0
	while f + $n < e and byte(src, f + $n) == '#' {
		$n = $n + 1
	}
	after = f + $n
	if $n < 1 or $n > 6 or (after < e and !is_ws(byte(src, after))) {
		Err(No)
	} else {
		cs = nonspace(src, after, e)
		ce0 = trim_end(src, cs, e)
		# A closing sequence of `#`s: after a space, or the whole content.
		var $t = ce0
		while $t > cs and byte(src, $t - 1) == '#' {
			$t = $t - 1
		}
		ce =
			if $t == cs {
				cs
			} else if $t < ce0 and is_ws(byte(src, $t - 1)) {
				trim_end(src, cs, $t)
			} else {
				ce0
			}
		Ok(($n, cs, ce))
	}
}

trim_end : List(U8), U64, U64 -> U64
trim_end = |src, s, e| {
	var $e = e
	while $e > s and is_ws(byte(src, $e - 1)) {
		$e = $e - 1
	}
	$e
}

## The run of `ch` at `i`.
run_of : List(U8), U64, U64, U8 -> U64
run_of = |src, i, e, ch| {
	var $n = 0
	while i + $n < e and byte(src, i + $n) == ch {
		$n = $n + 1
	}
	$n
}

## A code fence (4.5): its character, length, and the byte range of its info string.
fence_open : List(U8), U64, U64 -> Try((U8, U64, U64, U64), [No])
fence_open = |src, f, e| {
	ch = byte(src, f)
	n = run_of(src, f, e, ch)
	is = nonspace(src, f + n, e)
	ie = trim_end(src, is, e)
	has_tick = src.sublist({ start: is, len: ie - is }).contains('`')
	if (n < 3 or (ch == '`' and has_tick)) Err(No) else Ok((ch, n, is, ie))
}

fence_close : List(U8), U64, U64, U8, U64 -> Bool
fence_close = |src, f, e, ch, n| {
	m = run_of(src, f, e, ch)
	m >= n and nonspace(src, f + m, e) == e
}

setext_line : List(U8), U64, U64 -> Try(U64, [No])
setext_line = |src, f, e| {
	ch = byte(src, f)
	n = run_of(src, f, e, ch)
	if (nonspace(src, f + n, e) == e) Ok(if (ch == '=') 1 else 2) else Err(No)
}

## A thematic break (4.1): three or more of one of `*`, `-`, `_`, with spaces between.
thematic : List(U8), U64, U64 -> Bool
thematic = |src, f, e| {
	ch = byte(src, f)
	var $n = 0
	var $ok = Bool.True
	var $i = f
	while $i < e {
		b = byte(src, $i)
		if b == ch {
			$n = $n + 1
		} else if !is_ws(b) {
			$ok = Bool.False
		}
		$i = $i + 1
	}
	$ok and $n >= 3
}

## A list marker (5.2): ordered, the bullet or delimiter, the start number, its length.
list_marker : List(U8), U64, U64 -> Try((Bool, U8, U64, U64), [No])
list_marker = |src, f, e| {
	b = byte(src, f)
	if b == '-' or b == '+' or b == '*' {
		if (f + 1 == e or is_ws(byte(src, f + 1))) Ok((Bool.False, b, 0, 1)) else Err(No)
	} else {
		var $n = 0
		var $v = 0
		while $n < 10 and is_digit(byte(src, f + $n)) and f + $n < e {
			$v = $v * 10 + (byte(src, f + $n) - '0').to_u64()
			$n = $n + 1
		}
		d = byte(src, f + $n)
		after = f + $n + 1
		if $n >= 1 and $n <= 9 and (d == '.' or d == ')') and (after == e or (after < e and is_ws(byte(src, after)))) {
			Ok((Bool.True, d, $v, $n + 1))
		} else {
			Err(No)
		}
	}
}

is_digit : U8 -> Bool
is_digit = |b| b >= '0' and b <= '9'

is_alpha : U8 -> Bool
is_alpha = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z')

lower : U8 -> U8
lower = |b| if (b >= 'A' and b <= 'Z') b + 32 else b

## The bytes at `i` equal `word` with ASCII case ignored.
at_word : List(U8), U64, U64, Str -> Bool
at_word = |src, i, e, word| {
	w = word.to_utf8()
	i + w.len() <= e and w.map_with_index(|c, j| lower(byte(src, i + j)) == c).all(|x| x)
}

## The block tags of HTML block type 6 (4.6).
block_tags : List(Str)
block_tags = ["address", "article", "aside", "base", "basefont", "blockquote", "body", "caption", "center", "col", "colgroup", "dd", "details", "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html", "iframe", "legend", "li", "link", "main", "menu", "menuitem", "nav", "noframes", "ol", "optgroup", "option", "p", "param", "search", "section", "summary", "table", "tbody", "td", "tfoot", "th", "thead", "title", "tr", "track", "ul"]

## The start of an HTML block (4.6): its type, 1 to 7. Type 7 only when `seven` (it does
## not interrupt a paragraph).
html_start : List(U8), U64, U64, Bool, Bool -> Try(U8, [No])
html_start = |src, f, e, seven, holes| {
	ends_name = |i| i == e or is_ws(byte(src, i)) or byte(src, i) == '>'
	raw_tag = ["script", "pre", "style", "textarea"].find_first(|t| at_word(src, f + 1, e, t) and ends_name(f + 1 + t.count_utf8_bytes()))
	closing = byte(src, f + 1) == '/'
	name_at = if (closing) f + 2 else f + 1
	block_tag =
		block_tags.find_first(
			|t| {
				after = name_at + t.count_utf8_bytes()
				at_word(src, name_at, e, t) and (ends_name(after) or (byte(src, after) == '/' and byte(src, after + 1) == '>'))
			},
		)
	if raw_tag.is_ok() {
		Ok(1)
	} else if at_word(src, f, e, "<!--") {
		Ok(2)
	} else if at_word(src, f, e, "<?") {
		Ok(3)
	} else if byte(src, f + 1) == '!' and is_alpha(byte(src, f + 2)) {
		Ok(4)
	} else if at_word(src, f, e, "<![cdata[") {
		Ok(5)
	} else if block_tag.is_ok() {
		Ok(6)
	} else if seven {
		match Tag.whole(src, f, e, holes) {
			Ok(end) if nonspace(src, end, e) == e => Ok(7)
			_ => Err(No)
		}
	} else {
		Err(No)
	}
}

## The line holds the end condition of an HTML block of type `t`.
html_end : List(U8), U64, U64, U8 -> Bool
html_end = |src, s, e, t| {
	holds = |word| {
		w = word.count_utf8_bytes()
		var $i = s
		var $hit = Bool.False
		while !$hit and $i + w <= e {
			if at_word(src, $i, e, word) {
				$hit = Bool.True
			}
			$i = $i + 1
		}
		$hit
	}
	match t {
		1 => holds("</script>") or holds("</pre>") or holds("</style>") or holds("</textarea>")
		2 => holds("-->")
		3 => holds("?>")
		4 => holds(">")
		5 => holds("]]>")
		_ => Bool.False
	}
}

expect lines("a\r\nb\n\nc".to_utf8()) == [{ s: 0, e: 1 }, { s: 3, e: 4 }, { s: 5, e: 5 }, { s: 6, e: 7 }]
expect advance("\tx".to_utf8(), { off: 0, col: 1, pad: 0 }, 1) == { off: 1, col: 2, pad: 2 }
expect atx("## a ##".to_utf8(), 0, 7) == Ok((2, 3, 4))
expect thematic(" - - -".to_utf8(), 1, 6)
expect Block.cells("| a | b \\| c |".to_utf8(), 0, 14, Bool.False) == [{ at: 2, len: 1, pad: 0 }, { at: 6, len: 6, pad: 0 }]
expect Block.cells("a|{x | y}|".to_utf8(), 0, 10, Bool.True) == [{ at: 0, len: 1, pad: 0 }, { at: 2, len: 7, pad: 0 }]
expect delim_row("|:--|:-:|--:|---|".to_utf8(), 0, 17) == Ok([Left, Center, Right, Plain])
expect delim_row("---".to_utf8(), 0, 3) == Err(No)

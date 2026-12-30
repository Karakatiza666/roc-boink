import Doc
import Words

## What changed between two versions of a `.rocl` file, by items and their owners. A line that moved
## with its owner is no change, and neither are the layout and comments.
##
##     Diff.text(Diff.changes(Doc.read(old), Doc.read(new)))
##
## Two items are the same item when they have the same name. The others are matched by their code,
## first below the same owner.
Diff :: [].{

	## `old` and `new` are the lines of the item in the two files, 0 for none. `item` is its name or
	## the start of its code.
	##
	## | What | Meaning |
	## |---|---|
	## | `Moved` | Another item owns it now. What it owns moved with it |
	## | `Reordered` | It has another place among the items of its owner |
	## | `Renamed` | The same code with another name, `""` for none |
	## | `Changed` | The part of its code that differs, on one line |
	## | `Added` | Its owner, and the number of items that it owns and that are new too |
	## | `Removed` | With the number of items that it owned and that are gone too |
	Change : { what : What, old : U64, new : U64, item : Str }

	What : [Moved({ from : Str, to : Str }), Reordered, Renamed({ from : Str, to : Str }), Changed({ from : Str, to : Str }), Added({ below : U64, owner : Str }), Removed(U64)]

	## The changes: first those of owners, then the others in the order of `What`, each kind by lines.
	changes : Doc, Doc -> List(Change)
	changes = |old, new| {
		a = side(old)
		b = side(new)
		pairs = pairs_of(a, b)
		old_of = pairs.old_of
		new_of = pairs.new_of
		kept = b.rows.keep_if(|r| (old_of.get(r.index) ?? None) != None).map(|r| { old: row_at(a, partner(old_of, r.index)), new: r })
		change = |pair, what| { what, old: pair.old.item.line, new: pair.new.item.line, item: Words.label(b.doc, pair.new.item) }
		moved = kept.keep_if(|p| is_moved(p, new_of)).map(|p| change(p, Moved({ from: owner_label(a, p.old), to: owner_label(b, p.new) })))
		in_place = kept.keep_if(|p| !is_moved(p, new_of) and p.new.item.owner != Top)
		reordered = out_of_order(in_place).map(|p| change(p, Reordered))
		renamed = kept.keep_if(|p| p.old.name != p.new.name).map(|p| change(p, Renamed({ from: p.old.name, to: p.new.name })))
		changed = kept.keep_if(|p| p.old.words != p.new.words).map(|p| change(p, Changed(difference(a, b, p))))
		added = alone(b, old_of).map(|x| { what: Added({ below: x.owned, owner: owner_label(b, x.row) }), old: 0, new: x.row.item.line, item: Words.label(b.doc, x.row.item) })
		removed = alone(a, new_of).map(|x| { what: Removed(x.owned), old: x.row.item.line, new: 0, item: Words.label(a.doc, x.row.item) })
		moved.concat(reordered).concat(renamed).concat(changed).concat(added).concat(removed)
	}

	## One line for each change: what, the line in each file, the item, and what differs.
	##
	##     owner    14 -> 14  boom: mast -> base
	##     changed  11 -> 11  lamp: -4.5 -> -5
	##     added     - -> 12  fixed(1, 1, 1).at(0, 3, 0), in arena
	text : List(Change) -> Str
	text = |all| {
		number = |n| if (n == 0) "-" else n.to_str()
		width = all.map(|c| max(number(c.old).count_utf8_bytes(), number(c.new).count_utf8_bytes())).fold(1, max)
		pad = |s, n| "${Str.repeat(" ", n.minus_saturated(s.count_utf8_bytes()))}${s}"
		lines = all.map(
			|c| {
				(word, more) = told(c.what)
				"${word}${Str.repeat(" ", 9 - word.count_utf8_bytes())}${pad(number(c.old), width)} -> ${pad(number(c.new), width)}  ${c.item}${more}\n"
			},
		)
		Str.join_with(lines, "")
	}

	## A list with one object for each change: `what` is the word of `text`. `from` and `to` are the
	## owners, the names or the code, and `below` is the number of items below a new or a removed one.
	json : List(Change) -> Str
	json = |all| {
		lines = all.map(
			|c| {
				more =
					match c.what {
						Moved({ from, to }) | Renamed({ from, to }) | Changed({ from, to }) => ", \"from\": ${Words.json(from)}, \"to\": ${Words.json(to)}"
						Added({ below, owner }) => ", \"to\": ${Words.json(owner)}, \"below\": ${below.to_str()}"
						Removed(n) => ", \"below\": ${n.to_str()}"
						Reordered => ""
					}
				"\n\t{\"what\": \"${told(c.what).0}\", \"old\": ${c.old.to_str()}, \"new\": ${c.new.to_str()}, \"item\": ${Words.json(c.item)}${more}}"
			},
		)
		end = if (all.is_empty()) "" else "\n"
		"[${Str.join_with(lines, ",")}${end}]\n"
	}
}

told : Diff.What -> (Str, Str)
told = |what| {
	named = |name| if (name == "") "(no name)" else name
	nothing = |code| if (code == "") "(nothing)" else code
	owned = |n| if (n == 0) "" else " (with ${n.to_str()} below it)"
	match what {
		Moved({ from, to }) => ("owner", ": ${from} -> ${to}")
		Reordered => ("order", "")
		Renamed({ from, to }) => ("name", ": ${named(from)} -> ${named(to)}")
		Changed({ from, to }) => ("changed", ": ${nothing(from)} -> ${nothing(to)}")
		Added({ below, owner }) => ("added", "${owned(below)}${if (owner == top_label) "" else ", in ${owner}"}")
		Removed(n) => ("removed", owned(n))
	}
}

max : U64, U64 -> U64
max = |a, b| if (a > b) a else b

min : U64, U64 -> U64
min = |a, b| if (a < b) a else b

## An item of one file. `index`: its number in the items of its file. `kind`: items that can be the
## same item have the same one. `key`: the kind and the code.
Row : { index : U64, item : Doc.Item, kind : Str, name : Str, words : List(Str), key : Str }

Side : { doc : Doc, rows : List(Row), at : List(U64) }

Match : [None, Match(U64)]

Pair : { old : Row, new : Row }

no_row : Row
no_row = {
	item = Doc.items(Doc.read("\n")).first() ?? crash "a text with one line has an item"
	{ index: 0, item, kind: "", name: "", words: [], key: "" }
}

## `at`: the row of each item.
side : Doc -> Side
side = |doc| {
	var $rows = []
	var $at = []
	var $i = 0
	for item in Doc.items(doc) {
		$at = $at.append($rows.len())
		if item.piece.kind != Rest {
			words = Words.of(doc, item)
			kind = kind_of(item)
			name = if (item.piece.kind == Item or item.piece.kind == Define) item.piece.name else ""
			$rows = $rows.append({ index: $i, item, kind, name, words, key: "${kind}\n${Str.join_with(words, "\n")}" })
		}
		$i = $i + 1
	}
	{ doc, rows: $rows, at: $at }
}

## A definition can become an item, so both have one kind. A type and an annotation are the same one
## when they have the same name.
kind_of : Doc.Item -> Str
kind_of = |item|
	match item.piece.kind {
		Item | Define => "item"
		Type => "type ${item.piece.name}"
		Annotation => "annotation ${item.piece.name}"
		Let => "let ${item.piece.name}"
		other => Str.inspect(other)
	}

row_at : Side, U64 -> Row
row_at = |s, index| s.rows.get(s.at.get(index) ?? 0) ?? no_row

partner : List(Match), U64 -> U64
partner = |matches, i|
	match matches.get(i) {
		Ok(Match(n)) => n
		_ => 0
	}

is_free : List(Match), U64 -> Bool
is_free = |matches, i| (matches.get(i) ?? None) == None

## `old_of`: for each item of the new file its item in the old one. `new_of`: the other way.
Pairs : { old_of : List(Match), new_of : List(Match) }

join : Pairs, Row, Row -> Pairs
join = |pairs, a, b| {
	old_of: pairs.old_of.set(b.index, Match(a.index)) ?? [],
	new_of: pairs.new_of.set(a.index, Match(b.index)) ?? [],
}

## First the surest matches. A match of two owners can give matches of what they own, so the steps
## begin again after each one that found something.
pairs_of : Side, Side -> Pairs
pairs_of = |a, b| {
	none = { old_of: List.repeat(None, a_len(b)), new_of: List.repeat(None, a_len(a)) }
	repeat_steps(a, b, by_name(a, b, none))
}

a_len : Side -> U64
a_len = |s| s.at.len()

repeat_steps : Side, Side, Pairs -> Pairs
repeat_steps = |a, b, start| {
	var $pairs = start
	var $step = 0
	while $step < 5 {
		before = count($pairs)
		$pairs =
			match $step {
				0 => by_code(a, b, $pairs, SameOwner)
				1 => by_code(a, b, $pairs, OnlyOne)
				2 => by_likeness(a, b, $pairs, SameOwner)
				3 => by_code(a, b, $pairs, AnyOwner)
				_ => by_likeness(a, b, $pairs, AnyOwner)
			}
		$step = if (count($pairs) > before and $step > 0) 0 else $step + 1
	}
	$pairs
}

count : Pairs -> U64
count = |pairs| pairs.new_of.count_if(|m| m != None)

free_rows : Side, List(Match) -> List(Row)
free_rows = |s, matches| s.rows.keep_if(|r| is_free(matches, r.index))

by_name : Side, Side, Pairs -> Pairs
by_name = |a, b, start| {
	names = a.rows.fold(Dict.empty(), |d, r| if (r.name == "" or d.contains(r.name)) d else d.insert(r.name, r))
	var $pairs = start
	for row in b.rows {
		$pairs =
			match names.get(row.name) {
				Ok(old) if is_free($pairs.new_of, old.index) => join($pairs, old, row)
				_ => $pairs
			}
	}
	$pairs
}

Where : [SameOwner, AnyOwner, OnlyOne]

## Joins items with the same code, in the order of the files. Owners come before what they own, so
## one pass finds whole trees.
by_code : Side, Side, Pairs, Where -> Pairs
by_code = |a, b, start, where_| {
	free = free_rows(a, start.new_of)
	groups = free.fold(
		Dict.empty(),
		|d, r| {
			key = code_key(r, where_, old_owner(r))
			d.insert(key, (d.get(key) ?? []).append(r))
		},
	)
	new_free = free_rows(b, start.old_of)
	new_counts = if (where_ == OnlyOne) new_free.fold(Dict.empty(), |d, r| d.insert(r.key, (d.get(r.key) ?? 0) + 1)) else Dict.empty()
	var $groups = groups
	var $pairs = start
	for row in new_free {
		match new_owner(row, $pairs.old_of) {
			NoOwner if where_ == SameOwner => {}
			owner => {
				key = code_key(row, where_, owner)
				found = $groups.get(key) ?? []
				is_sure =
					match where_ {
						SameOwner => True
						OnlyOne => found.len() == 1 and new_counts.get(row.key) == Ok(1) and row.item.piece.kind != Else
						AnyOwner => row.item.piece.kind != Else
					}
				match found.first() {
					Ok(old) if is_sure => {
						$pairs = join($pairs, old, row)
						$groups = $groups.insert(key, found.drop_first(1))
					}
					_ => {}
				}
			}
		}
	}
	$pairs
}

## The owner of an item as an item of the old file.
OldOwner : [TopOwner, OwnedBy(U64), NoOwner]

old_owner : Row -> OldOwner
old_owner = |r|
	match r.item.owner {
		Top => TopOwner
		Owner(o) => OwnedBy(o)
	}

new_owner : Row, List(Match) -> OldOwner
new_owner = |r, old_of|
	match r.item.owner {
		Top => TopOwner
		Owner(o) =>
			match old_of.get(o) {
				Ok(Match(n)) => OwnedBy(n)
				_ => NoOwner
			}
	}

code_key : Row, Where, OldOwner -> Str
code_key = |r, where_, owner|
	match owner {
		OwnedBy(o) if where_ == SameOwner => "${o.to_str()} ${r.key}"
		_ if where_ == SameOwner => "top ${r.key}"
		_ => r.key
	}

## Joins items whose code is alike. An item of another owner must be more alike.
by_likeness : Side, Side, Pairs, Where -> Pairs
by_likeness = |a, b, start, where_| {
	least = if (where_ == SameOwner) 50 else 70
	free = free_rows(a, start.new_of).keep_if(|r| r.item.piece.kind != Else or where_ == SameOwner)
	var $pairs = start
	for row in free_rows(b, start.old_of) {
		owner = new_owner(row, $pairs.old_of)
		new_of = $pairs.new_of
		alike = free.keep_if(|r| r.kind == row.kind and is_free(new_of, r.index) and (where_ == AnyOwner or (owner != NoOwner and old_owner(r) == owner))).take_first(most_compared)
		best = alike.fold(
			{ percent: least - 1, row: no_row },
			|found, r| {
				percent = likeness(r.words, row.words)
				if (percent > found.percent) { percent, row: r } else found
			},
		)
		$pairs = if (best.percent >= least) join($pairs, best.row, row) else $pairs
	}
	$pairs
}

## A limit for files with thousands of changed items, where each one is compared with each.
most_compared : U64
most_compared = 200

## The percentage of the words that both have.
likeness : List(Str), List(Str) -> U64
likeness = |a, b| {
	longest = max(a.len(), b.len())
	if longest == 0 {
		100
	} else {
		start = same_start(a, b)
		var $rest = b.drop_first(start)
		var $same = start
		for word in a.drop_first(start) {
			match $rest.find_first_index(|w| w == word) {
				Ok(i) => {
					$rest = $rest.drop_at(i)
					$same = $same + 1
				}
				Err(_) => {}
			}
		}
		100 * $same // longest
	}
}

same_start : List(Str), List(Str) -> U64
same_start = |a, b| {
	end = min(a.len(), b.len())
	var $i = 0
	while $i < end and a.get($i) == b.get($i) {
		$i = $i + 1
	}
	$i
}

is_moved : Pair, List(Match) -> Bool
is_moved = |pair, new_of|
	match (pair.old.item.owner, pair.new.item.owner) {
		(Top, Top) => False
		(Owner(a), Owner(b)) => new_of.get(a) != Ok(Match(b))
		_ => True
	}

top_label : Str
top_label = "(column 0)"

owner_label : Side, Row -> Str
owner_label = |s, row|
	match row.item.owner {
		Top => top_label
		Owner(o) => Words.label(s.doc, row_at(s, o).item)
	}

## The items that are not in the longest list of siblings that kept their order.
out_of_order : List(Pair) -> List(Pair)
out_of_order = |pairs| {
	groups = pairs.fold(
		{ order: [], pairs: Dict.empty() },
		|g, p| {
			owner =
				match p.new.item.owner {
					Owner(o) => o
					Top => 0
				}
			match g.pairs.get(owner) {
				Ok(list) => { ..g, pairs: g.pairs.insert(owner, list.append(p)) }
				Err(_) => { order: g.order.append(owner), pairs: g.pairs.insert(owner, [p]) }
			}
		},
	)
	groups.order.map(|o| without_longest(groups.pairs.get(o) ?? [])).fold([], List.concat)
}

without_longest : List(Pair) -> List(Pair)
without_longest = |pairs| {
	olds = pairs.map(|p| p.old.index)
	if is_rising(olds) {
		[]
	} else {
		# For each item: the length of the longest rising list that ends with it, and the item before it.
		var $lengths = []
		var $befores = []
		var $best = 0
		var $i = 0
		for old in olds {
			var $length = 1
			var $before = None
			var $j = 0
			while $j < $i {
				if (olds.get($j) ?? 0) < old and ($lengths.get($j) ?? 0) + 1 > $length {
					$length = ($lengths.get($j) ?? 0) + 1
					$before = Match($j)
				}
				$j = $j + 1
			}
			$lengths = $lengths.append($length)
			$befores = $befores.append($before)
			$best = if ($length > ($lengths.get($best) ?? 0)) $i else $best
			$i = $i + 1
		}
		var $stays = List.repeat(False, pairs.len())
		var $at = Match($best)
		while $at != None {
			i =
				match $at {
					Match(n) => n
					None => 0
				}
			$stays = $stays.set(i, True) ?? []
			$at = $befores.get(i) ?? None
		}
		stays = $stays
		pairs.map_with_index(|p, i| if (stays.get(i) == Ok(True)) Err(Stays) else Ok(p)).keep_oks(|p| p)
	}
}

is_rising : List(U64) -> Bool
is_rising = |list| List.map2(list, list.drop_first(1), |a, b| a < b).all(|ok| ok)

## The code between the first and the last word that differ.
difference : Side, Side, Pair -> { from : Str, to : Str }
difference = |a, b, pair| {
	old = pair.old.words
	new = pair.new.words
	start = same_start(old, new)
	most = min(old.len(), new.len()) - start
	var $end = 0
	while $end < most and old.get(old.len() - 1 - $end) == new.get(new.len() - 1 - $end) {
		$end = $end + 1
	}
	end = $end
	from = |s, row| Words.short(Words.part(s.doc, row.item, start, row.words.len() - end), 60)
	{ from: from(a, pair.old), to: from(b, pair.new) }
}

## The items with no partner whose owner has one, with the number of such items that they own.
alone : Side, List(Match) -> List({ row : Row, owned : U64 })
alone = |s, matches| {
	is_owned_by_alone = |r|
		match r.item.owner {
			Owner(o) => is_free(matches, o)
			Top => False
		}
	s.rows.keep_if(|r| is_free(matches, r.index) and !is_owned_by_alone(r)).map(
		|r| {
			below = s.rows.keep_if(|x| x.index > r.index and x.index < r.item.next)
			{ row: r, owned: below.count_if(|x| is_free(matches, x.index)) }
		},
	)
}

compare : Str, Str -> Str
compare = |a, b| Diff.text(Diff.changes(Doc.read(a), Doc.read(b)))

expect compare("a = f(1)\n\tb = g(1)\n\t\tc = h(1)\n", "# new\na = f(1)\n\n\tb = g( 1, )\n\t\tc = h(1)\n") == ""
expect compare("a = f(1)\n\tb = g(1)\n\t\tc = h(1)\n\t\t\th(2)\n", "a = f(1)\n\tb = g(1)\n\tc = h(1)\n\t\th(2)\n") == "owner    3 -> 3  c: b -> a\n"
expect compare("a = f(1)\n\tb = g(1)\n\tc = h(1)\n", "a = f(1)\n\tb = g(1)\nc = h(1)\n") == "owner    3 -> 3  c: a -> (column 0)\n"
expect compare("a = f(1)\n\tg(1).at(2, 3)\n\tg(1).at(2, 4)\n", "a = f(1)\n\tg(1).at(2, 4)\n\tg(1).at(5, 3)\n\t\th(2)\n\t\t\th(3)\n") == "order    2 -> 3  g(1).at(5, 3)\nchanged  2 -> 3  g(1).at(5, 3): 2 -> 5\nadded    - -> 4  h(2) (with 1 below it), in g(1).at(5, 3)\n"
expect compare("a = f(1)\n\tg(1)\n\tg(2)\n\tg(3)\n", "a = f(1)\n\tg(3)\n\tg(1)\n\tb = g(2)\n") == "order    4 -> 2  g(3)\nname     3 -> 4  b: (no name) -> b\n"
# An equal item stays with its owner, and an item with other code is a new one.
expect compare("a = f(1)\n\tp = f(2)\n\t\tg(1)\n\tq = f(3)\n\t\tg(1)\n", "a = f(1)\n\tp = f(2)\n\tq = f(3)\n\t\tg(1)\n") == "removed  3 -> -  g(1)\n"
expect compare("a = f(1)\n\tg(1)\n", "a = f(1)\n\tB.ball(2, 3)\n") == "added    - -> 2  B.ball(2, 3), in a\nremoved  2 -> -  g(1)\n"

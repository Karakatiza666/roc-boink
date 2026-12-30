import Doc
import Lex
import Words

## Forms in a `.rocl` file that compile and that nobody means.
##
## `turn` before `at` on a prefab: a place that the definition of the prefab gave does not turn with
## the new place. This is the rule L8 of the package `lint` of rocconstein, which reads Roc files.
## A comment `# lint: ok, WHY` on the line or on the line above takes the warning away.
Lint :: [].{

	## Another file whose prefabs this file can use, by its module: `Props.hut(3)`.
	Other : { module : Str, doc : Doc }

	warnings : Doc, List(Other) -> List(Doc.Error)
	warnings = |doc, others| {
		prefabs = others.fold(placed_prefabs(doc), |set, o| placed_prefabs(o.doc).keys().fold(set, |s, name| s.insert("${o.module}.${name}", {})))
		Doc.items(doc).map(|item| in_item(doc, item, prefabs)).fold([], List.concat)
	}
}

Prefabs : Dict(Str, {})

## A call of a method in a chain: its name and its token.
Call : { name : Str, at : Lex.Token }

token : List(Lex.Token), U64 -> Lex.Token
token = |tokens, i| tokens.get(i) ?? { kind: Comment, at: 0, len: 0, depth: 0 }

code : Doc, Doc.Item, U64 -> List(Lex.Token)
code = |doc, item, from| Words.tokens(Doc.bytes(doc), item.at + from, item.at + item.piece.end).keep_if(|t| t.kind != Comment)

text : Doc, Lex.Token -> Str
text = |doc, t| Str.from_utf8_lossy(Lex.bytes(Doc.bytes(doc), t))

is_dot : Doc, Lex.Token -> Bool
is_dot = |doc, t| t.kind == Op and Lex.bytes(Doc.bytes(doc), t) == ['.']

## The definitions at column 0 that give their outer thing a place with `at`. One prefab can be made
## from another, so this looks until it finds no more.
placed_prefabs : Doc -> Prefabs
placed_prefabs = |doc| {
	definitions = Doc.items(doc).keep_if(|i| i.piece.kind == Define)
	var $prefabs = Dict.empty()
	var $before = 1
	while $prefabs.len() != $before {
		$before = $prefabs.len()
		for item in definitions {
			$prefabs = if (is_placed(doc, code(doc, item, item.piece.body), $prefabs)) $prefabs.insert(item.piece.name, {}) else $prefabs
		}
	}
	$prefabs
}

is_placed : Doc, List(Lex.Token), Prefabs -> Bool
is_placed = |doc, tokens, prefabs| {
	# The first chain of the body makes the outer thing.
	starts = tokens.map_with_index(
		|t, i|
			if t.kind == Word and prefabs.contains(text(doc, t)) {
				Ok({ i, is_prefab: True })
			} else if t.kind == Upper and is_dot(doc, token(tokens, i + 1)) {
				Ok({ i: i + 2, is_prefab: False })
			} else {
				Err(NoStart)
			},
	).keep_oks(|s| s)
	match starts.first() {
		Err(_) => False
		# The group that `copies` makes has no place.
		Ok(s) => chain(doc, tokens, s.i).fold(s.is_prefab, |placed, call| call.name == "at" or (placed and call.name != "copies"))
	}
}

## The method calls after the name or the call at the token `start`.
chain : Doc, List(Lex.Token), U64 -> List(Call)
chain = |doc, tokens, start| {
	var $calls = []
	var $i = if (token(tokens, start + 1).kind == Open) after_call(tokens, start + 1) else start + 1
	while is_dot(doc, token(tokens, $i)) and token(tokens, $i + 2).kind == Open {
		name = token(tokens, $i + 1)
		$calls = $calls.append({ name: text(doc, name), at: name })
		$i = after_call(tokens, $i + 2)
	}
	$calls
}

## The token behind the bracket that closes the one at `open`.
after_call : List(Lex.Token), U64 -> U64
after_call = |tokens, open| {
	depth = token(tokens, open).depth
	var $i = open + 1
	while $i < tokens.len() and !(token(tokens, $i).kind == Close and token(tokens, $i).depth == depth) {
		$i = $i + 1
	}
	$i + 1
}

in_item : Doc, Doc.Item, Prefabs -> List(Doc.Error)
in_item = |doc, item, prefabs|
	if prefabs.is_empty() or item.piece.kind == Rest {
		[]
	} else {
		tokens = code(doc, item, item.piece.expr)
		tokens.map_with_index(|_, i| early_turn(doc, tokens, i, prefabs)).keep_oks(|t| t).keep_if(|t| !is_allowed(doc, t.at)).map(|t| warning(doc, item, t))
	}

## The `turn` of a chain that starts at the token `i` with a prefab and has an `at` after it.
early_turn : Doc, List(Lex.Token), U64, Prefabs -> Try({ at : U64, prefab : Str }, [NoTurn])
early_turn = |doc, tokens, i, prefabs| {
	t = token(tokens, i)
	name =
		if t.kind != Word {
			""
		} else if i >= 2 and is_dot(doc, token(tokens, i.minus_saturated(1))) {
			"${text(doc, token(tokens, i.minus_saturated(2)))}.${text(doc, t)}"
		} else {
			text(doc, t)
		}
	if name != "" and prefabs.contains(name) {
		calls = chain(doc, tokens, i)
		match calls.find_first_index(|c| c.name == "turn") {
			Ok(n) if calls.drop_first(n).any(|c| c.name == "at") => Ok({ at: calls.get(n).map_ok(|c| c.at.at) ?? 0, prefab: name })
			_ => Err(NoTurn)
		}
	} else {
		Err(NoTurn)
	}
}

warning : Doc, Doc.Item, { at : U64, prefab : Str } -> Doc.Error
warning = |doc, item, t| {
	place = Doc.place(doc, item, t.at - item.at)
	{
		line: place.line,
		col: place.col,
		len: 4,
		title: "`turn` BEFORE `at`",
		text: "A place that the definition of `${t.prefab}` gave does not turn with the new place. Write `at` first: `${t.prefab}(..).at(x, y, z).turn(axis, angle)`.",
	}
}

## Whether the line of the byte `at` or the line above has the comment `# lint: ok`.
is_allowed : Doc, U64 -> Bool
is_allowed = |doc, at| {
	src = Doc.bytes(doc)
	start = line_start(src, at)
	above = line_start(src, start.minus_saturated(1))
	Str.from_utf8_lossy(src.sublist({ start: above, len: Lex.line_end(src, at).end - above })).contains("# lint: ok")
}

line_start : List(U8), U64 -> U64
line_start = |src, at| {
	var $i = at
	while $i > 0 and src.get($i - 1) != Ok('\n') {
		$i = $i - 1
	}
	$i
}

test_file : Str
test_file =
	\\hut = |h| Thing.wall(2, h, 2).at(0, h, 0)
	\\	Thing.spawn(1)
	\\big = |h| hut(2 * h)
	\\row = |h| hut(h).copies(3, (1, 0, 0))
	\\yard = Level.new({})
	\\	hut(1).at(1, 0, 0).turn(Y, 1)
	\\	hut(1)
	\\			.turn(Y, 1) # why
	\\			.at(1, 0, 0)
	\\	big(1).paint(2).turn(Y, 1).at(1, 0, 0)
	\\	row(1).turn(Y, 1).at(1, 0, 0)
	\\	Thing.wall(1, 1, 1).turn(Y, 1).at(1, 0, 0)
	\\	# lint: ok, it stands on a slope
	\\	hut(1).turn(Y, 1).at(1, 0, 0)
	\\	Props.hut(1).turn(Y, 1).at(1, 0, 0)
	\\small = |h| tiny(h)
	\\tiny = |h| hut(h)
	\\last = small(1).turn(Y, 1).at(1, 0, 0)

expect Lint.warnings(Doc.read(test_file), []).map(|w| (w.line, w.col)) == [(8, 5), (10, 18), (18, 17)]
expect Lint.warnings(Doc.read(test_file), [{ module: "Props", doc: Doc.read(test_file) }]).map(|w| w.line) == [8, 10, 15, 18]

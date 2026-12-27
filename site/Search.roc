## The state of the search, a field of the layout's model. www/search.js has the index and matches:
## the app sends it the query on the port `search`, and it answers on the port of that name with
##
##   STATUS \n QUERY { \n href \t group \t title \t heading \t text }
##
## STATUS is `loading`, `failed` or `done`, or `leave` when the focus left the search. In the last
## three fields, `\u(2)` and `\u(3)` are around a match.
Search :: {}.{
	Part : { id : U64, text : Str, marked : Bool }

	Hit : { href : Str, group : Str, title : List(Part), heading : List(Part), text : List(Part) }

	## `open`: the list shows for a query that is not empty. `shut`: Escape closed the search field
	## of the narrow header (app.css). `at`: the chosen result.
	State : { query : Str, shut : Bool, open : Bool, status : [Waiting, Loading, Failed, Done], hits : List(Hit), at : U64 }

	rest : State
	rest = { query: "", shut: Bool.False, open: Bool.False, status: Waiting, hits: [], at: 0 }

	shown : State -> Bool
	shown = |s| s.open and s.query.trim() != ""

	## The id of the chosen result, `""` when there is none.
	chosen : State -> Str
	chosen = |s| if (shown(s) and s.status == Done and !s.hits.is_empty()) "search-hit-${s.at.to_str()}" else ""

	## A menu of the header opens: the list goes.
	hide : State -> State
	hide = |s| { ..s, open: Bool.False }

	## The field has another text.
	typed : State -> State
	typed = |s| { ..s, open: Bool.True, shut: Bool.False, at: 0 }

	## A key of the field. The arrows go around the list. Escape empties and closes the search.
	key : State, Str -> State
	key = |s, name| {
		n = s.hits.len()
		if name == "Escape" {
			{ ..rest, shut: Bool.True }
		} else if (name == "ArrowDown" or name == "ArrowUp") and n > 0 {
			step = if (name == "ArrowDown") 1 else n - 1
			# The first arrow after the list was closed opens it where it was.
			at = if (s.open) (s.at + step) % n else s.at
			{ ..s, at, open: Bool.True, shut: Bool.False }
		} else {
			s
		}
	}

	## A message of search.js. An answer to an earlier query changes nothing.
	receive : State, Str -> State
	receive = |s, message| {
		lines = message.split_on("\n")
		word = lines.first() ?? ""
		if word == "leave" {
			{ ..s, open: Bool.False }
		} else if (lines.get(1) ?? "") != s.query {
			s
		} else if word == "done" {
			{ ..s, status: Done, hits: lines.drop_first(2).map(hit), at: 0 }
		} else {
			{ ..s, status: if (word == "failed") Failed else Loading, hits: [], at: 0 }
		}
	}
}

hit : Str -> Search.Hit
hit = |line| {
	cols = line.split_on("\t")
	col = |i| cols.get(i) ?? ""
	{ href: col(0), group: col(1), title: parts(col(2)), heading: parts(col(3)), text: parts(col(4)) }
}

## A text with marks as its runs.
parts : Str -> List(Search.Part)
parts = |text| {
	runs = text.split_on("\u(2)")
	first = { text: runs.first() ?? "", marked: Bool.False }
	rest = runs.drop_first(1).join_map(|run| {
		ends = run.split_on("\u(3)")
		[{ text: ends.first() ?? "", marked: Bool.True }, { text: ends.get(1) ?? "", marked: Bool.False }]
	})
	[first].concat(rest).keep_if(|r| r.text != "").map_with_index(|r, id| { id, text: r.text, marked: r.marked })
}

expect parts("a \u(2)b\u(3) c") == [{ id: 0, text: "a ", marked: Bool.False }, { id: 1, text: "b", marked: Bool.True }, { id: 2, text: " c", marked: Bool.False }]
expect Search.receive(Search.typed({ ..Search.rest, query: "a" }), "done\nb\n/x\tg\tt\th\tx").hits == []
expect Search.receive(Search.typed({ ..Search.rest, query: "a" }), "done\na\n/x\tg\tt\th\tx").hits.map(|h| h.href) == ["/x"]
expect Search.key({ ..Search.rest, query: "a" }, "Escape").query == ""

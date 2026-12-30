import Io

## SQLite, over the `Io` kinds 220 to 226. The host runs each database on its own thread, so
## the app never waits on the UI thread: every call runs in a task and takes its `io`. A host
## that has no SQLite answers `NotHere` with the reason.
##
## The requests of the host (values and pages: `hostlib/sqlite/wire.zig`):
##
## | Kind | Call | `num` | `text` | `bytes` |
## |---|---|---|---|---|
## | 220 | open | the picked file, else 0 | `memory`, `data\tNAME` or `picked` | the mark of `boink build` |
## | 221 | exec | database | the SQL | the parameters |
## | 222 | query | database | the SQL | the parameters |
## | 223 | next page | database | the cursor | |
## | 224 | begin | database | | |
## | 225 | end | database | `commit` or `rollback` | |
## | 226 | close | database | | |
Sqlite :: [].{

	## An open database. It closes when the scope that opened it ends, or at `close!`.
	Db :: { id : U64 }

	## A value of a parameter or of a column. A `Real` that is NaN is refused by the host.
	Value : [Null, Int(I64), Real(F64), Text(Str), Blob(List(U8))]

	## Where the database is. `AppData(name)` is a file `name` (not a path) in the folder of
	## the app's data, made when it is missing. `Picked(id)` is a file that the user picked
	## (`Io.FileInfo.id`). `Memory` ends with the database.
	Place : [AppData(Str), Picked(U32), Memory]

	## `NotGranted` the app or this `Io` may not use SQLite, `NotHere` this host has no
	## SQLite (the reason), `Gone` the database was closed, `Busy` another program holds
	## the file locked, `Constraint` a `UNIQUE`, `NOT NULL`, foreign key or check failed,
	## `Sql` a bad statement or wrong parameters, `Failed` anything else (the reason).
	Err : [NotGranted, NotHere(Str), Gone, Busy, Constraint(Str), Sql(Str), Failed(Str), Canceled]

	## One row of a query. Read it with `int`, `real`, `text` and `blob`.
	Row :: { names : List(Str), values : List(Sqlite.Value) }

	## Why a column of a row could not be read: no column has the name, the value is `Null`,
	## or it has another type.
	RowErr : [NoColumn(Str), IsNull(Str), WrongType(Str)]

	## Open the database at `place`. Foreign keys are checked.
	open! : Io(s), Sqlite.Place => Try(Sqlite.Db, Sqlite.Err)
	open! = |io, place| {
		(num, request) = place_request(place)?
		a = io.op!(220, num, request, open_mark.to_utf8())
		ok(a)?
		Ok({ id: a.num })
	}

	## Run `sql` to its end. With more than one statement, `params` must be empty.
	## `changes` is the count of rows that the last statement changed, `last_id` the row id
	## of the last insert.
	exec! : Io(s), Sqlite.Db, Str, List(Sqlite.Value) => Try({ changes : U64, last_id : I64 }, Sqlite.Err)
	exec! = |io, db, sql, params| {
		a = io.op!(221, db.id, sql, encode(params))
		ok(a)?
		Ok({ changes: a.num, last_id: le_u64(a.body).to_i64_wrap() })
	}

	## Run the query `sql` (one statement) and read every row with `decode`. A large result
	## comes from the host in pages; `query!` reads all of them before it calls `decode`.
	query! : Io(s), Sqlite.Db, Str, List(Sqlite.Value), (Sqlite.Row -> Try(a, Sqlite.RowErr)) => Try(List(a), [Row(Sqlite.RowErr), NotGranted, NotHere(Str), Gone, Busy, Constraint(Str), Sql(Str), Failed(Str), Canceled])
	query! = |io, db, sql, params, decode| {
		rows = all_rows!(io, db, sql, params)?
		var $items = List.with_capacity(rows.len())
		for row in rows {
			match decode(row) {
				Ok(item) => {
					$items = $items.append(item)
				}
				Err(e) => return Err(Row(e))
			}
		}
		Ok($items)
	}

	## Call `each!` for every row of the query `sql`, one page at a time, so a large result
	## is never all in memory. An error of the database is `Sql` with its description. An
	## error of `each!` ends the loop.
	each! : Io(s), Sqlite.Db, Str, List(Sqlite.Value), (Sqlite.Row, Io(s) => Try({}, [Canceled, Sql(Str), ..e])) => Try({}, [Canceled, Sql(Str), ..e])
	each! = |io, db, sql, params, body!| {
		var $answer = io.op!(222, db.id, sql, encode(params))
		var $more = Bool.True
		while $more {
			page = match read_page($answer) {
				Ok(p) => p
				Err(Canceled) => return Err(Canceled)
				Err(e) => return Err(Sql(Sqlite.describe(e)))
			}
			for row in page.rows {
				match body!(row, io) {
					Ok({}) => {}
					Err(e) => {
						skip_pages!(io, db, page.cursor)
						return Err(e)
					}
				}
			}
			$more = page.cursor != 0
			if $more {
				$answer = next_page!(io, db, page.cursor)
			}
		}
		Ok({})
	}

	## Run `body!` in one transaction: `COMMIT` when it gives `Ok`, `ROLLBACK` when it gives
	## an error or the task is canceled. The statements of other tasks wait until the end, so
	## run every statement with the `io` that `body!` gets, not from a task that it starts.
	## A transaction in a transaction is an error. A failure of `BEGIN` or `COMMIT` is `Sql`
	## with its description.
	transaction! : Io(s), Sqlite.Db, (Io(s) => Try(a, [Canceled, Sql(Str), ..e])) => Try(a, [Canceled, Sql(Str), ..e])
	transaction! = |io, db, body!| {
		match begin!(io, db) {
			Ok({}) => {}
			Err(Canceled) => return Err(Canceled)
			Err(e) => return Err(Sql(Sqlite.describe(e)))
		}
		match body!(io) {
			Ok(value) =>
				match end!(io, db, Commit) {
					Ok({}) => Ok(value)
					Err(Canceled) => Err(Canceled)
					Err(e) => Err(Sql(Sqlite.describe(e)))
				}
			Err(e) => {
				# The error of the body is the one to report.
				_ = end!(io, db, Rollback)
				Err(e)
			}
		}
	}

	## Bring the schema up to date. `scripts` are numbered from 1 by their place in the list;
	## each script above the database's `PRAGMA user_version` runs, and the version becomes
	## the count of scripts, all in one transaction. A database that is newer than the list
	## is left as it is. A script must not have `BEGIN` or `COMMIT`.
	migrate! : Io(s), Sqlite.Db, List(Str) => Try({}, Sqlite.Err)
	migrate! = |io, db, scripts| {
		begin!(io, db)?
		match run_migrations!(io, db, scripts) {
			Ok({}) => end!(io, db, Commit)
			Err(e) => {
				_ = end!(io, db, Rollback)
				Err(e)
			}
		}
	}

	## Close the database after the statements before it. The end of the scope that opened it
	## closes it too.
	close! : Io(s), Sqlite.Db => {}
	close! = |io, db| {
		_ = io.op!(226, db.id, "", [])
		{}
	}

	## The `Int` of the column `name`.
	int : Sqlite.Row, Str -> Try(I64, Sqlite.RowErr)
	int = |row, name|
		match column(row, name)? {
			Int(n) => Ok(n)
			Null => Err(IsNull(name))
			_ => Err(WrongType(name))
		}

	## The `Real` of the column `name`.
	real : Sqlite.Row, Str -> Try(F64, Sqlite.RowErr)
	real = |row, name|
		match column(row, name)? {
			Real(x) => Ok(x)
			Null => Err(IsNull(name))
			_ => Err(WrongType(name))
		}

	## The `Text` of the column `name`.
	text : Sqlite.Row, Str -> Try(Str, Sqlite.RowErr)
	text = |row, name|
		match column(row, name)? {
			Text(s) => Ok(s)
			Null => Err(IsNull(name))
			_ => Err(WrongType(name))
		}

	## The `Blob` of the column `name`.
	blob : Sqlite.Row, Str -> Try(List(U8), Sqlite.RowErr)
	blob = |row, name|
		match column(row, name)? {
			Blob(bytes) => Ok(bytes)
			Null => Err(IsNull(name))
			_ => Err(WrongType(name))
		}

	## For a column that can be `Null`: `Sqlite.maybe(Sqlite.text(row, "note"))` gives
	## `None` for `Null` and `Some` for a text. Other errors stay.
	maybe : Try(a, Sqlite.RowErr) -> Try([Some(a), None], Sqlite.RowErr)
	maybe = |result|
		match result {
			Ok(value) => Ok(Some(value))
			Err(IsNull(_)) => Ok(None)
			Err(e) => Err(e)
		}

	## An English line for a banner or a log.
	describe : Sqlite.Err -> Str
	describe = |err|
		match err {
			NotGranted => "Sqlite is not granted"
			NotHere(why) => "Sqlite is not on this platform: ${why}"
			Gone => "the database is closed"
			Busy => "the database is locked by another program"
			Constraint(why) => "constraint failed: ${why}"
			Sql(why) => "bad SQL: ${why}"
			Failed(why) => "Sqlite failed: ${why}"
			Canceled => "canceled"
		}
}

# A mark that `boink build` finds in the program, at least 24 bytes so that it is not a small
# string.
open_mark : Str
open_mark = "boink:core.Sqlite.open.mark"

# `num` and `text` of kind 220. An `AppData` name is a file name: a path could leave the folder.
place_request : Sqlite.Place -> Try((U64, Str), Sqlite.Err)
place_request = |place|
	match place {
		Memory => Ok((0, "memory"))
		Picked(id) => Ok((id.to_u64(), "picked"))
		AppData(name) =>
			if name == "" or name == "." or name == ".." or name.contains("/") or name.contains("\\") or name.contains("\u(0)") {
				Err(Failed("AppData takes a file name, not a path: ${name}"))
			} else {
				Ok((0, "data\t${name}"))
			}
	}

# The result of an answer's status. Status 6 has the text `class\tmessage`.
ok : Io.Answer -> Try({}, Sqlite.Err)
ok = |a|
	match a.status {
		200 => Ok({})
		2 => Err(Canceled)
		# A refusal of `Io.restrict` or of the grants.
		3 if a.text.starts_with("denied:") or a.text.starts_with("not granted:") => Err(NotGranted)
		# Status 0 is the answer of a host that does not know the kind.
		0 | 3 => Err(NotHere(a.text))
		4 => Err(Gone)
		6 => Err(class_error(a.text))
		_ => Err(Failed(a.text))
	}

class_error : Str -> Sqlite.Err
class_error = |text| {
	{ before, after } = text.split_first("\t") ?? { before: "failed", after: text }
	match before {
		"busy" => Busy
		"constraint" => Constraint(after)
		"sql" => Sql(after)
		_ => Failed(after)
	}
}

# The page of a kind 222 or 223 answer: `num` is the cursor, 0 after the last page.
read_page : Io.Answer -> Try({ rows : List(Sqlite.Row), cursor : U64 }, Sqlite.Err)
read_page = |a| {
	ok(a)?
	rows = decode_page(a.body).map_err(|_| Failed("the host sent a page that cannot be read"))?
	Ok({ rows, cursor: a.num })
}

next_page! : Io(s), Sqlite.Db, U64 => Io.Answer
next_page! = |io, db, cursor| io.op!(223, db.id, cursor.to_str(), [])

# The host ends a cursor only at its last page or at the end of the task, so a loop that stops
# early reads the rest and drops it.
skip_pages! : Io(s), Sqlite.Db, U64 => {}
skip_pages! = |io, db, cursor| {
	var $cursor = cursor
	while $cursor != 0 {
		a = next_page!(io, db, $cursor)
		$cursor = if (a.status == 200) a.num else 0
	}
}

all_rows! : Io(s), Sqlite.Db, Str, List(Sqlite.Value) => Try(List(Sqlite.Row), Sqlite.Err)
all_rows! = |io, db, sql, params| {
	first = read_page(io.op!(222, db.id, sql, encode(params)))?
	var $rows = first.rows
	var $cursor = first.cursor
	while $cursor != 0 {
		page = read_page(next_page!(io, db, $cursor))?
		$rows = $rows.concat(page.rows)
		$cursor = page.cursor
	}
	Ok($rows)
}

begin! : Io(s), Sqlite.Db => Try({}, Sqlite.Err)
begin! = |io, db| ok(io.op!(224, db.id, "", []))

end! : Io(s), Sqlite.Db, [Commit, Rollback] => Try({}, Sqlite.Err)
end! = |io, db, how| {
	word = match how {
		Commit => "commit"
		Rollback => "rollback"
	}
	ok(io.op!(225, db.id, word, []))
}

# The scripts above the database's version, then the new version. Inside a transaction.
run_migrations! : Io(s), Sqlite.Db, List(Str) => Try({}, Sqlite.Err)
run_migrations! = |io, db, scripts| {
	version = user_version!(io, db)?
	count = scripts.len()
	if version >= count {
		return Ok({})
	}
	for script in scripts.drop_first(version) {
		_ = Sqlite.exec!(io, db, script, [])?
	}
	_ = Sqlite.exec!(io, db, "PRAGMA user_version = ${count.to_str()}", [])?
	Ok({})
}

user_version! : Io(s), Sqlite.Db => Try(U64, Sqlite.Err)
user_version! = |io, db| {
	rows = all_rows!(io, db, "PRAGMA user_version", [])?
	first = rows.first().map_err(|_| Failed("PRAGMA user_version gave no row"))?
	version = Sqlite.int(first, "user_version").map_err(|_| Failed("PRAGMA user_version is not a number"))?
	Ok(version.to_u64_wrap())
}

column : Sqlite.Row, Str -> Try(Sqlite.Value, Sqlite.RowErr)
column = |row, name| {
	at = row.names.find_first_index(|n| n == name).map_err(|_| NoColumn(name))?
	row.values.get(at).map_err(|_| NoColumn(name))
}

# ------------------------------------------------------------ the wire

# Parameters: the values back to back.
encode : List(Sqlite.Value) -> List(U8)
encode = |values| values.fold([], encode_value)

encode_value : List(U8), Sqlite.Value -> List(U8)
encode_value = |out, value|
	match value {
		Null => out.append(0)
		Int(n) => put_le(out.append(1), n.to_u64_wrap(), 8)
		Real(x) => put_le(out.append(2), x.to_bits(), 8)
		Text(s) => put_sized(out.append(3), s.to_utf8())
		Blob(bytes) => put_sized(out.append(4), bytes)
	}

# `count` bytes of `n`, little-endian.
put_le : List(U8), U64, U64 -> List(U8)
put_le = |out, n, count| {
	var $out = out
	var $rest = n
	var $left = count
	while $left > 0 {
		$out = $out.append($rest.bitwise_and(0xFF).to_u8_wrap())
		$rest = $rest // 256
		$left = $left - 1
	}
	$out
}

put_sized : List(U8), List(U8) -> List(U8)
put_sized = |out, bytes| put_le(out, bytes.len(), 4).concat(bytes)

le_u64 : List(U8) -> U64
le_u64 = |bytes| bytes.fold_rev(0, |b, acc| acc * 256 + b.to_u64())

# A page: the column count, the names, then the values row by row.
decode_page : List(U8) -> Try(List(Sqlite.Row), [BadPage])
decode_page = |bytes| {
	count = take(bytes, 4)?
	var $rest = count.rest
	var $names = []
	var $left = le_u64(count.taken)
	while $left > 0 {
		name = take_sized($rest)?
		$names = $names.append(Str.from_utf8_lossy(name.taken))
		$rest = name.rest
		$left = $left - 1
	}
	var $values = []
	while !$rest.is_empty() {
		value = take_value($rest)?
		$values = $values.append(value.value)
		$rest = value.rest
	}
	width = $names.len()
	whole_rows = if (width == 0) $values.is_empty() else $values.len() % width == 0
	if !whole_rows {
		return Err(BadPage)
	}
	var $rows = []
	var $start = 0
	while $start < $values.len() {
		$rows = $rows.append({ names: $names, values: $values.sublist({ start: $start, len: width }) })
		$start = $start + width
	}
	Ok($rows)
}

take : List(U8), U64 -> Try({ taken : List(U8), rest : List(U8) }, [BadPage])
take = |bytes, count|
	if bytes.len() < count {
		Err(BadPage)
	} else {
		Ok({ taken: bytes.take_first(count), rest: bytes.drop_first(count) })
	}

take_sized : List(U8) -> Try({ taken : List(U8), rest : List(U8) }, [BadPage])
take_sized = |bytes| {
	length = take(bytes, 4)?
	take(length.rest, le_u64(length.taken))
}

take_value : List(U8) -> Try({ value : Sqlite.Value, rest : List(U8) }, [BadPage])
take_value = |bytes| {
	tag = take(bytes, 1)?
	match tag.taken {
		[0] => Ok({ value: Null, rest: tag.rest })
		[1] => take(tag.rest, 8).map_ok(|n| { value: Int(le_u64(n.taken).to_i64_wrap()), rest: n.rest })
		[2] => take(tag.rest, 8).map_ok(|n| { value: Real(F64.from_bits(le_u64(n.taken))), rest: n.rest })
		[3] => take_sized(tag.rest).map_ok(|s| { value: Text(Str.from_utf8_lossy(s.taken)), rest: s.rest })
		[4] => take_sized(tag.rest).map_ok(|b| { value: Blob(b.taken), rest: b.rest })
		_ => Err(BadPage)
	}
}

# ------------------------------------------------------------ expects

# Int64 limits, a negative zero, non-ASCII and empty texts and blobs, byte for byte.
expect {
	values = [Null, Int(-9223372036854775808), Int(9223372036854775807), Real(-0.0), Text("héllo"), Text(""), Blob([0, 255]), Blob([])]
	bytes = encode(values)
	page = [1, 0, 0, 0, 1, 0, 0, 0, 'v'].concat(bytes)
	match decode_page(page) {
		Ok(rows) => rows.len() == 8 and encode(rows.fold([], |all, r| all.concat(r.values))) == bytes
		Err(BadPage) => Bool.False
	}
}

# The layout of each type, as `wire.zig` reads it.
expect encode([Null, Int(1), Text("a")]) == [0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 3, 1, 0, 0, 0, 'a']
expect encode([Int(-2)]) == [1, 254, 255, 255, 255, 255, 255, 255, 255]
expect encode([Real(1.5)]) == [2, 0, 0, 0, 0, 0, 0, 248, 63]
expect encode([Blob([9, 8])]) == [4, 2, 0, 0, 0, 9, 8]

# A page: two columns, two rows.
expect {
	page = [2, 0, 0, 0, 1, 0, 0, 0, 'a', 1, 0, 0, 0, 'b', 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 3, 1, 0, 0, 0, 'x', 0]
	match decode_page(page) {
		Ok([first, second]) => Sqlite.int(first, "a") == Ok(1) and Sqlite.maybe(Sqlite.text(first, "b")) == Ok(None) and Sqlite.text(second, "a") == Ok("x")
		_ => Bool.False
	}
}

# No rows, and a page of no columns.
expect decode_page([1, 0, 0, 0, 1, 0, 0, 0, 'a']).map_ok(List.len) == Ok(0)
expect decode_page([0, 0, 0, 0]).map_ok(List.len) == Ok(0)

# A cut page, a bad tag, half a row and a value without a column.
expect {
	bad = [[], [1, 0, 0], [1, 0, 0, 0, 5, 0, 0, 0, 'a'], [0, 0, 0, 0, 0], [1, 0, 0, 0, 0, 0, 0, 0, 9], [1, 0, 0, 0, 0, 0, 0, 0, 1, 0], [2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]
	bad.all(|b| decode_page(b).map_ok(List.len) == Err(BadPage))
}

# Each accessor on each type, a missing column and `Null`.
expect {
	row = { names: ["i", "r", "t", "b", "n"], values: [Int(-3), Real(2.5), Text("s"), Blob([1]), Null] }
	right = Sqlite.int(row, "i") == Ok(-3) and Sqlite.real(row, "r").map_ok(|x| x.to_bits()) == Ok((2.5.F64).to_bits()) and Sqlite.text(row, "t") == Ok("s") and Sqlite.blob(row, "b") == Ok([1])
	wrong = Sqlite.int(row, "t") == Err(WrongType("t")) and Sqlite.text(row, "i") == Err(WrongType("i")) and Sqlite.blob(row, "t") == Err(WrongType("t")) and Sqlite.real(row, "i").is_err()
	null = Sqlite.int(row, "n") == Err(IsNull("n")) and Sqlite.maybe(Sqlite.int(row, "n")) == Ok(None) and Sqlite.maybe(Sqlite.int(row, "i")) == Ok(Some(-3))
	gone = Sqlite.int(row, "x") == Err(NoColumn("x")) and Sqlite.maybe(Sqlite.int(row, "x")) == Err(NoColumn("x")) and Sqlite.maybe(Sqlite.int(row, "t")) == Err(WrongType("t"))
	right and wrong and null and gone
}

# Every status, and each class of status 6.
expect {
	of = |status, t| ok({ status, num: 0, text: t, body: [] })
	of(200, "") == Ok({}) and of(2, "") == Err(Canceled) and of(3, "SQLite: not on iOS yet") == Err(NotHere("SQLite: not on iOS yet")) and of(3, "denied: 221") == Err(NotGranted) and of(3, "not granted: Grant.sqlite") == Err(NotGranted) and of(4, "") == Err(Gone) and of(0, "unknown host operation") == Err(NotHere("unknown host operation")) and of(9, "?") == Err(Failed("?"))
}

expect {
	of = |t| ok({ status: 6, num: 0, text: t, body: [] })
	of("busy\tlocked") == Err(Busy) and of("constraint\tUNIQUE") == Err(Constraint("UNIQUE")) and of("sql\tnear x") == Err(Sql("near x")) and of("failed\tdisk") == Err(Failed("disk")) and of("odd") == Err(Failed("odd"))
}

expect place_request(Memory) == Ok((0, "memory"))
expect place_request(Picked(7)) == Ok((7, "picked"))
expect place_request(AppData("notes.db")) == Ok((0, "data\tnotes.db"))
expect ["", ".", "..", "a/b", "..\\x", "a\u(0)b"].all(|n| place_request(AppData(n)).is_err())
expect open_mark.count_utf8_bytes() >= 24

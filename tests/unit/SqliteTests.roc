## Checks of the calls of core `Sqlite` (the pure parts are expects in the module). The calls
## are effects, which an expect cannot run: `main!` runs them on an `Io` whose host is a
## function (`roc tests/unit/SqliteTests.roc`), and exits 1 with the names of the checks that
## fail. The host writes each request to a log file, so a check sees their order.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.Env
import pf.Path
import pf.Stdout
import core.Io
import core.Sqlite

main! = |_args| {
	Env.with_temp_dir!(
		|dir| {
			log = Path.join(dir, "requests")
			results = [
				("open", open_requests!(log)),
				("open_refused", open_refused!(log)),
				("exec", exec!(log)),
				("query_pages", query_pages!(log)),
				("query_row_error", query_row_error!(log)),
				("query_errors", query_errors!(log)),
				("each_pages", each_pages!(log)),
				("each_stops", each_stops!(log)),
				("each_db_error", each_db_error!(log)),
				("transaction_commits", transaction_commits!(log)),
				("transaction_rolls_back", transaction_rolls_back!(log)),
				("transaction_begin_fails", transaction_begin_fails!(log)),
				("transaction_commit_fails", transaction_commit_fails!(log)),
				("migrate_new", migrate_new!(log)),
				("migrate_part", migrate_part!(log)),
				("migrate_done", migrate_done!(log)),
				("migrate_fails", migrate_fails!(log)),
				("close", close!(log)),
			]
			failed = results.keep_if(|(_, passed)| !passed).map(|(name, _)| name)
			if failed.is_empty() {
				Stdout.line!("${results.len().to_str()} checks passed")?
				Ok({})
			} else {
				Stdout.line!("failed: ${Str.join_with(failed, ", ")}")?
				Err(Exit(1))
			}
		},
	)
}

# An `Io` that logs `KIND num text` for each request and answers with `answer`. The log
# starts empty.
host! : Path.Path, (U32, U64, Str, List(U8) -> Io.Answer) => Io({})
host! = |log, answer| {
	_ = Path.write_utf8!(log, "")
	Io.new({
		call!: |kind, num, text, bytes| {
			before = Path.read_utf8!(log) ?? "?"
			_ = Path.write_utf8!(log, "${before}${kind.to_str()} ${num.to_str()} ${text}\n")
			answer(kind, num, text, bytes)
		},
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, _| {},
	})
}

logged! : Path.Path => List(Str)
logged! = |log| (Path.read_utf8!(log) ?? "?").split_on("\n").keep_if(|l| l != "")

done : U64, List(U8) -> Io.Answer
done = |num, body| { status: 200, num, text: "", body }

failure : U16, Str -> Io.Answer
failure = |status, text| { status, num: 0, text, body: [] }

# A page of one `Int` column `n` with `values` (each below 256).
page : List(U8) -> List(U8)
page = |values| {
	rows = values.fold([], |out, v| out.concat([1, v, 0, 0, 0, 0, 0, 0, 0]))
	[1, 0, 0, 0, 1, 0, 0, 0, 'n'].concat(rows)
}

db! : Io({}) => Try(Sqlite.Db, Sqlite.Err)
db! = |io| Sqlite.open!(io, Memory)

# The host of one database with id 4: every request not in `answer` is done.
with_db! : Path.Path, (U32, U64, Str, List(U8) -> Try(Io.Answer, [Pass])), (Io({}), Sqlite.Db => Bool) => Bool
with_db! = |log, answer, check!| {
	io = host!(
		log,
		|kind, num, text, bytes|
			if kind == 220 {
				done(4, [])
			} else {
				answer(kind, num, text, bytes) ?? done(0, [])
			},
	)
	match db!(io) {
		Ok(db) => {
			_ = Path.write_utf8!(log, "")
			check!(io, db)
		}
		Err(_) => Bool.False
	}
}

n_of : Sqlite.Row -> Try(I64, Sqlite.RowErr)
n_of = |row| Sqlite.int(row, "n")

# ------------------------------------------------------------ open

# The three places, and the mark in the bytes of kind 220.
open_requests! : Path.Path => Bool
open_requests! = |log| {
	io = host!(log, |_, _, _, bytes| if (Str.from_utf8_lossy(bytes) == "boink:core.Sqlite.open.mark") done(1, []) else failure(9, "no mark"))
	opened = Sqlite.open!(io, AppData("notes.db")).is_ok() and Sqlite.open!(io, Picked(7)).is_ok() and Sqlite.open!(io, Memory).is_ok()
	opened and logged!(log) == ["220 0 data\tnotes.db", "220 7 picked", "220 0 memory"]
}

# A path never reaches the host; a refusal of the host comes back.
open_refused! : Path.Path => Bool
open_refused! = |log| {
	io = host!(log, |_, _, _, _| failure(3, "SQLite: not on iOS yet"))
	path = match Sqlite.open!(io, AppData("../x")) {
		Err(Failed(_)) => logged!(log) == []
		_ => Bool.False
	}
	here = match Sqlite.open!(io, Memory) {
		Err(NotHere("SQLite: not on iOS yet")) => Bool.True
		_ => Bool.False
	}
	path and here
}

# ------------------------------------------------------------ exec

exec! : Path.Path => Bool
exec! = |log| {
	with_db!(
		log,
		|kind, _, _, bytes|
			if kind == 221 and bytes == [1, 5, 0, 0, 0, 0, 0, 0, 0, 0] {
				Ok(done(2, [254, 255, 255, 255, 255, 255, 255, 255]))
			} else {
				Err(Pass)
			},
		|io, db| {
			got = Sqlite.exec!(io, db, "DELETE", [Int(5), Null])
			right = match got {
				Ok(r) => r.changes == 2 and r.last_id == -2
				Err(_) => Bool.False
			}
			right and logged!(log) == ["221 4 DELETE"]
		},
	)
}

# ------------------------------------------------------------ query

# Three pages under the cursor 9, then `[1, 2]`, `[3]`, `[]`.
paged : U32, Str -> Try(Io.Answer, [Pass])
paged = |kind, text|
	if kind == 222 {
		Ok(done(9, page([1, 2])))
	} else if kind == 223 and text == "9" {
		Ok(done(0, page([3])))
	} else {
		Err(Pass)
	}

query_pages! : Path.Path => Bool
query_pages! = |log| {
	with_db!(
		log,
		|kind, _, text, _| paged(kind, text),
		|io, db| {
			got = Sqlite.query!(io, db, "Q", [], n_of)
			rows = match got {
				Ok(list) => list == [1, 2, 3]
				Err(_) => Bool.False
			}
			rows and logged!(log) == ["222 4 Q", "223 4 9"]
		},
	)
}

query_row_error! : Path.Path => Bool
query_row_error! = |log| {
	with_db!(
		log,
		|kind, _, text, _| paged(kind, text),
		|io, db|
			match Sqlite.query!(io, db, "Q", [], |r| Sqlite.text(r, "n")) {
				Err(Row(WrongType("n"))) => Bool.True
				_ => Bool.False
			},
	)
}

# A failed statement, a failed second page, and a page that cannot be read.
query_errors! : Path.Path => Bool
query_errors! = |log| {
	first = with_db!(
		log,
		|kind, _, _, _| if (kind == 222) Ok(failure(6, "sql\tno such table: t")) else Err(Pass),
		|io, db|
			match Sqlite.query!(io, db, "Q", [], n_of) {
				Err(Sql("no such table: t")) => Bool.True
				_ => Bool.False
			},
	)
	second = with_db!(
		log,
		|kind, _, _, _| if (kind == 222) Ok(done(9, page([1]))) else if (kind == 223) Ok(failure(2, "")) else Err(Pass),
		|io, db|
			match Sqlite.query!(io, db, "Q", [], n_of) {
				Err(Canceled) => Bool.True
				_ => Bool.False
			},
	)
	cut = with_db!(
		log,
		|kind, _, _, _| if (kind == 222) Ok(done(0, [1])) else Err(Pass),
		|io, db|
			match Sqlite.query!(io, db, "Q", [], n_of) {
				Err(Failed(_)) => Bool.True
				_ => Bool.False
			},
	)
	first and second and cut
}

# ------------------------------------------------------------ each

# The second page is asked for only after the rows of the first.
each_pages! : Path.Path => Bool
each_pages! = |log| {
	with_db!(
		log,
		|kind, _, text, _| paged(kind, text),
		|io, db| {
			got = Sqlite.each!(
				io,
				db,
				"Q",
				[],
				|row, inner| {
					inner.print!("row ${(Sqlite.int(row, "n") ?? 0).to_str()}")
					Ok({})
				},
			)
			got.is_ok() and logged!(log) == ["222 4 Q", "11 1 row 1", "11 1 row 2", "223 4 9", "11 1 row 3"]
		},
	)
}

# An error of `each!` ends the loop, and the other pages are read so that the cursor ends.
each_stops! : Path.Path => Bool
each_stops! = |log| {
	with_db!(
		log,
		|kind, _, text, _| paged(kind, text),
		|io, db| {
			got = Sqlite.each!(io, db, "Q", [], |_, _| Err(Sql("stop")))
			stopped = match got {
				Err(Sql("stop")) => Bool.True
				_ => Bool.False
			}
			stopped and logged!(log) == ["222 4 Q", "223 4 9"]
		},
	)
}

each_db_error! : Path.Path => Bool
each_db_error! = |log| {
	with_db!(
		log,
		|kind, _, _, _| if (kind == 222) Ok(failure(6, "busy\tlocked")) else Err(Pass),
		|io, db|
			match Sqlite.each!(io, db, "Q", [], |_, _| Ok({})) {
				Err(Sql("the database is locked by another program")) => Bool.True
				_ => Bool.False
			},
	)
}

# ------------------------------------------------------------ transaction

transaction_commits! : Path.Path => Bool
transaction_commits! = |log| {
	with_db!(
		log,
		|_, _, _, _| Err(Pass),
		|io, db| {
			got = Sqlite.transaction!(
				io,
				db,
				|inner| {
					_ = Sqlite.exec!(inner, db, "INSERT", [])?
					Ok("value")
				},
			)
			value = match got {
				Ok("value") => Bool.True
				_ => Bool.False
			}
			value and logged!(log) == ["224 4 ", "221 4 INSERT", "225 4 commit"]
		},
	)
}

# An error of the body, here of a statement, rolls back and comes out unchanged.
transaction_rolls_back! : Path.Path => Bool
transaction_rolls_back! = |log| {
	with_db!(
		log,
		|kind, _, _, _| if (kind == 221) Ok(failure(6, "constraint\tUNIQUE")) else Err(Pass),
		|io, db| {
			got = Sqlite.transaction!(
				io,
				db,
				|inner| {
					_ = Sqlite.exec!(inner, db, "INSERT", [])?
					_ = Sqlite.exec!(inner, db, "NEVER", [])?
					Ok({})
				},
			)
			error = match got {
				Err(Constraint("UNIQUE")) => Bool.True
				_ => Bool.False
			}
			error and logged!(log) == ["224 4 ", "221 4 INSERT", "225 4 rollback"]
		},
	)
}

# Without the lock nothing runs and nothing ends.
transaction_begin_fails! : Path.Path => Bool
transaction_begin_fails! = |log| {
	with_db!(
		log,
		|kind, _, _, _| if (kind == 224) Ok(failure(6, "sql\ta transaction is already open")) else Err(Pass),
		|io, db| {
			got = Sqlite.transaction!(
				io,
				db,
				|inner| {
					_ = Sqlite.exec!(inner, db, "INSERT", [])?
					Ok({})
				},
			)
			error = match got {
				Err(Sql("bad SQL: a transaction is already open")) => Bool.True
				_ => Bool.False
			}
			error and logged!(log) == ["224 4 "]
		},
	)
}

transaction_commit_fails! : Path.Path => Bool
transaction_commit_fails! = |log| {
	with_db!(
		log,
		|kind, _, _, _| if (kind == 225) Ok(failure(6, "constraint\tFOREIGN KEY")) else Err(Pass),
		|io, db|
			match Sqlite.transaction!(io, db, |_| Ok({})) {
				Err(Sql("constraint failed: FOREIGN KEY")) => Bool.True
				_ => Bool.False
			},
	)
}

# ------------------------------------------------------------ migrate

# A database at `version`; the script `BAD` fails.
at_version : U8, U32, Str -> Try(Io.Answer, [Pass])
at_version = |version, kind, text|
	if kind == 222 {
		Ok(done(0, [1, 0, 0, 0, 12, 0, 0, 0].concat("user_version".to_utf8()).concat([1, version, 0, 0, 0, 0, 0, 0, 0])))
	} else if kind == 221 and text == "BAD" {
		Ok(failure(6, "sql\tnear BAD"))
	} else {
		Err(Pass)
	}

migrated! : Path.Path, U8, List(Str) => (Try({}, Sqlite.Err), List(Str))
migrated! = |log, version, scripts| {
	io = host!(
		log,
		|kind, _, text, _|
			if kind == 220 {
				done(4, [])
			} else {
				at_version(version, kind, text) ?? done(0, [])
			},
	)
	got = match db!(io) {
		Ok(db) => Sqlite.migrate!(io, db, scripts)
		Err(e) => Err(e)
	}
	(got, logged!(log).drop_first(1))
}

migrate_new! : Path.Path => Bool
migrate_new! = |log| {
	(got, requests) = migrated!(log, 0, ["A", "B"])
	got.is_ok() and requests == ["224 4 ", "222 4 PRAGMA user_version", "221 4 A", "221 4 B", "221 4 PRAGMA user_version = 2", "225 4 commit"]
}

migrate_part! : Path.Path => Bool
migrate_part! = |log| {
	(got, requests) = migrated!(log, 1, ["A", "B"])
	got.is_ok() and requests == ["224 4 ", "222 4 PRAGMA user_version", "221 4 B", "221 4 PRAGMA user_version = 2", "225 4 commit"]
}

# A database at the count of scripts, or newer, is left as it is.
migrate_done! : Path.Path => Bool
migrate_done! = |log| {
	nothing = ["224 4 ", "222 4 PRAGMA user_version", "225 4 commit"]
	(same, same_requests) = migrated!(log, 2, ["A", "B"])
	(newer, newer_requests) = migrated!(log, 3, ["A", "B"])
	same.is_ok() and newer.is_ok() and same_requests == nothing and newer_requests == nothing
}

# A script that fails stops the others, keeps the version and rolls back.
migrate_fails! : Path.Path => Bool
migrate_fails! = |log| {
	(got, requests) = migrated!(log, 0, ["A", "BAD", "C"])
	error = match got {
		Err(Sql("near BAD")) => Bool.True
		_ => Bool.False
	}
	error and requests == ["224 4 ", "222 4 PRAGMA user_version", "221 4 A", "221 4 BAD", "225 4 rollback"]
}

# ------------------------------------------------------------ close

close! : Path.Path => Bool
close! = |log| {
	with_db!(
		log,
		|_, _, _, _| Err(Pass),
		|io, db| {
			Sqlite.close!(io, db)
			logged!(log) == ["226 4 "]
		},
	)
}

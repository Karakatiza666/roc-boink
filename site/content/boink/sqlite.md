---
description: "Keep data in an SQLite database with core.Sqlite: queries, transactions and migrations."
---

`core.Sqlite` reads and writes an SQLite database. Each database has its own thread, so the UI never waits for SQL. Every call runs in a [task](/docs/boink/tasks) and takes its `io`.

```roc
import core.Sqlite

load_notes! = |io| {
	db = Sqlite.open!(io, AppData("notes.db"))?
	Sqlite.migrate!(io, db, ["CREATE TABLE note (id INTEGER PRIMARY KEY, text TEXT NOT NULL)"])?
	notes = Sqlite.query!(
		io,
		db,
		"SELECT id, text FROM note ORDER BY id",
		[],
		|row| Ok({ id: Sqlite.int(row, "id")?, text: Sqlite.text(row, "text")? }),
	)?
	io.write!(|m| { ..m, notes })
	Ok({})
}
```

## Open

| Place | The database |
|---|---|
| `AppData(name)` | A file in the folder of the app's data. `name` is a file name, not a path. The file is made when it is missing. On macOS the folder is `~/Library/Application Support/APP` (in the container of a sandboxed app) |
| `Picked(id)` | A file that the user picked (`Io.FileInfo.id`) |
| `Memory` | In memory. It ends with the database |

A database closes when the scope that opened it ends, or at `Sqlite.close!`. Foreign keys are checked.

## Statements and rows

| Call | What it does |
|---|---|
| `Sqlite.exec!(io, db, sql, params)` | Runs `sql`. Gives `changes` (rows changed) and `last_id` (the row id of the last insert) |
| `Sqlite.query!(io, db, sql, params, decode)` | Reads all rows with `decode`, and gives the list |
| `Sqlite.each!(io, db, sql, params, each!)` | Calls `each!(row, io)` for each row. The host sends pages of at most 1000 rows or 1 MiB, so a large result is not all in memory |

A parameter is a `Sqlite.Value`: `Null`, `Int(I64)`, `Real(F64)`, `Text(Str)` or `Blob(List(U8))`. Use `?` in the SQL for each parameter, and do not put values into the SQL text. The host refuses `NaN`. A text with more than one statement runs only with no parameters.

Read a column of a row with `Sqlite.int`, `Sqlite.real`, `Sqlite.text` or `Sqlite.blob` and the name of the column. A row decoder gives an error of the type `Sqlite.RowErr`:

| Error | Meaning |
|---|---|
| `NoColumn(name)` | No column has this name |
| `IsNull(name)` | The value is `NULL` |
| `WrongType(name)` | The value has another type |

For a column that can be `NULL`, use `Sqlite.maybe`: `Sqlite.maybe(Sqlite.text(row, "note"))` gives `None` or `Some(text)`.

## Transactions

```roc
add_notes! = |io, db, texts|
	Sqlite.transaction!(
		io,
		db,
		|inner| {
			for text in texts {
				_ = Sqlite.exec!(inner, db, "INSERT INTO note (text) VALUES (?)", [Text(text)])?
			}
			Ok({})
		},
	)
```

`transaction!` commits when the function gives `Ok`. It rolls back when the function gives an error or the task is canceled. The statements of other tasks wait until the end. Run every statement in the function with the `io` that the function gets, and do not start tasks in it: a statement of another task waits for the transaction, which waits for that task. A transaction in a transaction is an error. A failure of `BEGIN` or `COMMIT` is `Sql` with a description.

## Migrations

`Sqlite.migrate!(io, db, scripts)` numbers the scripts from 1. It runs each script whose number is above `PRAGMA user_version` of the database, then sets the version to the count of the scripts. All of this is one transaction. Add new scripts at the end of the list, and do not change old ones. A script must not have `BEGIN` or `COMMIT`.

## Errors

| Error | Meaning |
|---|---|
| `Constraint(why)` | A `UNIQUE`, `NOT NULL`, foreign key or check failed |
| `Sql(why)` | A bad statement or wrong parameters |
| `Busy` | Another program holds the file locked |
| `Gone` | The database is closed |
| `NotGranted` | The app, or this `io`, may not use SQLite |
| `NotHere(why)` | This platform has no SQLite |
| `Failed(why)` | Another failure |
| `Canceled` | The task was canceled |

`Sqlite.describe(err)` gives an English line.

## Where it works

| Platform | SQLite |
|---|---|
| MacOS | yes, the library of the system |
| DVUI | yes; not in the headless simulation of specs, where the calls give `NotHere` (add the step `real`) |
| Web, Blitz, iOS and Android | not yet: the calls give `NotHere` |

On DVUI for Linux and Windows, SQLite is a library beside the program (`libboink_sqlite.so`, `boink_sqlite.dll`). `boink build` and `boink dev` put it there for an app that uses `Sqlite`, and `boink run` finds it in the platform. Ship the two files together. A program from plain `roc build` has no library, and the calls give `NotHere`.

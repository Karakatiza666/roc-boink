app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import core.Sqlite
import dvui.Dvui
import pf.Task

# Core `Sqlite` on the real host, in tool mode (`zig build dvui-test-real`): a database in the
# app's data folder, the names the host refuses, a transaction and a statement that a cancel
# stops, and databases that close. Each step prints one line.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

show : Try(a, Sqlite.Err), (a -> Str) -> Str
show = |result, ok|
	match result {
		Ok(value) => ok(value)
		Err(e) => Sqlite.describe(e)
	}

count! : Io(Model), Sqlite.Db => Str
count! = |io, db|
	match Sqlite.query!(io, db, "SELECT count(*) AS n FROM notes", [], |row| Sqlite.int(row, "n")) {
		Ok([n]) => n.to_str()
		Ok(_) => "?"
		Err(Gone) => "gone"
		Err(e) => Str.inspect(e)
	}

notes! : Io(Model), Sqlite.Db => Try({}, [Canceled])
notes! = |io, db| {
	scripts = ["CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL UNIQUE, size REAL, data BLOB)"]
	io.print!("migrate ${show(Sqlite.migrate!(io, db, scripts), |_| "ok")} again ${show(Sqlite.migrate!(io, db, scripts), |_| "ok")}")
	insert! = |body| Sqlite.exec!(io, db, "INSERT INTO notes (body, size, data) VALUES (?, ?, ?)", [Text(body), Real(1.5), Blob([0, 255])])
	io.print!("insert ${show(insert!("héllo"), |r| "changes ${r.changes.to_str()} id ${r.last_id.to_str()}")}")
	io.print!("again ${show(insert!("héllo"), |_| "inserted?")}")
	rows = Sqlite.query!(
		io,
		db,
		"SELECT body, size, length(data) AS len FROM notes",
		[],
		|row| Ok("${Sqlite.text(row, "body")?} ${Sqlite.real(row, "size")?.to_str()} ${Sqlite.int(row, "len")?.to_str()}"),
	)
	io.print!(
		match rows {
			Ok(lines) => "rows ${Str.join_with(lines, ", ")}"
			Err(e) => "rows ${Str.inspect(e)}"
		},
	)

	# The cancel comes while the transaction sleeps: the host rolls it back.
	timed =
		Task.timeout!(
			io,
			300,
			|c|
				Sqlite.transaction!(
					c,
					db,
					|t| {
						_ = Sqlite.exec!(t, db, "INSERT INTO notes (body) VALUES ('lost')", []) ? |e| Sql(Sqlite.describe(e))
						t.sleep!(30_000)
					},
				),
		)
	io.print!("transaction canceled ${if (timed == Err(TimedOut)) "timed out" else "?"}, rows ${count!(io, db)}")

	# The cancel comes while a statement runs: the host stops it.
	endless = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n"
	stopped =
		Task.timeout!(
			io,
			300,
			|c| {
				_ = Sqlite.exec!(c, db, endless, [])
				Ok({})
			},
		)
	io.print!("statement canceled ${if (stopped == Err(TimedOut)) "timed out" else "?"}, rows ${count!(io, db)}")
	Ok({})
}

main! : Io(Model) => Try({}, [Canceled])
main! = |io| {
	match Sqlite.open!(io, AppData("notes.db")) {
		Ok(db) => {
			notes!(io, db)?
			Sqlite.close!(io, db)
			io.print!("after close ${count!(io, db)}")
		}
		Err(e) => io.print!("open ${Sqlite.describe(e)}")
	}
	# The host checks the name itself: core's own check is passed by with a raw kind 220.
	refused = ["data\t", "data\t.", "data\t..", "data\t../x", "data\t/tmp/x", "data\ta\\b", "file"]
	var $statuses = []
	for name in refused {
		$statuses = $statuses.append(io.op!(220, 0, name, []).status.to_str())
	}
	io.print!("refused ${Str.join_with($statuses, " ")}")
	io.print!("picked unknown ${show(Sqlite.open!(io, Picked(99)), |_| "opened?")}")
	# A database belongs to the scope that opened it.
	scoped = Task.scope!(
		io,
		|c| {
			opened = Sqlite.open!(c, Memory)
			match opened {
				Ok(db) => {
					_ = Sqlite.exec!(c, db, "CREATE TABLE notes (body TEXT)", [])
					c.print!("in scope ${count!(c, db)}")
				}
				Err(e) => c.print!("memory ${Sqlite.describe(e)}")
			}
			opened
		},
	)
	match scoped {
		Ok(db) => io.print!("after scope ${count!(io, db)}")
		Err(e) => io.print!("memory ${Sqlite.describe(e)}")
	}
	io.exit!(0)
	Ok({})
}

view : View(Model)
view = Dvui.window([Dvui.title("dbprobe")], [Dvui.task("main", main!)])

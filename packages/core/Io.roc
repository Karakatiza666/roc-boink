# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
import Lens
import Out
import Await
import Stored

## The capability of a running task: a direct-style function that waits in
## place, on its own fiber.
##
## A task is `Io(s) => Try({}, [Canceled, ..e])`. It never holds the model:
## it changes it with `write!` (applied at once, shown in the next frame) and
## reads it with `read!` or waits for it with `when!`. Every wait is a
## cancellation point: once the task's owner (a view node, a handler's
## block, a key, a scope) cancels it, the wait gives `Err(Canceled)` and `?`
## unwinds the task. After that its writes, prints and starts are dropped,
## so a stale task can never change the model. Only `defer!` writes survive.
##
## The four fields are monomorphic on purpose: a record field cannot be
## generic, so the generic combinators (`spawn!`, `all!`, `race!`,
## `timeout!`, `scope!`) are in the platform's `Task` module. The env (the
## index path of the `each` items around the task) flows through `write!` and
## `model!`, so a moved item keeps its writes. Core builds the `Io` of a task
## from the `Ctx` that starts it (`Io.of_task`), so a part's `Io` costs no
## code until a task starts in it.
Io(s) :: {
	call! : U32, U64, Str, List(U8) => Io.Answer,
	write! : U32, (s, List(U64) -> s) => {},
	model! : {} => (s, List(U64)),
	start! : Str, (Io(s) => {}) => {},
}.{

	Header : { name : Str, value : Str }

	## The answer of one host operation (`call!`): status, number, text, bytes.
	## Status 2 means canceled for every kind that waits.
	Answer : { status : U16, num : U64, text : Str, body : List(U8) }

	## For platforms: an `Io` from its four primitives. `write!` gets a mode
	## (0 now, 1 when the current scope ends) and a write of the part that also
	## gets the env at the time it is applied; `model!` gives the part and the env.
	new : {
		call! : U32, U64, Str, List(U8) => Io.Answer,
		write! : U32, (s, List(U64) -> s) => {},
		model! : {} => (s, List(U64)),
		start! : Str, (Io(s) => {}) => {},
	} -> Io(s)
	new = |r| { call!: r.call!, write!: r.write!, model!: r.model!, start!: r.start! }

	## For core `Ctx`: the `Io` of a task that a platform runs as a
	## direct-style task (`Ctx.send_task!`). `aw` carries the host operations:
	## `Await` kind 100 + k is `call!` kind k (DESIGN 5.3), its answer body is
	## the answer's body, then its text, then `num` (8 bytes) and the text
	## length (4 bytes), little endian. `access!` reads and writes the part:
	## `access!(mode, reply)` applies `reply` (mode 0 now, 1 at the end of the
	## current scope, 2 not at all) and gives the part after it with the env of
	## the task's block now, in one host call, so a read and the write after it
	## stay atomic (R1). `start!` starts a child task under a key.
	of_task : Await, (U32, Out.Reply(s) => (s, List(U64))), (Str, (Io(s) => {}) => {}) -> Io(s)
	of_task = |aw, access!, start!| {
		call!: |kind, n, text, bytes| unpack(aw.op!(100 + kind, n, text, "", bytes)),
		write!: |mode, f| {
			_ = access!(mode, |a, env, _| f(a, env))
			{}
		},
		model!: |{}| access!(2, |a, _, _| a),
		start!: start!,
	}

	# ------------------------------------------------------------ the model

	## Change the model now. The next frame shows it. Dropped when this task
	## was canceled, also when this very write made the task stale.
	write! : Io(s), (s -> s) => {}
	write! = |io, f| (io.write!)(0, |s, _| f(s))

	## Apply `f` when the current scope ends, however it ends: it returns, it
	## is canceled, or a task in it crashes. Dropped only when the part it
	## writes is gone (its `each` item was removed). For the state that says
	## "this is running" (a status, a slot, a badge), so a cancel never leaves
	## it stale. Defers of one scope apply last first.
	defer! : Io(s), (s -> s) => {}
	defer! = |io, f| (io.write!)(1, |s, _| f(s))

	## Read the model now through `f`. Keep what `f` gives, not the model.
	read! : Io(s), (s -> a) => a
	read! = |io, f| {
		(s, _) = (io.model!)({})
		f(s)
	}

	## Wait until `f` of the model is `Ok`, and give its value. Returns at once
	## when it already is; else `f` runs again after each write to the model:
	## a write of a handler, a `bind:` or a task (level-triggered: it sees the
	## model after a write, not every value in between). For a task that follows the model without being restarted:
	## a socket that syncs its subscriptions, a scheduler that fills free
	## slots, a submit that waits for checks.
	when! : Io(s), (s -> Try(a, e)) => Try(a, [Canceled])
	when! = |io, f| {
		# A cancellation point and the turn budget even when `f` is `Ok` at
		# once, so a loop whose write keeps its own condition true runs one
		# turn per frame instead of freezing the UI.
		io.yield!()?
		# One call of `f` in the code: the compiler makes a copy of `f` for each.
		var $goes_on = True
		while $goes_on {
			match io.read!(f) {
				Ok(a) => return Ok(a)
				Err(_) => {
					$goes_on = (io.call!)(13, 0, "", []).status != 2
				}
			}
		}
		Err(Canceled)
	}

	## The `Io` of a part: writes and reads go through `lens`. Inside an
	## `each` item, use the item's own `Io` (the task node's), not a lens to
	## a list index: an index lens writes the wrong row after a removal.
	focus : Io(s), Lens(s, a) -> Io(a)
	focus = |io, lens| {
		call!: io.call!,
		write!: |mode, f| (io.write!)(mode, |s, env| lens.modify(s, |a| f(a, env))),
		model!: |{}| {
			(s, env) = (io.model!)({})
			(lens.read(s), env)
		},
		start!: |key, child!| (io.start!)(key, |c| child!(Io.focus(c, lens))),
	}

	## The effects of a task with writers (docs/BOINK_TASK_WRITES.md R1): HTTP,
	## time, files, child tasks, but nothing of the model. It reads `{}`, and a
	## write through it is dropped with no host call, so it wakes nothing. A
	## child task it starts gets the effects too; it writes through the writers
	## it captures.
	effects : Io(s) -> Io({})
	effects = |io| {
		call!: io.call!,
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |key, child!| (io.start!)(key, |c| child!(Io.effects(c))),
	}

	## For core `Writer` (its one stored function; `Io`'s fields are hidden
	## outside this module): writer `k` of `io`'s task, through `lens`. Mode 0
	## writes now and 1 at the end of the scope, each with the writer's tag
	## `k + 1` in the mode bits from 8 up (`mode + 256 * (k + 1)`), so the host
	## gives the write the set of the task's writer `k` (BOINK_TASK_WRITES 3.3).
	## Mode 2 reads the part, 3 waits for a model write and then reads it, 4
	## yields (a cancellation point). A write gives `Wrote`, a read `Value`.
	writer_access : Io(s), U32, Lens(s, a) -> (U32, (a -> a) => [Value(a), Wrote, Canceled])
	writer_access = |io, k, lens| {
		tag = 256 * (k + 1)
		|mode, f|
			if mode < 2 {
				(io.write!)(mode + tag, |s, _| lens.modify(s, f))
				Wrote
			} else if mode == 4 {
				if ((io.call!)(3, 0, "", []).status == 2) Canceled else Wrote
			} else if mode == 3 and (io.call!)(13, 0, "", []).status == 2 {
				Canceled
			} else {
				(s, _) = (io.model!)({})
				Value(lens.read(s))
			}
	}

	## For core `Writer.placed` (docs/EFFECT_DESIGN.md 7): as `writer_access`, but `get` and
	## `over` take the env that the host gives with each read and write, not the env of the
	## start. A writer of a component in an `each` item then finds its row by the env of the
	## write, also after a reorder of the rows.
	placed_access : Io(s), U32, (s, List(U64) -> a), (s, List(U64), (a -> a) -> s) -> (U32, (a -> a) => [Value(a), Wrote, Canceled])
	placed_access = |io, k, get, over| {
		tag = 256 * (k + 1)
		|mode, f|
			if mode < 2 {
				(io.write!)(mode + tag, |s, env| over(s, env, f))
				Wrote
			} else if mode == 4 {
				if ((io.call!)(3, 0, "", []).status == 2) Canceled else Wrote
			} else if mode == 3 and (io.call!)(13, 0, "", []).status == 2 {
				Canceled
			} else {
				(s, env) = (io.model!)({})
				Value(get(s, env))
			}
	}

	# ------------------------------------------------------------ time

	## Wait `ms` milliseconds.
	sleep! : Io(s), U64 => Try({}, [Canceled])
	sleep! = |io, ms| canceled_or_ok((io.call!)(2, ms, "", []))

	## Let the frame render and the other tasks run, then go on. Returns at
	## once while this loop turn has budget left. For a long computation.
	yield! : Io(s) => Try({}, [Canceled])
	yield! = |io| canceled_or_ok((io.call!)(3, 0, "", []))

	## Milliseconds since the Unix epoch (virtual in the simulation host).
	now! : Io(s) => I64
	now! = |io| (io.call!)(5, 0, "", []).num.to_i64_wrap()

	# ------------------------------------------------------------ random and digests

	## `n` random bytes from the secure source of the host. `n` is at most 65536; a
	## larger count gives no bytes.
	random_bytes! : Io(s), U64 => List(U8)
	random_bytes! = |io, n| (io.call!)(4, n, "", []).body

	## A random UUID (version 4), as "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".
	uuid! : Io(s) => Str
	uuid! = |io| {
		bytes = io.random_bytes!(16).map_with_index(
			|b, i|
				match i {
					6 => b.bitwise_and(0x0f).bitwise_or(0x40)
					8 => b.bitwise_and(0x3f).bitwise_or(0x80)
					_ => b
				},
		)
		hex = |start, len| Io.to_hex(bytes.sublist({ start, len }))
		"${hex(0, 4)}-${hex(4, 2)}-${hex(6, 2)}-${hex(8, 2)}-${hex(10, 6)}"
	}

	## The hash of `bytes`. No bytes when the host cannot hash (a web page without https).
	digest! : Io(s), [Sha1, Sha256, Sha384, Sha512], List(U8) => List(U8)
	digest! = |io, alg, bytes| (io.call!)(16, 0, algorithm_name(alg), bytes).body

	## Lowercase hex of `bytes`.
	to_hex : List(U8) -> Str
	to_hex = |bytes| {
		digits = "0123456789abcdef".to_utf8()
		Str.from_utf8_lossy(bytes.fold([], |acc, b| acc.append(digits.get((b // 16).to_u64()) ?? '0').append(digits.get((b % 16).to_u64()) ?? '0')))
	}

	# ------------------------------------------------------------ storage

	## Read `stored`: its value, or why there is none (`Missing`, `Invalid`, `Failed`).
	load! : Io(s), Stored(a) => Try(a, [Canceled, Missing, Invalid(Str), Failed(Str)])
	load! = |io, st| {
		r = (io.call!)(Stored.get_kind(st), Stored.area_num(st.area), st.name, [])
		if (r.status == 2) Err(Canceled) else Stored.read(st, r.status, r.text, r.body).map_err(|e| e)
	}

	## Keep `value` in `stored`: `Quota` when the store is full, `Unencodable` when the value has
	## no encoding, `Failed` when the host could not write. A canceled task writes nothing.
	store! : Io(s), Stored(a), a => Try({}, [Canceled, Quota, Unencodable(Str), Failed(Str)])
	store! = |io, st, value| {
		bytes = Stored.encode(st, value)?
		r = (io.call!)(Stored.set_kind(st), Stored.area_num(st.area), st.name, bytes)
		if (r.status == 2) Err(Canceled) else Stored.wrote(r.status, r.text).map_err(|e| e)
	}

	## Remove `stored`.
	forget! : Io(s), Stored(a) => Try({}, [Canceled, Failed(Str)])
	forget! = |io, st| {
		r = (io.call!)(72, Stored.area_num(st.area), st.name, [])
		if (r.status == 2) Err(Canceled) else Stored.done(r.status, r.text).map_err(|e| e)
	}

	## The app's keys in an area, sorted.
	stored_keys! : Io(s), Stored.Area => Try(List(Str), [Canceled, Failed(Str)])
	stored_keys! = |io, area| {
		r = (io.call!)(73, Stored.area_num(area), "", [])
		if (r.status == 2) Err(Canceled) else if (r.status == 200) Ok(Stored.keys(r.body)) else Err(Failed(r.text))
	}

	## Remove every key of the app in an area (the app's keys only).
	clear_stored! : Io(s), Stored.Area => Try({}, [Canceled, Failed(Str)])
	clear_stored! = |io, area| {
		r = (io.call!)(76, Stored.area_num(area), "", [])
		if (r.status == 2) Err(Canceled) else Stored.done(r.status, r.text).map_err(|e| e)
	}

	## Ask the browser not to evict the app's storage; `Ok(Bool.False)` when it refuses. The
	## native hosts answer `Ok(Bool.True)`.
	durable_storage! : Io(s) => Try(Bool, [Canceled, Failed(Str)])
	durable_storage! = |io| {
		r = (io.call!)(77, 0, "", [])
		if (r.status == 2) Err(Canceled) else if (r.status == 200) Ok(r.num == 1) else Err(Failed(r.text))
	}

	## Run `body!` while no other task, tab or process of the app holds the lock `name` (Web Locks on
	## the web, a file lock on native hosts): the lock makes a read-modify-write of a stored value
	## safe across tabs and processes. It waits until the lock is free (a time bound is the caller's:
	## cancel the task) and releases it when `body!` returns, with any result. The hold belongs to the
	## task: a task canceled while it waits ends `Err(Canceled)`, and the host releases the hold of a
	## task that ends or is canceled while it holds, so no lock outlives its task. Nesting the same
	## name in one task would never end: it is `Err(Failed("exclusive: already held by this task"))`
	## at once. A host without locks answers `Failed` (the web needs JSPI for every task call). The
	## body's error type has `Failed(Str)` too, as the result has (a row cannot grow in a signature):
	## `body!` ends `?` on its own calls or returns `Ok`, as every task does.
	exclusive! : Io(s), Str, (Io(s) => Try(a, [Canceled, Failed(Str), ..e])) => Try(a, [Canceled, Failed(Str), ..e])
	exclusive! = |io, name, body!| {
		r = (io.call!)(78, 0, name, [])
		if r.status == 2 {
			Err(Canceled)
		} else if r.status == 200 {
			result = body!(io)
			_ = (io.call!)(79, r.num, "", [])
			value = result?
			Ok(value)
		} else {
			Err(Failed(r.text))
		}
	}

	# ------------------------------------------------------------ picked files

	## Why an operation on a picked file failed: `Gone` the file was released (or
	## the app reloaded), `Unreadable` the host could not read it (the reason),
	## `TooLarge` a whole read of a file over 256 MiB (its size; read a range),
	## `BadUtf8` a text read of bytes that are not UTF-8.
	FileErr : [Gone, Unreadable(Str), TooLarge(U64), BadUtf8]

	## A file the user picked or dropped (`Ctx.picked`). Operations name it by `id`.
	FileInfo : { id : U32, name : Str, size : U64, mime : Str }

	## The bytes of the picked file `file`.
	read_file! : Io(s), U32 => Try(List(U8), [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	read_file! = |io, file| file_bytes((io.call!)(80, file.to_u64(), "", []))

	## The picked file `file` as UTF-8 text.
	read_file_text! : Io(s), U32 => Try(Str, [Canceled, Gone, Unreadable(Str), TooLarge(U64), BadUtf8])
	read_file_text! = |io, file| {
		bytes = io.read_file!(file)?
		Str.from_utf8(bytes).map_err(|_| BadUtf8)
	}

	## At most `len` bytes of the picked file `file` from byte `start` (a preview).
	read_file_range! : Io(s), U32, U64, U64 => Try(List(U8), [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	read_file_range! = |io, file, start, len| file_bytes((io.call!)(80, file.to_u64(), "${start.to_str()}\t${len.to_str()}", []))

	## The hash of the picked file `file` (`Sha1`, `Sha256`, `Sha384`, `Sha512`).
	digest_file! : Io(s), [Sha1, Sha256, Sha384, Sha512], U32 => Try(List(U8), [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	digest_file! = |io, alg, file| file_bytes((io.call!)(81, file.to_u64(), algorithm_name(alg), []))

	## The hash of at most `len` bytes of the picked file `file` from byte `start`, for an
	## upload in parts (`Http.file_part_body`).
	digest_file_range! : Io(s), [Sha1, Sha256, Sha384, Sha512], U32, U64, U64 => Try(List(U8), [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	digest_file_range! = |io, alg, file, start, len| file_bytes((io.call!)(81, file.to_u64(), "${algorithm_name(alg)}\t${start.to_str()}\t${len.to_str()}", []))

	## Save `bytes` as a file the user places: `name` is the suggested name. `Saved`
	## gives where it went (the web gives the name: a download has no answer, so it
	## is always `Saved`); `Dismissed` the user canceled the panel.
	save_file! : Io(s), Str, List(U8) => Try([Saved(Str), Dismissed], [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	save_file! = |io, name, bytes| saved((io.call!)(82, 0, name, bytes))

	## Save a copy of the picked file `file`, as `save_file!` (upstream's "Save Copy…").
	save_copy! : Io(s), U32, Str => Try([Saved(Str), Dismissed], [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	save_copy! = |io, file, name| saved((io.call!)(82, file.to_u64(), name, []))

	## A URL of the picked file `file` (web `blob:`, macOS `file://`), valid until
	## `release_file!`.
	file_url! : Io(s), U32 => Try(Str, [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
	file_url! = |io, file| file_answer((io.call!)(84, file.to_u64(), "", [])).map_ok(|a| a.text)

	## Drop the picked file `file` and its URL. A host keeps at most 64 picked files;
	## a reload drops them all.
	release_file! : Io(s), U32 => {}
	release_file! = |io, file| {
		_ = (io.call!)(83, file.to_u64(), "", [])
		{}
	}

	## The files of a `files` event (`Ctx.picked`): the first line the count of the
	## files the host refused (over its bound of 64), then a line `ID\tSIZE\tMIME\tNAME`
	## for each file. A web file input's one line (no count line) reads too.
	picked : Str -> { files : List(Io.FileInfo), refused : U64 }
	picked = |ev| {
		lines = ev.split_on("\n").keep_if(|l| l != "")
		(refused, rest) = match lines {
			[first, .. as more] if !first.contains("\t") => (U64.from_str(first) ?? 0, more)
			_ => (0, lines)
		}
		files = rest.map(
			|l| {
				parts = l.split_on("\t")
				{
					id: U32.from_str(parts.get(0) ?? "") ?? 0,
					size: U64.from_str(parts.get(1) ?? "") ?? 0,
					mime: parts.get(2) ?? "",
					name: Str.join_with(parts.drop_first(3), "\t"),
				}
			},
		)
		{ files, refused }
	}

	# ------------------------------------------------------------ stdio

	## The next line of standard input, without its line end.
	read_line! : Io(s) => Try(Str, [Eof, Canceled])
	read_line! = |io| {
		r = (io.call!)(10, 0, "", [])
		match r.status {
			2 => Err(Canceled)
			0 => Err(Eof)
			_ => Ok(r.text)
		}
	}

	## Write `text` and a line end to standard output. Queued: it never
	## waits, and lines keep their order. Dropped after cancel.
	print! : Io(s), Str => {}
	print! = |io, text| {
		_ = (io.call!)(11, 1, text, [])
		{}
	}

	## The same, to standard error.
	eprint! : Io(s), Str => {}
	eprint! = |io, text| {
		_ = (io.call!)(11, 2, text, [])
		{}
	}

	## Flush standard output and error, cancel every task, quit with `code`.
	## For tool mode (a pipe in, a pipe out, a progress window).
	exit! : Io(s), U8 => {}
	exit! = |io, code| {
		_ = (io.call!)(15, code.to_u64(), "", [])
		{}
	}

	# ------------------------------------------------------------ more tasks

	## Start `task!` beside this one. It belongs to the owner of this task's
	## tree (the view node's block, or the handler's block), not to this task:
	## it keeps running after this task ends. Fire and forget.
	run! : Io(s), (Io(s) => Try({}, [Canceled, ..e])) => {}
	run! = |io, task!| (io.start!)("", |c| finish!(c, task!(c)))

	## Start `task!` under `key`, owned as `run!`. The task with the same key
	## in the same key table (this item, or the top level) is canceled first:
	## the latest wins. Handlers (`ctx.latest!`) share that table.
	latest! : Io(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}
	latest! = |io, key, task!| (io.start!)(key, |c| finish!(c, task!(c)))

	## Start `task!` under `key`, owned as `run!`, unless a task runs under
	## `key` in the same key table: then nothing starts, and the running one
	## wins (`ctx.first!`, which shares the table).
	first! : Io(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}
	first! = |io, key, task!|
		(io.start!)(
			"",
			|c| {
				if (c.call!)(17, 1, key, []).status == 200 {
					finish!(c, task!(c))
				}
			},
		)

	## Cancel the task with this key in this key table, if it runs.
	cancel! : Io(s), Str => {}
	cancel! = |io, key| {
		_ = (io.call!)(12, 0, key, [])
		{}
	}

	# ------------------------------------------------------------ capabilities

	## What a narrowed `Io` may do (`restrict`): `net` HTTP and WebSockets,
	## `stdio` standard input and output and `exit!`, `files` the file system and
	## picked files, `storage` local and session storage, `processes` child
	## processes, `desktop` the clipboard, the microphone and camera, sounds, opening
	## URLs, notifications, environment variables. JS effects (`Js`) can do anything, so
	## they need all six. Time, random bytes, digests, the model and starting tasks are
	## always allowed.
	Allow : { net : Bool, stdio : Bool, files : Bool, storage : Bool, processes : Bool, desktop : Bool }

	## An `Io` that can do only what `allow` says: a denied operation answers
	## status 3 (`denied: <kind>`) without reaching the host, and the tasks it
	## starts inherit the restriction. Give a library the narrowed `Io`, so it
	## cannot read files or start programs it has no business with. This is
	## attenuation, not a sandbox: code that is handed the full `Io` keeps it.
	restrict : Io(s), Io.Allow -> Io(s)
	restrict = |io, allow| {
		call!: |kind, n, text, bytes|
			if allowed(allow, kind) {
				(io.call!)(kind, n, text, bytes)
			} else {
				{ status: 3, num: 0, text: "denied: ${kind.to_str()}", body: [] }
			},
		write!: io.write!,
		model!: io.model!,
		start!: |key, child!| (io.start!)(key, |c| child!(Io.restrict(c, allow))),
	}

	## The group of an operation kind (DESIGN.md 5.3), for `restrict` and core `Grant`: `Net`
	## HTTP, WebSockets and TCP; `Stdio` standard input and output and `exit!`; `Files` paths,
	## picked files, folders and SQLite; `Storage` local and session storage; `Desktop` the
	## clipboard, the microphone and camera, sounds, opening URLs, notifications, environment
	## variables, print and announce; `Processes` child processes; `Js` JS effects; `Free`
	## time, random bytes, digests, keys, the model, tasks, workers and the region.
	Group : [Net, Stdio, Files, Storage, Desktop, Processes, Js, Free]

	## The group of `kind`: 1, 19 to 28, 105 to 109 (HTTP transfers) and 210 to 213 (TCP)
	## `Net`; 10, 11, 15 `Stdio`; 30 to 39, 80 to 89, 166 (the waveform of a file), 190 to 198
	## (folders) and 220 to 226 (SQLite) `Files`; 70 to 79 `Storage`; 40 to 47, 160 to 179
	## (media, but 168, the permission state) and 180 to 188 `Desktop`; 50 to 59 `Processes`;
	## 230 to 239 `Js`; every other kind `Free`. The last kind in use is 241, the next free one is
	## 242. scripts/io-kinds.py has the owner of each kind.
	kind_group : U32 -> Io.Group
	kind_group = |kind|
		if kind == 1 or (kind >= 19 and kind <= 28) or (kind >= 105 and kind <= 109) or (kind >= 210 and kind <= 213) {
			Net
		} else if kind == 10 or kind == 11 or kind == 15 {
			Stdio
		} else if (kind >= 30 and kind <= 39) or (kind >= 80 and kind <= 89) or kind == 166 or (kind >= 190 and kind <= 198) or (kind >= 220 and kind <= 226) {
			Files
		} else if kind >= 70 and kind <= 79 {
			Storage
		} else if (kind >= 40 and kind <= 47) or (kind >= 160 and kind <= 179 and kind != 168) or (kind >= 180 and kind <= 188) {
			Desktop
		} else if kind >= 50 and kind <= 59 {
			Processes
		} else if kind >= 230 and kind <= 239 {
			Js
		} else {
			Free
		}

	# ------------------------------------------------------------ tests

	## For core `Js.faked`: an `Io` that answers an operation with `answer` where it gives one,
	## and sends it to the host where it gives `Err(Pass)`. The tasks it starts do the same.
	intercept : Io(s), (U32, U64, Str -> Try(Io.Answer, [Pass])) -> Io(s)
	intercept = |io, answer| {
		call!: |kind, n, text, bytes|
			match answer(kind, n, text) {
				Ok(a) => a
				Err(Pass) => (io.call!)(kind, n, text, bytes)
			},
		write!: io.write!,
		model!: io.model!,
		start!: |key, child!| (io.start!)(key, |c| child!(Io.intercept(c, answer))),
	}

	## For tests, with no host: HTTP answers from `script` (first entry with
	## the method and URL; `Network("no script entry")` when none), sleeps and
	## yields return at once, `read!` sees `model`, writes are dropped, a
	## `when!` that is not true at once gives `Canceled` (no writes happen),
	## started tasks do not run, `Task` combinators run their children in order.
	scripted : s, List({ method : Str, url : Str, status : U16, body : Str }) -> Io(s)
	scripted = |model, script| {
		call!: |kind, _, text, _|
			if kind == 1 {
				first = text.split_on("\n").first() ?? ""
				match script.find_first(|e| "${e.method} ${e.url}" == first) {
					Ok(e) => { status: e.status, num: 0, text: "", body: e.body.to_utf8() }
					Err(_) => { status: 0, num: 0, text: "no script entry", body: [] }
				}
			} else if kind == 0 {
				{ status: 7, num: 0, text: "", body: [] }
			} else if kind == 10 {
				{ status: 0, num: 0, text: "", body: [] }
			} else if kind == 13 {
				{ status: 2, num: 0, text: "", body: [] }
			} else {
				{ status: 200, num: 0, text: "", body: [] }
			},
		write!: |_, _| {},
		model!: |{}| (model, []),
		start!: |_, _| {},
	}

	## For platforms: one host operation by kind (`call!`).
	op! : Io(s), U32, U64, Str, List(U8) => Io.Answer
	op! = |io, kind, n, text, bytes| (io.call!)(kind, n, text, bytes)

	## For platforms: a write that also gets the env, to apply an `Out.Reply`.
	write_at! : Io(s), (s, List(U64) -> s) => {}
	write_at! = |io, f| (io.write!)(0, f)

	## For platforms: True when this `Io` is `scripted` (combinators then run
	## children in order on the caller's stack).
	is_scripted! : Io(s) => Bool
	is_scripted! = |io| (io.call!)(0, 0, "", []).status == 7
}

# The end of a task. `Canceled` is the normal end of a canceled task; another
# error goes to standard error with its value (the host adds the task path).
finish! : Io(s), Try({}, [Canceled, ..e]) => {}
finish! = |io, result|
	match result {
		Ok({}) => {}
		Err(Canceled) => {}
		Err(other) => {
			# The host prints it to standard error with the task's path.
			_ = (io.call!)(14, 0, Str.inspect(other), [])
			{}
		}
	}

# Whether `allow` lets an operation of `kind` through (`restrict`). JS effects can do
# anything, so they need all six groups.
allowed : Io.Allow, U32 -> Bool
allowed = |allow, kind|
	match Io.kind_group(kind) {
		Net => allow.net
		Stdio => allow.stdio
		Files => allow.files
		Storage => allow.storage
		Desktop => allow.desktop
		Processes => allow.processes
		Js => allow.net and allow.stdio and allow.files and allow.storage and allow.processes and allow.desktop
		Free => Bool.True
	}

expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	!allowed(none, 1) and !allowed(none, 105) and !allowed(none, 109) and allowed({ ..none, net: Bool.True }, 106) and allowed(none, 110) and !allowed(none, 30) and !allowed(none, 50) and !allowed(none, 70) and !allowed(none, 80) and allowed(none, 2) and allowed({ ..none, files: Bool.True }, 31) and allowed({ ..none, files: Bool.True }, 82) and !allowed({ ..none, files: Bool.True }, 71) and allowed({ ..none, storage: Bool.True }, 73)
}

# The name of a digest algorithm (`SHA-256`).
algorithm_name : [Sha1, Sha256, Sha384, Sha512] -> Str
algorithm_name = |alg|
	match alg {
		Sha1 => "SHA-1"
		Sha256 => "SHA-256"
		Sha384 => "SHA-384"
		Sha512 => "SHA-512"
	}

# An answer of a picked-file kind as a result: 2 canceled, 4 gone, 8 too large
# (`num` the size), any other failure unreadable (`text`).
file_answer : Io.Answer -> Try(Io.Answer, [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
file_answer = |a|
	match a.status {
		200 => Ok(a)
		2 => Err(Canceled)
		4 => Err(Gone)
		8 => Err(TooLarge(a.num))
		_ => Err(Unreadable(a.text))
	}

# The bytes of a picked-file answer.
file_bytes : Io.Answer -> Try(List(U8), [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
file_bytes = |a| file_answer(a).map_ok(|x| x.body)

# A save answer: 200 where it went, 7 dismissed.
saved : Io.Answer -> Try([Saved(Str), Dismissed], [Canceled, Gone, Unreadable(Str), TooLarge(U64)])
saved = |a| if (a.status == 7) Ok(Dismissed) else file_answer(a).map_ok(|x| Saved(x.text))

expect {
	p = Io.picked("1\n3\t21\ttext/plain\thello.txt\n4\t0\t\tempty")
	web = Io.picked("3\t79\ttext/plain\tnotes.txt")
	p.refused == 1 and p.files == [{ id: 3, size: 21, mime: "text/plain", name: "hello.txt" }, { id: 4, size: 0, mime: "", name: "empty" }] and web == { files: [{ id: 3, size: 79, mime: "text/plain", name: "notes.txt" }], refused: 0 }
}

expect {
	a = |status, text| { status, num: 21, text, body: [1] }
	saved(a(200, "/tmp/x")) == Ok(Saved("/tmp/x")) and saved(a(7, "")) == Ok(Dismissed) and file_bytes(a(8, "")) == Err(TooLarge(21)) and file_bytes(a(4, "")) == Err(Gone)
}

# An `Await` answer of kind 100 + k as an `Io.Answer` (`of_task`).
unpack : { status : U16, body : List(U8) } -> Io.Answer
unpack = |r| {
	n = r.body.len()
	if n < 12 {
		{ status: r.status, num: 0, text: "", body: r.body }
	} else {
		len = le_u64(r.body.sublist({ start: n - 4, len: 4 }))
		start = n - 12 - len
		{
			status: r.status,
			num: le_u64(r.body.sublist({ start: n - 12, len: 8 })),
			text: Str.from_utf8_lossy(r.body.sublist({ start, len })),
			body: r.body.take_first(start),
		}
	}
}

# Little-endian bytes as a number.
le_u64 : List(U8) -> U64
le_u64 = |bytes| bytes.fold_rev(0, |b, acc| acc * 256 + b.to_u64())

canceled_or_ok : Io.Answer -> Try({}, [Canceled])
canceled_or_ok = |r| if (r.status == 2) Err(Canceled) else Ok({})

expect le_u64([1, 2]) == 513

expect {
	r = unpack({ status: 200, body: [7, 7, 104, 105, 5, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0] })
	r.status == 200 and r.num == 5 and r.text == "hi" and r.body == [7, 7]
}

expect unpack({ status: 2, body: [] }).text == ""

# The groups of the system service kinds, at both ends of each range.
expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	desktop = { ..none, desktop: Bool.True }
	!allowed(none, 180) and !allowed(none, 188) and allowed(desktop, 180) and allowed(desktop, 188) and allowed(none, 168) and allowed(none, 189)
}

expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	files = { ..none, files: Bool.True }
	!allowed(none, 190) and !allowed(none, 198) and allowed(files, 190) and allowed(files, 198) and allowed(none, 199)
}

expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	net = { ..none, net: Bool.True }
	!allowed(none, 210) and !allowed(none, 213) and allowed(net, 210) and allowed(net, 213) and allowed(none, 209) and allowed(none, 214)
}

expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	files = { ..none, files: Bool.True }
	!allowed(none, 220) and !allowed(none, 226) and allowed(files, 220) and allowed(files, 226) and allowed(none, 219) and allowed(none, 227)
}

expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, storage: Bool.False, processes: Bool.False, desktop: Bool.False }
	allowed(none, 143) and allowed(none, 200) and allowed(none, 240)
}

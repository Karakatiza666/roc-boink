import Lens
import Out
import Await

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

	## The answer of one host operation (`call!`): status, number, text, bytes.
	## Status 2 means canceled for every kind that waits.
	Answer : { status : U16, num : U64, text : Str, body : List(U8) }

	Header : { name : Str, value : Str }

	## Left out: `method` GET, no `headers`, no `body`, `timeout_ms` 30 s (0: none),
	## `max_bytes` the host's limit (desktop: 256 MiB). A response body over
	## `max_bytes` fails the request with `HttpErr(Network("BodyTooLarge"))`.
	Request : { url : Str, method ?: Str, headers ?: List(Io.Header), body ?: List(U8), timeout_ms ?: U64, max_bytes ?: U64 }

	## A 4xx or 5xx is a response too.
	Response : { status : U16, headers : List(Io.Header), body : List(U8) }

	## The request did not complete (`Network`), or its timeout ran out.
	HttpErr : [HttpErr([Timeout, Network(Str)]), Canceled]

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
	## when it already is; else `f` runs again after each write to the model
	## (level-triggered: it sees the model after a write, not every value in
	## between). For a task that follows the model without being restarted:
	## a socket that syncs its subscriptions, a scheduler that fills free
	## slots, a submit that waits for checks.
	when! : Io(s), (s -> Try(a, e)) => Try(a, [Canceled])
	when! = |io, f| {
		# A cancellation point and the turn budget even when `f` is `Ok` at
		# once, so a loop whose write keeps its own condition true runs one
		# turn per frame instead of freezing the UI.
		io.yield!()?
		var $got = io.read!(f)
		while $got.is_err() {
			if (io.call!)(13, 0, "", []).status == 2 {
				return Err(Canceled)
			}
			$got = io.read!(f)
		}
		match $got {
			Ok(a) => Ok(a)
			Err(_) => Err(Canceled)
		}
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

	# ------------------------------------------------------------ HTTP

	## Send a request and wait for the response. Canceling the task aborts
	## the request.
	request! : Io(s), Io.Request => Try(Io.Response, Io.HttpErr)
	request! = |io, req| {
		limit = match req.?max_bytes {
			Ok(n) => [{ name: "boink-max-bytes", value: n.to_str() }]
			Err(_) => []
		}
		headers = (req.?headers ?? []).concat(limit)
		head = Str.join_with(headers.map(|h| "${h.name}\t${h.value}"), "\n")
		r = (io.call!)(1, req.?timeout_ms ?? 30_000, "${req.?method ?? "GET"} ${req.url}\n${head}", req.?body ?? [])
		match r.status {
			0 => Err(HttpErr(Network(r.text)))
			1 => Err(HttpErr(Timeout))
			2 => Err(Canceled)
			# Denied by `restrict` (no HTTP status is below 100).
			3 => Err(HttpErr(Network(r.text)))
			status => Ok({ status, headers: header_list(r.text), body: r.body })
		}
	}

	## GET `url`, the body as text. A status other than 2xx is `Status(code)`.
	get_text! : Io(s), Str => Try(Str, [HttpErr([Timeout, Network(Str)]), Canceled, Status(U16), BadUtf8])
	get_text! = |io, url| {
		res = io.request!({ url: url })?
		if res.status >= 200 and res.status < 300 {
			Str.from_utf8(res.body).map_err(|_| BadUtf8)
		} else {
			Err(Status(res.status))
		}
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

	## Cancel the task with this key in this key table, if it runs.
	cancel! : Io(s), Str => {}
	cancel! = |io, key| {
		_ = (io.call!)(12, 0, key, [])
		{}
	}

	# ------------------------------------------------------------ capabilities

	## What a narrowed `Io` may do (`restrict`): `net` HTTP and WebSockets,
	## `stdio` standard input and output and `exit!`, `files` the file system,
	## `processes` child processes, `desktop` the clipboard, opening URLs,
	## notifications, environment variables. Time, the model and starting tasks
	## are always allowed.
	Allow : { net : Bool, stdio : Bool, files : Bool, processes : Bool, desktop : Bool }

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

	# ------------------------------------------------------------ tests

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

# The kind groups of `restrict` (DESIGN.md 5.3): 1, 19 to 28 net; 10, 11, 15
# stdio; 30 to 39 files; 40 to 47 desktop; 50 to 59 processes; the rest
# (time, keys, the model, tasks) always.
allowed : Io.Allow, U32 -> Bool
allowed = |allow, kind|
	if kind == 1 or (kind >= 19 and kind <= 28) {
		allow.net
	} else if kind == 10 or kind == 11 or kind == 15 {
		allow.stdio
	} else if kind >= 30 and kind <= 39 {
		allow.files
	} else if kind >= 40 and kind <= 47 {
		allow.desktop
	} else if kind >= 50 and kind <= 59 {
		allow.processes
	} else {
		Bool.True
	}

expect {
	none = { net: Bool.False, stdio: Bool.False, files: Bool.False, processes: Bool.False, desktop: Bool.False }
	!allowed(none, 1) and !allowed(none, 30) and !allowed(none, 50) and allowed(none, 2) and allowed({ ..none, files: Bool.True }, 31)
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
le_u64 = |bytes| bytes.rev().fold(0, |acc, b| acc * 256 + b.to_u64())

canceled_or_ok : Io.Answer -> Try({}, [Canceled])
canceled_or_ok = |r| if (r.status == 2) Err(Canceled) else Ok({})

header_list : Str -> List({ name : Str, value : Str })
header_list = |text|
	text.split_on("\n").keep_oks(
		|line|
			match line.split_first("\t") {
				Ok({ before, after }) => Ok({ name: before, value: after })
				Err(e) => Err(e)
			},
	)

expect le_u64([1, 2]) == 513

expect {
	r = unpack({ status: 200, body: [7, 7, 104, 105, 5, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0] })
	r.status == 200 and r.num == 5 and r.text == "hi" and r.body == [7, 7]
}

expect unpack({ status: 2, body: [] }).text == ""

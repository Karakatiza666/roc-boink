import core.Template exposing [Block]

## The hosted functions of the Android platform: the macOS platform's set (platforms/macos/Host.roc),
## so the glue is the same (A3). Private to
## the platform: only `ctx_for` and `await_for` in main.roc call them, so a reply is typed
## on the model of its block. A type variable appears only inside a `Box`: the host passes
## pointers and drops a value it holds through the erased-callable drop, never by its layout.
##
## Stage 1 (timers, log, edits): as the web host, no fibers. A reply is a boxed function
## that the host calls at reply time, if the block is still mounted, with the model, the
## env of the block and the payload, and that gives the new model. All replies take one
## record type, so Roc boxes them at one place.
##
## Tasks (step M9, decision D6): `Io` tasks on the Zig scheduler of the engine adapter
## (`engine/tasks.zig`, on fibers, main thread only), with the names and types of the
## desktop platform's (platforms/dvui/Host.roc). `block` is the handle of a mounted block
## (0 is the root block). From a running task, `start!` and `call!` find the task through
## the host's current fiber.
##
## Awaits (step M10, AW6 step 6.5b): an await's task is owned by its pending part's block
## (the adapter's `startAwait`), and its end hands the settled part's table to `settle!`.
Host :: [].{

	## A block, typed by its model: `model!` gives the model of the type the caller names
	## (Roc nightly-2026-12-24 and later need a typed handle for a type variable in a hosted result).
	Model(m) := [Model(Block)]

	## A child or job id, typed by its result: `work_take!` gives the thunk of the type the caller
	## names (Roc nightly-2026-12-24 and later need a typed handle for a type variable in a hosted result).
	Child(a) := [Child(U64)]

	## block, key ("": none), delay in ms. The reply gets the time. A new timer with
	## the same key replaces the old one.
	timer! : Block, Str, U64, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## Drop the timer with this key.
	cancel! : Str => {}

	## An effect that this stage of the host does not run (a digest, the URL).
	## The host calls the reply after the turn with status 0 and empty fields, as a
	## failed request, so the app does not wait for ever.
	fail! : Block, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## The grants of the app (core `App.grants`), a line for each name and for each granted
	## origin of HTTP. Called once, before `init!`, and only for an app with `grants`.
	grants! : Str => {}

	log! : Str => {}

	## An edit report of the running handler (`Ctx.say!` kind 10, docs/BOINK_WRITES.md
	## 3.4): its name (`append`, `remove`, ...) and its numbers split by a space. The
	## host passes it to the engine during the handler (outside one, the engine
	## ignores it).
	edit! : Str, Str => {}

	## Every core `Io` operation, by kind (`docs/gpu/DESIGN.md` 5.3): 2 sleep, 3 yield,
	## 5 the time, 11 and 14 a log line, 12 and 17 keys, 13 the wait for a write, 1 HTTP
	## (M12: text `METHOD URL` and a `name\tvalue` line for each header, the body, the timeout
	## in ms; the answer is a status, 0 a network error with the message as text, 1 a timeout,
	## else the response's status with its headers as text). Status 2 is "canceled" for every
	## kind that waits. The others answer status 0 (files and storage come in M11 and M13).
	call! : U32, U64, Str, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }

	## Apply a write to the model through `block`'s env, now (mode 0) or when the current
	## scope of the running task ends (mode 1, `Io.defer!`). The bits from 8 up of the mode
	## name a writer (docs/BOINK_TASK_WRITES.md 3.3). The host calls the box with the model
	## and the env at the time it applies it.
	write! : Block, U32, Box(({ model : Box(m), env : List(U64) } -> Box(m))) => {}

	## The model now (the host adds a reference) and the env of `block`.
	model! : Host.Model(m) => Box(m)
	env! : Block => List(U64)

	## Start a task. From a handler: owned by `block`. From a task: owned by the owner of
	## the running task. Key "" for none.
	start! : Block, Str, Box(({} => {})) => {}

	## Cancel the task with this key in `block`'s key table.
	cancel_key! : Block, Str => {}

	## Dev mode on (`boink dev`, `engine/dev.zig`): only an app whose `main` has `dev` calls
	## it, so only such an app reaches the adapter's dev code (the poll, the swap, the model
	## kept over a restart).
	dev! : {} => {}

	## The app lists services (`core.Worker`): the host links and starts their code. Called once,
	## before `init!`.
	services! : {} => {}

	## The end of an await task (`View.await`, docs/BOINK_TASK_WRITES.md 4.3): the table of
	## its settled part (op 0 its render closure, then the part), for the await whose
	## pending part is block `block`, the task's owner. The host swaps it in for the
	## pending part, or drops it when that block is no longer the await's pending block
	## (or the task was canceled).
	settle! : Block, Box(Template(a)) => {}

	## Workers (step M18, `engine/workers.zig`): ask the host to run job `f` on a worker
	## thread. `spec` is `NAME\tTIMEOUT_MS\tON_CANCEL` (0 stop, 1 finish). `f` is pure: it
	## runs off the main thread and reaches no hosted function. Its result is a thunk, so
	## the host can drop an answer nobody takes without its type. From a task only; the
	## job's id (0: refused). `call!` kind 143 waits for it: 3 done, 2 canceled, 7 timed
	## out, 11 lost (the text says why), 12 refused.
	work! : Str, Box(({} -> Box(({} -> a)))) => U64

	## The answer of a job that kind 143 gave as done: the thunk, which the host hands over
	## (it keeps no reference). Once per job.
	work_take! : Host.Child(a) => Box(({} -> a))
}

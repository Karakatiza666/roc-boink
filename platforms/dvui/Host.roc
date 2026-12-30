import core.Template exposing [Block]

## The hosted functions of the desktop platform. Private: only `main.roc`
## (`io_for`, `ctx_for`), `Task` and `WebSocket` call them. A type variable
## appears only inside a `Box`: the host passes pointers and drops a value it
## holds through the erased-callable drop, never by its layout.
##
## `block` is the handle of a mounted block (0 is the root block). From a
## running task, `start!`, `cancel_key!` and the waits find the task through
## the host's "current fiber"; the `block` argument then only says which
## part's env and model the `Io` reads.
Host :: [].{

	## A block, typed by its model: `model!` gives the model of the type the caller names
	## (Roc nightly-2026-12-24 and later need a typed handle for a type variable in a hosted result).
	Model(m) := [Model(Block)]

	## A child or job id, typed by its result: `take!` gives the thunk of the type the caller
	## names (Roc nightly-2026-12-24 and later need a typed handle for a type variable in a hosted result).
	Child(a) := [Child(U64)]

	## Every core `Io` operation, by kind (`docs/gpu/DESIGN.md` 5.3). Status 2 is
	## "canceled" for every kind that waits.
	call! : U32, U64, Str, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }

	## Apply a write to the model through `block`'s env, now (mode 0) or when
	## the current scope of the running task ends (mode 1, `Io.defer!`). The
	## host calls the box with the model and the env at the time it applies it.
	write! : Block, U32, Box(({ model : Box(m), env : List(U64) } -> Box(m))) => {}

	## The model now (the host adds a reference) and the env of `block`.
	model! : Host.Model(m) => Box(m)
	env! : Block => List(U64)

	## Start a task. From a handler (or a task node's starter): owned by
	## `block`. From a task: owned by the owner of the running task's tree.
	## Key "" for none; else the task with that key in the same key table is
	## canceled first.
	start! : Block, Str, Box(({} => {})) => {}

	## Cancel the task with this key in `block`'s key table (and the
	## debounce timer with that key).
	cancel_key! : Block, Str => {}

	## Dev mode on (`boink dev`, host `dev.zig`): only an app whose `main` has `dev` calls it,
	## so only such an app reaches the host's dev code (the poll, the swap, the model kept).
	dev! : {} => {}

	## An edit report of the running handler (`Ctx.edit!`, `say!` kind 10,
	## docs/BOINK_WRITES.md 3.4, W5): its name (`append`, `remove`, ...) and its
	## numbers split by a space. The host passes it to the engine during the
	## handler (outside one, the engine ignores it).
	edit! : Str, Str => {}

	## Start a child of the current scope of the running task. The result is
	## a thunk, so the host can drop a result nobody took without its type.
	spawn! : Box(({} => Box(({} -> a)))) => U64

	## Wait for a child: 3 done, 2 canceled (the child, or the waiter).
	join! : U64 => U16

	## The result of a done child. The host adds a reference: take it again.
	take! : Host.Child(a) => Box(({} -> a))

	## Wait until one of these children has ended; its index.
	first! : List(U64) => U64

	## Open a scope in the running task. Close it: run its defers, cancel its
	## children and connections that still run, and wait until they have ended.
	scope_open! : {} => U64
	scope_close! : U64 => {}

	## The app lists services (`core.Worker`): the host links and starts their code. Called once,
	## before `init!`.
	services! : {} => {}

	## The app has the field `editor` (core `App`): the host links and starts the code of
	## `code_editor`. Called once, before `init!`.
	editor! : {} => {}

	## The end of an await task (`View.await`, docs/BOINK_TASK_WRITES.md 4.3): the table of
	## its settled part (op 0 its render closure, then the part), for the await whose
	## pending part is block `block`, the task's owner. The host swaps it in for the
	## pending part, or drops it when that block is no longer the await's pending block.
	settle! : Block, Box(Template(a)) => {}

	## WebSocket operations on host-owned connections, by kind (`docs/gpu/DESIGN.md` 5.3).
	ws! : U32, U64, U64, List(U8) => { status : U16, num : U64, text : Str, body : List(U8) }
}

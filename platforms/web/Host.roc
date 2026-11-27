import core.Template

## Functions the host implements, one for each JS feature. Private to the
## platform: only `Ctx` calls them (through `ctx_for` in main.roc), so a reply
## is typed on the model of its block (docs/BOINK_SIGNALS.md, 7).
## The first argument of a function with a reply is the handle of the block
## that started it. The host calls the boxed reply at reply time, if the block
## is still mounted, with the model, the env of the block and the payload. It
## gives the new model. All replies take one record type, so Roc boxes them at
## one place: HTTP sets `status`, `headers` and `body`, a timer `time`, a digest
## `body`, the URL `value`. The host splits the HTTP headers from JS
## ("name\tvalue" lines) into the list, so Roc has no parse code.
Host :: [].{

	## method, url, headers, body, timeout in ms (0: none). Status 0: no response, 1: timeout.
	http! : U32, Str, Str, List({ name : Str, value : Str }), List(U8), U64, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## method, url, headers, file id. The browser sends the bytes of the picked file.
	http_file! : U32, Str, Str, List({ name : Str, value : Str }), U32, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## key ("": none), delay in ms. The reply gets the time. A new timer with the same key replaces the old one.
	timer! : U32, Str, U64, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## Drop the timer with this key.
	cancel! : Str => {}

	## algorithm, bytes. The reply gets the hash (no bytes on failure).
	digest! : U32, Str, List(U8), Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## algorithm, file id.
	digest_file! : U32, Str, U32, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## The reply gets the current URL.
	url! : U32, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	log! : Str => {}

	navigate! : Str => {}

	push_url! : Str => {}

	replace_url! : Str => {}

	## port name, value.
	port! : Str, Str => {}

	## An edit report of the running handler (`Ctx.say!` kind 10, docs/BOINK_WRITES.md
	## 3.4): its name (`append`, `remove`, ...) and its numbers split by a space.
	edit! : Str, Str => {}

	show_modal! : Str => {}

	close_modal! : Str => {}

	## Experimental (docs 5.3): keep a direct-style task. JS runs it later
	## with JSPI. The task gives the reply, which the host applies at the end.
	task! : U32, Box((U32 => Box(({ model : Box(a), env : List(U64) } -> Box(a))))) => {}

	## For `Io` tasks (core `Ctx.access!`, `Io.of_task`): mode 0 applies the
	## write to the model now (dropped once the task is canceled), 1 keeps it for
	## the end of the task (`Io.defer!`), 2 only reads. Gives the model after it
	## and the env of the task's block. Only in a running task; the host knows which.
	access! : U32, Box(({ model : Box(a), env : List(U64) } -> Box(a))) => { model : Box(a), env : List(U64) }

	## Experimental: wait in a task (JSPI) for kind, number, text a, text b,
	## bytes c. Gives a status (0: no result) and the body. Kinds: `Await.roc`;
	## 100 + k: `Io.call!` kind k. The `Io` kinds that do not wait (now, print,
	## keys, the mode probe, `WebSocket.send!`, ...) answer at once without
	## suspending the task, and also work outside a task.
	wait! : U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) }

	## `Task.spawn!` (pf.Task): start a child of the running task in its current
	## scope. The result is a thunk, so the host can drop a result nobody took
	## without its type. Gives the child's id.
	spawn! : Box(({} => Box(({} -> a)))) => U64

	## The result of a child that ended (`Task.await!`). The host adds a reference.
	take! : U64 => Box(({} -> a))

	## The end of an await task (`View.await`, docs/BOINK_TASK_WRITES.md 4.3): the table of
	## its settled part (op 0 its render closure, then the part), for the await whose
	## pending part is block `block`, the task's owner. The host swaps it in for the
	## pending part, or drops it when that block is no longer the await's pending block.
	settle! : U32, Box(Template(a)) => {}
}

## The hosted functions of the macOS platform, stage 1 (docs/TEMPLATE_TARGETS.md 3.5:
## timers). Private to the platform: only `ctx_for` in main.roc calls them, so a reply
## is typed on the model of its block. The host (the Zig engine adapter of T13 and the
## Swift backend of T14) implements them as the web host does: no fibers, a reply is a
## boxed function that the host calls at reply time, if the block is still mounted,
## with the model, the env of the block and the payload, and that gives the new model.
## All replies take one record type, so Roc boxes them at one place. Effects stage 2
## (HTTP, files, storage; T17, after the probe T4f) adds functions here.
Host :: [].{

	## block, key ("": none), delay in ms. The reply gets the time. A new timer with
	## the same key replaces the old one.
	timer! : U32, Str, U64, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	## Drop the timer with this key.
	cancel! : Str => {}

	## An effect that this stage of the host does not run (HTTP, a digest, the URL).
	## The host calls the reply after the turn with status 0 and empty fields, as a
	## failed request, so the app does not wait for ever.
	fail! : U32, Box(({ model : Box(a), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(a))) => {}

	log! : Str => {}

	## An edit report of the running handler (`Ctx.say!` kind 10, docs/BOINK_WRITES.md
	## 3.4): its name (`append`, `remove`, ...) and its numbers split by a space. The
	## host passes it to the engine during the handler (outside one, the engine
	## ignores it).
	edit! : Str, Str => {}
}

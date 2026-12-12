# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
import Out
import Await
import Io
import Stored

## The capability a handler gets to start effects (docs/BOINK_SIGNALS.md, 5.1).
## The fields are the primitives of the platform: `send!` takes an `Effect`
## and its reply, and calls the hosted function of that effect, or starts a
## direct-style task. The host applies the
## reply to the model at reply time. Apps use the methods below. Their replies
## are `X -> (s -> s)`, with a fixed `X` for each method, so a reply of the
## wrong type is a type error.
Ctx(s) := {
	## One primitive for all effects with a reply and for tasks, with one
	## reply type: `zoom` lifts it with one closure, and the platform boxes a
	## reply at one place, so the reply code is not repeated for each effect
	## (docs 7.2). A field per kind costs code in each zoom (DESIGN.md,
	## implementation notes, phase 3 follow-up).
	send! : Ctx.Send(s) => {},

	## The effects without a reply. Kinds: 1 cancel (`a` key), 2 log, 6
	## port (`a` name, `b` value; the router's commands are sends on `boink.nav`, see `Router`),
	## 7 show modal, 8 close modal (`a` selector), 9 focus, 10 edit report, 11 the
	## next task start is owned by the app's root block (`root`), 12 cancel (`a` key)
	## in the root block's key table, 13 release a captured pointer (`a` its id), 14 end
	## the pointer lock. 3 to 5 are free since the router.
	say! : U8, Str, Str => {},

	## For `Io` tasks: `access!(mode, reply)` applies `reply` to the part
	## (mode 0 now, 1 at the end of the task's current scope, 2 not at all: a
	## read) and gives the part after it and the env of the task's block now
	## (the zoom reads the part with it, so a moved item reads its new place).
	## A platform without `Io` tasks gives a function that crashes. `zoom`
	## lifts it with the same closure kind as replies, so the task support of a
	## part is one closure (DESIGN.md, implementation notes).
	access! : U32, Out.Reply(s) => (s, List(U64)),
}.{

	## How a part reads and writes its place in the whole: the zoom of core
	## `Lift`. `step` is the env entries it uses (0 for `focus`, 1 for `each`).
	## `drop_self`: the zoom of an item of a stored list, shown index for index
	## (`each`, `each_sel`, `each_with`): its `drop` removes the item at its
	## index or nothing, so a `remove_if` is a drop-self handler (mode bit 8,
	## docs/BOINK_WRITES.md 3.3).
	Zoom(s, a) : {
		get : s, List(U64), U64 -> a,
		over : s, List(U64), U64, (a -> a) -> s,
		take! : s, List(U64), U64, (s, a => s) => s,
		put : s, List(U64), U64, a -> s,
		step : U64,
		list : Try((s, List(U64), U64, (U64, List(a) -> List(a)) -> s), [Pass]),
		drop : Try((s, List(U64), U64, (a -> Bool) -> s), [Pass]),
		select : Try((s, List(U64), U64 -> s), [Pass]),
		drop_self : Bool,
	}

	## What `send!` sends: an effect and its reply, or a direct-style task
	## (`Await`) that waits in place and gives its write at the end, owned by
	## the handler's block. `Io` tasks (`run!`, `latest!`) are `Task`s too
	## (`Io.of_task`), on the platforms that run them.
	Send(s) : [Reply(Ctx.Effect, (Ctx.Payload -> Out.Reply(s))), Task((Await => Out.Reply(s)))]

	## An effect with a reply, for the platform. `Call(kind, num, text, bytes)` is one
	## host operation of the `Io.call!` table (docs/gpu/DESIGN.md 5.3), the reply twin
	## of `Io.call!`: its payload is the answer (`status`, `time` the number, `value`
	## the text, `body` the bytes). A new operation is a new kind, not a new case, so
	## no platform's `ctx_for` grows. Kinds used here: 6 the current URL, 16 a digest,
	## 81 the digest of a picked file. `TestHost.call_op` names them in tests.
	Effect : [
		Http(Str, Str, List({ name : Str, value : Str }), List(U8), U64),
		HttpFile(Str, Str, List({ name : Str, value : Str }), U32),
		Timer(Str, U64),
		Call(U32, U64, Str, List(U8)),
	]

	## The reply data of all effects. Each effect sets its fields: HTTP
	## `status`, `headers`, `body`; a timer `time`; a `Call` all but `headers`.
	Payload : { status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str }

	## A handler with a Ctx: model, env, depth, event data, ctx.
	Act(s) : (s, List(U64), U64, Str, Ctx(s) => s)

	Header : { name : Str, value : Str }

	## An HTTP response. A 4xx or 5xx status is a response too.
	Response : { status : U16, headers : List(Ctx.Header), body : List(U8) }

	## The request did not complete, or its timeout ran out.
	HttpErr : [HttpErr([Timeout, NetworkError])]

	## `timeout_ms` 0 means no timeout.
	Request : { method : Str, url : Str, headers : List(Ctx.Header), body : List(U8), timeout_ms : U64 }

	Algorithm : [Sha1, Sha256, Sha384, Sha512]

	## Dev mode level 3 (docs/DEV-MODEL-KEEP.md): how the model goes over a rebuild.
	## `save` gives the model as text. After the rebuild, `init!` runs as on a fresh
	## start, then `load(text, fresh)` gives the model the view mounts with, or the
	## reason it cannot (then the app starts with `fresh`). An app exposes
	## `keep : Ctx.Keep(Model)`; the `keep` flavor of each platform calls it, and a
	## release build ignores it. The usual body uses the derived JSON codec:
	## `{ save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }`.
	## An alias, so a record of this type is a `Keep` with no conversion.
	Keep(s) : { save : s -> Try(Str, Str), load : Str, s -> Try(s, Str) }

	## Send `req`. `reply` gets the response or the transport error.
	request! : Ctx(s), Ctx.Request, (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	request! = |ctx, req, reply| (ctx.send!)(Reply(Http(req.method, req.url, req.headers, req.body, req.timeout_ms), |p| to_fn(reply(http_try(p)))))

	## GET `url`.
	get! : Ctx(s), Str, (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	get! = |ctx, url, reply| (ctx.send!)(Reply(Http("GET", url, [], [], 0), |p| to_fn(reply(http_try(p)))))

	## POST `body` to `url`.
	post! : Ctx(s), Str, List(U8), (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	post! = |ctx, url, body, reply| (ctx.send!)(Reply(Http("POST", url, [], body, 0), |p| to_fn(reply(http_try(p)))))

	## POST the picked file `file` (from `Html.on_file`) to `url`. The bytes stay in the browser.
	post_file! : Ctx(s), Str, U32, List(Ctx.Header), (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	post_file! = |ctx, url, file, headers, reply| (ctx.send!)(Reply(HttpFile("POST", url, headers, file), |p| to_fn(reply(http_try(p)))))

	## Run `reply` after `ms` milliseconds.
	after! : Ctx(s), U64, (s -> s) => {}
	after! = |ctx, ms, reply| (ctx.send!)(Reply(Timer("", ms), |_| to_fn(reply)))

	## The current time in milliseconds since the Unix epoch.
	now! : Ctx(s), (I64 -> (s -> s)) => {}
	now! = |ctx, reply| (ctx.send!)(Reply(Timer("", 0), |p| to_fn(reply(p.time))))

	## Run `reply` `ms` milliseconds after the last call with this `key`.
	## A new call with the same key starts the wait again and drops the old reply.
	debounce! : Ctx(s), Str, U64, (s -> s) => {}
	debounce! = |ctx, key, ms, reply| (ctx.send!)(Reply(Timer(key, ms), |_| to_fn(reply)))

	## Cancel the task with this key in this key table (this item, or the
	## top level), and drop the waiting `debounce!` with this key.
	cancel! : Ctx(s), Str => {}
	cancel! = |ctx, key| say!(ctx, 1, key, "")

	## Start `task!` after this handler: it sees the handler's write. It is
	## owned by this handler's block and ends at the latest when the block goes.
	run! : Ctx(s), (Io(s) => Try({}, [Canceled, ..e])) => {}
	run! = |ctx, task!| start!(ctx, "", 0, |io| finish!(io, task!(io)))

	## Start `task!` under `key`. The running task with the same key in this
	## key table (this item, or the top level) is canceled first: the latest
	## wins. Search as you type, autosave, a restartable timer. Tasks share
	## the table, so `io.latest!` and `ctx.latest!` with one key replace each other.
	latest! : Ctx(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}
	latest! = |ctx, key, task!| {
		Ctx.cancel!(ctx, key)
		start!(ctx, key, 0, |io| finish!(io, task!(io)))
	}

	## Start `task!` under `key`, unless a task runs under `key` in this key
	## table: then this call does nothing, and the running one wins. A double
	## submit, a second click on a button whose request is still out, a load
	## that is already loading. `latest!`'s twin (there the newest wins); the
	## tasks share one table, so `first!`, `latest!`, `io.first!` and
	## `io.latest!` with one key see each other, and `cancel!(key)` frees the key.
	first! : Ctx(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}
	first! = |ctx, key, task!| start!(ctx, key, 1, |io| finish!(io, task!(io)))

	## This `Ctx` with the app's root block as the owner of the tasks it starts,
	## and the root's key table for its keys. Every start mode works on it:
	## `ctx.root().run!(t)`, `.latest!(key, t)`, `.first!(key, t)`, `.cancel!(key)`.
	## A navigation, or the unmount of this handler's block, does not cancel such
	## a task (work that must outlive its page: save on leave, log out, analytics);
	## it ends with the app. Its writes still go to this part: its first read or
	## write of the part after the part went cancels it there (its next wait gives
	## `Canceled`), and that write is dropped, as any write to a gone part.
	root : Ctx(s) -> Ctx(s)
	root = |ctx| {
		send!: |q| {
			match q {
				Task(_) => say!(ctx, 11, "", "")
				Reply(_, _) => {}
			}
			(ctx.send!)(q)
		},
		say!: |kind, a, b| (ctx.say!)(if (kind == 1) 12 else kind, a, b),
		access!: ctx.access!,
	}

	## Hash `bytes` with Web Crypto. `reply` gets the hash, or no bytes on failure.
	digest! : Ctx(s), Ctx.Algorithm, List(U8), (List(U8) -> (s -> s)) => {}
	digest! = |ctx, alg, bytes, reply| (ctx.send!)(Reply(Call(16, 0, algorithm_name(alg), bytes), |p| to_fn(reply(body_of(p)))))

	## Hash the picked file `file` (from `Html.on_file`).
	digest_file! : Ctx(s), Ctx.Algorithm, U32, (List(U8) -> (s -> s)) => {}
	digest_file! = |ctx, alg, file, reply| (ctx.send!)(Reply(Call(81, file.to_u64(), algorithm_name(alg), []), |p| to_fn(reply(body_of(p)))))

	## The current URL: path, query and fragment.
	current_url! : Ctx(s), (Str -> (s -> s)) => {}
	current_url! = |ctx, reply| (ctx.send!)(Reply(Call(6, 0, "", []), |p| to_fn(reply(value_of(p)))))

	## A file the user picked (a file button, a file input) or dropped (a drop zone).
	## The effects below name it by `id`. `Html.FileInfo` is this type.
	FileInfo : Io.FileInfo

	## Why an operation on a picked file failed (`Io.FileErr`).
	FileErr : Io.FileErr

	## The files of a `files` event (`onfiles`, a file button or a drop zone; a web
	## file input's `change` reads too) and how many the host refused: it keeps at
	## most 64 picked files, so release those you are done with (`release_file!`).
	picked : Str -> { files : List(Ctx.FileInfo), refused : U64 }
	picked = |ev| Io.picked(ev)

	## Read `stored`: its value, or why there is none (`Missing`: nothing stored; `Invalid`:
	## the bytes do not decode; `Failed`: the host could not read). `r ?? m.x` keeps a value,
	## a `match` reads the reason.
	load! : Ctx(s), Stored(a), (Try(a, Stored.ReadErr) -> (s -> s)) => {}
	load! = |ctx, st, reply| (ctx.send!)(Reply(Call(Stored.get_kind(st), Stored.area_num(st.area), st.name, []), |p| to_fn(reply(read_stored(st, p)))))

	## Keep `value` in `stored`. The reply says whether it was kept (`Quota`: the store is full;
	## `Unencodable`: the value has no encoding; `Failed`: the host could not write). A reply
	## that ignores the result is `|_| |m| m`. The reply comes when the host has written.
	store! : Ctx(s), Stored(a), a, (Try({}, Stored.WriteErr) -> (s -> s)) => {}
	store! = |ctx, st, value, reply|
		match Stored.encode(st, value) {
			Ok(bytes) => (ctx.send!)(Reply(Call(Stored.set_kind(st), Stored.area_num(st.area), st.name, bytes), |p| to_fn(reply(wrote_stored(p)))))
			Err(Unencodable(why)) => (ctx.send!)(Reply(Timer("", 0), |_| to_fn(reply(Err(Unencodable(why))))))
		}

	## Remove `stored`. The reply says whether the host could.
	forget! : Ctx(s), Stored(a), (Try({}, [Failed(Str)]) -> (s -> s)) => {}
	forget! = |ctx, st, reply| (ctx.send!)(Reply(Call(72, Stored.area_num(st.area), st.name, []), |p| to_fn(reply(done_stored(p)))))

	## The app's keys in an area, sorted.
	stored_keys! : Ctx(s), Stored.Area, (Try(List(Str), [Failed(Str)]) -> (s -> s)) => {}
	stored_keys! = |ctx, area, reply| (ctx.send!)(Reply(Call(73, Stored.area_num(area), "", []), |p| to_fn(reply(keys_stored(p)))))

	## Remove every key of the app in an area (the app's keys only: other apps on the same
	## origin keep theirs).
	clear_stored! : Ctx(s), Stored.Area, (Try({}, [Failed(Str)]) -> (s -> s)) => {}
	clear_stored! = |ctx, area, reply| (ctx.send!)(Reply(Call(76, Stored.area_num(area), "", []), |p| to_fn(reply(done_stored(p)))))

	## Ask the browser not to evict the app's storage (`navigator.storage.persist()`); `Ok(Bool.False)`
	## when it refuses. The native hosts keep the storage in a file and answer `Ok(Bool.True)`.
	durable_storage! : Ctx(s), (Try(Bool, [Failed(Str)]) -> (s -> s)) => {}
	durable_storage! = |ctx, reply| (ctx.send!)(Reply(Call(77, 0, "", []), |p| to_fn(reply(durable_stored(p)))))

	## The bytes of the picked file `file`. A file over 256 MiB is `TooLarge`: read
	## a range of it.
	read_file! : Ctx(s), U32, (Try(List(U8), Ctx.FileErr) -> (s -> s)) => {}
	read_file! = |ctx, file, reply| (ctx.send!)(Reply(Call(80, file.to_u64(), "", []), |p| to_fn(reply(file_try(p).map_ok(|a| a.body)))))

	## The picked file `file` as UTF-8 text (`BadUtf8` when it is not).
	read_file_text! : Ctx(s), U32, (Try(Str, Ctx.FileErr) -> (s -> s)) => {}
	read_file_text! = |ctx, file, reply| (ctx.send!)(Reply(Call(80, file.to_u64(), "", []), |p| to_fn(reply(text_try(p)))))

	## At most `len` bytes of the picked file `file` from byte `start` (a preview).
	read_file_range! : Ctx(s), U32, U64, U64, (Try(List(U8), Ctx.FileErr) -> (s -> s)) => {}
	read_file_range! = |ctx, file, start, len, reply| (ctx.send!)(Reply(Call(80, file.to_u64(), "${start.to_str()}\t${len.to_str()}", []), |p| to_fn(reply(file_try(p).map_ok(|a| a.body)))))

	## Save `bytes` as a file the user places (a save panel; `name` the suggested
	## name). `Saved` gives where it went, `Dismissed` the user canceled. The web
	## starts a download, which has no answer: it is always `Saved(name)`.
	save_file! : Ctx(s), Str, List(U8), (Try([Saved(Str), Dismissed], Ctx.FileErr) -> (s -> s)) => {}
	save_file! = |ctx, name, bytes, reply| (ctx.send!)(Reply(Call(82, 0, name, bytes), |p| to_fn(reply(saved(p)))))

	## Save a copy of the picked file `file`, as `save_file!` (upstream's "Save Copy…").
	save_copy! : Ctx(s), U32, Str, (Try([Saved(Str), Dismissed], Ctx.FileErr) -> (s -> s)) => {}
	save_copy! = |ctx, file, name, reply| (ctx.send!)(Reply(Call(82, file.to_u64(), name, []), |p| to_fn(reply(saved(p)))))

	## A URL of the picked file `file` (web `blob:`, macOS `file://`), valid until
	## `release_file!`.
	file_url! : Ctx(s), U32, (Try(Str, Ctx.FileErr) -> (s -> s)) => {}
	file_url! = |ctx, file, reply| (ctx.send!)(Reply(Call(84, file.to_u64(), "", []), |p| to_fn(reply(file_try(p).map_ok(|a| a.text)))))

	## Drop the picked file `file` and its URL. A reload drops them all.
	release_file! : Ctx(s), U32 => {}
	release_file! = |ctx, file| (ctx.send!)(Reply(Call(83, file.to_u64(), "", []), ignore))

	## Write `msg` to the browser console.
	log! : Ctx(s), Str => {}
	log! = |ctx, msg| say!(ctx, 2, msg, "")

	## An edit report (docs/BOINK_WRITES.md 3.4, W5): the running handler changed the
	## list it names with `=` in its labels: `op` is `append`, `prepend`, `insert`, `remove`,
	## `swap`, `move`, `update` or `clear`, `nums` its numbers split by a space. `Html.on_edit`
	## reports for you. A host with read sets applies the reports; the others ignore them.
	edit! : Ctx(s), Str, Str => {}
	edit! = |ctx, op, nums| say!(ctx, 10, op, nums)

	## Send `value` to the JS handler of port `name` (`app.onPort`). A U+FEFF at the start of
	## `value` reaches the handler; `JSON.parse` refuses such a text.
	port_send! : Ctx(s), Str, Str => {}
	port_send! = |ctx, name, value| say!(ctx, 6, name, value)

	## Open the `<dialog>` at `selector` as a modal.
	show_modal! : Ctx(s), Str => {}
	show_modal! = |ctx, selector| say!(ctx, 7, selector, "")

	## Close the `<dialog>` at `selector`.
	close_modal! : Ctx(s), Str => {}
	close_modal! = |ctx, selector| say!(ctx, 8, selector, "")

	## Move the keyboard focus to the first element that matches `selector`,
	## after this update is on screen (a dialog's first field, a menu that just
	## opened, the button that opened it). Nothing when none matches. Both
	## platforms (milestone M5, `packages/ui`).
	focus! : Ctx(s), Str => {}
	focus! = |ctx, selector| say!(ctx, 9, selector, "first")

	## `focus!` on the last element that matches `selector` (a focus trap's
	## wrap from the first field back to the last one).
	focus_last! : Ctx(s), Str => {}
	focus_last! = |ctx, selector| say!(ctx, 9, selector, "last")

	## Release the pointer `id` (`e.id`) that an `onpointerdown|capture` handler took,
	## after this update: its moves go to the element under it again, and the capturing
	## element gets no `pointerup` or `pointercancel` for it.
	release_pointer! : Ctx(s), U64 => {}
	release_pointer! = |ctx, id| say!(ctx, 13, id.to_str(), "")

	## End the pointer lock of an `onpointerdown|lock` handler, after this update. The
	## element's `onlock` gets false.
	unlock_pointer! : Ctx(s) => {}
	unlock_pointer! = |ctx| say!(ctx, 14, "", "")

	## Experimental (docs 11.8): run `task!` after this handler, in direct
	## style. It can wait in place (`aw.fetch!(url)`). Its result is the write,
	## applied to the model when the task ends. Needs JSPI in the browser.
	spawn! : Ctx(s), (Await => (s -> s)) => {}
	spawn! = |ctx, task!| (ctx.send!)(Task(|aw| to_fn(task!(aw))))

	## Lowercase hex of `bytes`.
	to_hex : List(U8) -> Str
	to_hex = |bytes| {
		digits = "0123456789abcdef".to_utf8()
		Str.from_utf8_lossy(bytes.fold([], |acc, b| acc.append(digits.get((b // 16).to_u64()) ?? '0').append(digits.get((b % 16).to_u64()) ?? '0')))
	}

	## A Ctx with no host. It drops each request.
	none : {} -> Ctx(s)
	none = |{}| { send!: |_| {}, say!: |_, _, _| {}, access!: |_, _| crash "Ctx.none runs no tasks" }

	## The Ctx of a part at depth `d`, made from the Ctx of the whole with the
	## zoom that lifts its holes and handlers. Replies and task writes are
	## lifted with `z.over`, task reads with `z.get`.
	zoom : Ctx(s), Ctx.Zoom(s, a), U64 -> Ctx(a)
	zoom = |ctx, z, d| {
		# The closures capture the zoom fields they call, not the zoom, as the lifted
		# closures of `Lift` do. A closure that captured the zoom record carried every
		# lambda set of the zoom; with lambda-set specialization (Roc nightly-2026-11-20 and
		# later) a view with effectful handlers then did not finish compiling at
		# `--opt=speed` (docs/gpu/roc-compiler-bugs.md, RN1b).
		get = z.get
		over = z.over
		step = z.step
		{
			send!: |q| (ctx.send!)(lift_send(q, over, step)),
			say!: ctx.say!,
			# The env comes from the host with the model, so a read after a keyed move reads the moved item.
			access!: |mode, r| {
				(s, env) = (ctx.access!)(mode, lift_reply(r, over, step))
				(get(s, env, d), env)
			},
		}
	}
}

# How a part writes the whole: the `over` and `step` of its zoom.
Over(s, a) : (s, List(U64), U64, (a -> a) -> s)

lift_send : Ctx.Send(a), Over(s, a), U64 -> Ctx.Send(s)
lift_send = |q, over, step|
	match q {
		Reply(e, reply) => Reply(e, |p| lift_reply(reply(p), over, step))
		Task(task!) => Task(|aw| lift_reply(task!(aw), over, step))
	}

# A reply of the part, lifted to the whole. The host gives the env at reply time.
lift_reply : Out.Reply(a), Over(s, a), U64 -> Out.Reply(s)
lift_reply = |f, over, step| |s, env, d| over(s, env, d, |a| f(a, env, d + step))

# Start an `Io` task as a direct-style task of the platform. Under a key, the
# task first takes the key (kind 17). `mode` 1 takes it only when no task holds
# it: else the host answers 7 and the task ends without running (`first!`).
# Its end write is the identity.
start! : Ctx(s), Str, U64, (Io(s) => {}) => {}
start! = |ctx, key, mode, task!|
	(ctx.send!)(
		Task(
			|aw| {
				io = Io.of_task(aw, ctx.access!, |k, child!| start!(ctx, k, 0, child!))
				if key == "" or io.op!(17, mode, key, []).status == 200 {
					task!(io)
				}
				|s, _, _| s
			},
		),
	)

# The end of a task: `Canceled` is quiet, another error goes to standard error.
finish! : Io(s), Try({}, [Canceled, ..e]) => {}
finish! = |io, result|
	match result {
		Ok({}) => {}
		Err(Canceled) => {}
		Err(other) => {
			# The host prints it to standard error with the task's path.
			_ = io.op!(14, 0, Str.inspect(other), [])
			{}
		}
	}

# An effect without a reply.
say! : Ctx(s), U8, Str, Str => {}
say! = |ctx, kind, a, b| (ctx.say!)(kind, a, b)

# Fields of a payload. A `match` takes them out, so the payload is not kept
# shared (docs 7.4).
body_of : Ctx.Payload -> List(U8)
body_of = |p|
	match p {
		{ body, status: _, headers: _, time: _, value: _ } => body
	}

# A reply that changes nothing (storage writes, `release_file!`).
ignore : Ctx.Payload -> Out.Reply(s)
ignore = |_| |s, _, _| s

# Storage answers (`Stored` reads the status, the text and the body).
read_stored : Stored(a), Ctx.Payload -> Try(a, Stored.ReadErr)
read_stored = |st, p|
	match p {
		{ status, value, body, headers: _, time: _ } => Stored.read(st, status, value, body)
	}

wrote_stored : Ctx.Payload -> Try({}, Stored.WriteErr)
wrote_stored = |p|
	match p {
		{ status, value, body: _, headers: _, time: _ } => Stored.wrote(status, value)
	}

done_stored : Ctx.Payload -> Try({}, [Failed(Str)])
done_stored = |p|
	match p {
		{ status, value, body: _, headers: _, time: _ } => Stored.done(status, value)
	}

keys_stored : Ctx.Payload -> Try(List(Str), [Failed(Str)])
keys_stored = |p|
	match p {
		{ status, value, body, headers: _, time: _ } => if (status == 200) Ok(Stored.keys(body)) else Err(Failed(value))
	}

# Durable storage: 200 with `time` 1 granted, 0 refused.
durable_stored : Ctx.Payload -> Try(Bool, [Failed(Str)])
durable_stored = |p|
	match p {
		{ status, value, time, body: _, headers: _ } => if (status == 200) Ok(time == 1) else Err(Failed(value))
	}

# A picked-file answer: 4 gone, 8 too large (the size in `time`), else unreadable (the text).
file_try : Ctx.Payload -> Try({ text : Str, body : List(U8) }, Ctx.FileErr)
file_try = |p|
	match p {
		{ status, value, body, time, headers: _ } =>
			match status {
				200 => Ok({ text: value, body })
				4 => Err(Gone)
				8 => Err(TooLarge(time.to_u64_wrap()))
				_ => Err(Unreadable(value))
			}
	}

# A picked file's bytes as UTF-8 text.
text_try : Ctx.Payload -> Try(Str, Ctx.FileErr)
text_try = |p|
	match file_try(p) {
		Ok(a) => Str.from_utf8(a.body).map_err(|_| BadUtf8)
		Err(e) => Err(e)
	}

# A save answer: 200 where it went, 7 dismissed.
saved : Ctx.Payload -> Try([Saved(Str), Dismissed], Ctx.FileErr)
saved = |p| if (p.status == 7) Ok(Dismissed) else file_try(p).map_ok(|a| Saved(a.text))

value_of : Ctx.Payload -> Str
value_of = |p|
	match p {
		{ value, status: _, headers: _, body: _, time: _ } => value
	}

to_fn : (s -> s) -> Out.Reply(s)
to_fn = |f| |s, _, _| f(s)

# The raw status is also the transport channel: 0 did not complete, 1 timed out.
http_try : Ctx.Payload -> Try({ status : U16, headers : List({ name : Str, value : Str }), body : List(U8) }, [HttpErr([Timeout, NetworkError])])
http_try = |p|
	match p {
		{ status, headers, body, time: _, value: _ } =>
			if status == 0 {
				Err(HttpErr(NetworkError))
			} else if status == 1 {
				Err(HttpErr(Timeout))
			} else {
				Ok({ status, headers, body })
			}
	}

algorithm_name : [Sha1, Sha256, Sha384, Sha512] -> Str
algorithm_name = |alg|
	match alg {
		Sha1 => "SHA-1"
		Sha256 => "SHA-256"
		Sha384 => "SHA-384"
		Sha512 => "SHA-512"
	}

expect Ctx.to_hex([0x00, 0x0F, 0xDE, 0xAD]) == "000fdead"

expect {
	label = |t|
		match t {
			Ok(r) => "ok:${r.status.to_str()}"
			Err(HttpErr(Timeout)) => "timeout"
			Err(HttpErr(NetworkError)) => "network"
		}
	raw = |status| { status, headers: [], body: [], time: 0, value: "" }
	label(http_try(raw(0))) == "network" and label(http_try(raw(1))) == "timeout" and label(http_try(raw(404))) == "ok:404"
}

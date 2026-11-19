import Out
import Await
import Io

## The capability a handler gets to start effects (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 5.1).
## The field is the primitive of the platform: it takes an `Effect` and its
## reply, and calls the hosted function of that effect. The host applies the
## reply to the model at reply time. Apps use the methods below. Their replies
## are `X -> (s -> s)`, with a fixed `X` for each method, so a reply of the
## wrong type is a type error.
Ctx(s) := {
	## One primitive for all effects, with one reply type for all effects:
	## `zoom` lifts a reply with one closure, and the platform boxes it at one
	## place, so the reply code is not repeated for each effect (docs 7.2).
	send! : Ctx.Effect, (Ctx.Payload -> Out.Reply(s)) => {},

	## The effects without a reply. Kinds: 1 cancel (`a` key), 2 log, 3
	## navigate, 4 push URL, 5 replace URL, 6 port (`a` name, `b` value), 7 show
	## modal, 8 close modal (`a` selector).
	say! : U8, Str, Str => {},
	# Experimental: a direct-style task (Await.roc).
	send_task! : (Await => Out.Reply(s)) => {},

	## Start a task owned by this handler's block, under a key ("" for none).
	## The platform builds the task's `Io`; `zoom` lifts it to the part.
	start! : Str, (Io(s) => {}) => {},
}.{

	## An effect with a reply, for the platform.
	Effect : [
		Http(Str, Str, List({ name : Str, value : Str }), List(U8), U64),
		HttpFile(Str, Str, List({ name : Str, value : Str }), U32),
		Timer(Str, U64),
		Digest(Str, List(U8)),
		DigestFile(Str, U32),
		Url,
	]

	## The reply data of all effects. Each effect sets its fields: HTTP
	## `status`, `headers`, `body`; a timer `time`; a digest `body`; the URL `value`.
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

	## Send `req`. `reply` gets the response or the transport error.
	request! : Ctx(s), Ctx.Request, (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	request! = |ctx, req, reply| (ctx.send!)(Http(req.method, req.url, req.headers, req.body, req.timeout_ms), |p| to_fn(reply(http_try(p))))

	## GET `url`.
	get! : Ctx(s), Str, (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	get! = |ctx, url, reply| (ctx.send!)(Http("GET", url, [], [], 0), |p| to_fn(reply(http_try(p))))

	## POST `body` to `url`.
	post! : Ctx(s), Str, List(U8), (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	post! = |ctx, url, body, reply| (ctx.send!)(Http("POST", url, [], body, 0), |p| to_fn(reply(http_try(p))))

	## POST the picked file `file` (from `Html.on_file`) to `url`. The bytes stay in the browser.
	post_file! : Ctx(s), Str, U32, List(Ctx.Header), (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	post_file! = |ctx, url, file, headers, reply| (ctx.send!)(HttpFile("POST", url, headers, file), |p| to_fn(reply(http_try(p))))

	## Run `reply` after `ms` milliseconds.
	after! : Ctx(s), U64, (s -> s) => {}
	after! = |ctx, ms, reply| (ctx.send!)(Timer("", ms), |_| to_fn(reply))

	## The current time in milliseconds since the Unix epoch.
	now! : Ctx(s), (I64 -> (s -> s)) => {}
	now! = |ctx, reply| (ctx.send!)(Timer("", 0), |p| to_fn(reply(p.time)))

	## Run `reply` `ms` milliseconds after the last call with this `key`.
	## A new call with the same key starts the wait again and drops the old reply.
	debounce! : Ctx(s), Str, U64, (s -> s) => {}
	debounce! = |ctx, key, ms, reply| (ctx.send!)(Timer(key, ms), |_| to_fn(reply))

	## Cancel the task with this key in this key table (this item, or the
	## top level), and drop the waiting `debounce!` with this key.
	cancel! : Ctx(s), Str => {}
	cancel! = |ctx, key| say!(ctx, 1, key, "")

	## Start `task!` after this handler: it sees the handler's write. It is
	## owned by this handler's block and ends at the latest when the block goes.
	run! : Ctx(s), (Io(s) => Try({}, [Canceled, ..e])) => {}
	run! = |ctx, task!| (ctx.start!)("", |io| finish!(io, task!(io)))

	## Start `task!` under `key`. The running task with the same key in this
	## key table (this item, or the top level) is canceled first: the latest
	## wins. Search as you type, autosave, a restartable timer. Tasks share
	## the table, so `io.latest!` and `ctx.latest!` with one key replace each other.
	latest! : Ctx(s), Str, (Io(s) => Try({}, [Canceled, ..e])) => {}
	latest! = |ctx, key, task!| (ctx.start!)(key, |io| finish!(io, task!(io)))

	## Hash `bytes` with Web Crypto. `reply` gets the hash, or no bytes on failure.
	digest! : Ctx(s), Ctx.Algorithm, List(U8), (List(U8) -> (s -> s)) => {}
	digest! = |ctx, alg, bytes, reply| (ctx.send!)(Digest(algorithm_name(alg), bytes), |p| to_fn(reply(body_of(p))))

	## Hash the picked file `file` (from `Html.on_file`).
	digest_file! : Ctx(s), Ctx.Algorithm, U32, (List(U8) -> (s -> s)) => {}
	digest_file! = |ctx, alg, file, reply| (ctx.send!)(DigestFile(algorithm_name(alg), file), |p| to_fn(reply(body_of(p))))

	## The current URL: path, query and fragment.
	current_url! : Ctx(s), (Str -> (s -> s)) => {}
	current_url! = |ctx, reply| (ctx.send!)(Url, |p| to_fn(reply(value_of(p))))

	## Write `msg` to the browser console.
	log! : Ctx(s), Str => {}
	log! = |ctx, msg| say!(ctx, 2, msg, "")

	## Load `url` (a full page load).
	navigate! : Ctx(s), Str => {}
	navigate! = |ctx, url| say!(ctx, 3, url, "")

	## Change the URL and add a history entry. No page load.
	push_url! : Ctx(s), Str => {}
	push_url! = |ctx, url| say!(ctx, 4, url, "")

	## Change the URL in place. No page load, no history entry.
	replace_url! : Ctx(s), Str => {}
	replace_url! = |ctx, url| say!(ctx, 5, url, "")

	## Send `value` to the JS handler of port `name` (`app.onPort`).
	port_send! : Ctx(s), Str, Str => {}
	port_send! = |ctx, name, value| say!(ctx, 6, name, value)

	## Open the `<dialog>` at `selector` as a modal.
	show_modal! : Ctx(s), Str => {}
	show_modal! = |ctx, selector| say!(ctx, 7, selector, "")

	## Close the `<dialog>` at `selector`.
	close_modal! : Ctx(s), Str => {}
	close_modal! = |ctx, selector| say!(ctx, 8, selector, "")

	## Experimental (docs 11.8): run `task!` after this handler, in direct
	## style. It can wait in place (`aw.fetch!(url)`). Its result is the write,
	## applied to the model when the task ends. Needs JSPI in the browser.
	spawn! : Ctx(s), (Await => (s -> s)) => {}
	spawn! = |ctx, task!| (ctx.send_task!)(|aw| to_fn(task!(aw)))

	## Lowercase hex of `bytes`.
	to_hex : List(U8) -> Str
	to_hex = |bytes| {
		digits = "0123456789abcdef".to_utf8()
		Str.from_utf8_lossy(bytes.fold([], |acc, b| acc.append(digits.get((b // 16).to_u64()) ?? '0').append(digits.get((b % 16).to_u64()) ?? '0')))
	}

	## A Ctx with no host. It drops each request.
	none : {} -> Ctx(s)
	none = |{}| { send!: |_, _| {}, say!: |_, _, _| {}, send_task!: |_| {}, start!: |_, _| {} }

	## The Ctx of a part, made from the Ctx of the whole. `lift` lifts a
	## reply, `lift_io` the `Io` of a task it starts.
	zoom : Ctx(s), (Out.Reply(a) -> Out.Reply(s)), (Io(s) -> Io(a)) -> Ctx(a)
	zoom = |ctx, lift, lift_io| {
		send!: |e, reply| (ctx.send!)(e, |p| lift(reply(p))),
		say!: ctx.say!,
		send_task!: |task!| (ctx.send_task!)(|aw| lift(task!(aw))),
		start!: |key, task!| (ctx.start!)(key, |io| task!(lift_io(io))),
	}
}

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

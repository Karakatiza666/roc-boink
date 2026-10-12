import Out
import Await

## The capability a handler gets to start effects (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 7).
## The fields are the primitives of the platform: one for each hosted function.
## A reply gives an `Out.Reply(s)`, and the host applies it to the model at reply
## time. Apps use the methods below. Their replies are `X -> (s -> s)`, with a
## fixed `X` for each method, so a reply of the wrong type is a type error.
Ctx(s) := {
	send_http! : Str, Str, List({ name : Str, value : Str }), List(U8), U64, ({ status : U16, headers : List({ name : Str, value : Str }), body : List(U8) } -> Out.Reply(s)) => {},
	send_http_file! : Str, Str, List({ name : Str, value : Str }), U32, ({ status : U16, headers : List({ name : Str, value : Str }), body : List(U8) } -> Out.Reply(s)) => {},
	send_timer! : Str, U64, (I64 -> Out.Reply(s)) => {},
	send_cancel! : Str => {},
	send_digest! : Str, List(U8), (List(U8) -> Out.Reply(s)) => {},
	send_digest_file! : Str, U32, (List(U8) -> Out.Reply(s)) => {},
	send_url! : (Str -> Out.Reply(s)) => {},
	send_log! : Str => {},
	send_navigate! : Str => {},
	send_push_url! : Str => {},
	send_replace_url! : Str => {},
	send_port! : Str, Str => {},
	send_show_modal! : Str => {},
	send_close_modal! : Str => {},
	# Experimental: a direct-style task (Await.roc).
	send_task! : (Await => Out.Reply(s)) => {},
}.{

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
	request! = |ctx, req, reply| (ctx.send_http!)(req.method, req.url, req.headers, req.body, req.timeout_ms, |raw| to_fn(reply(http_try(raw))))

	## GET `url`.
	get! : Ctx(s), Str, (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	get! = |ctx, url, reply| (ctx.send_http!)("GET", url, [], [], 0, |raw| to_fn(reply(http_try(raw))))

	## POST `body` to `url`.
	post! : Ctx(s), Str, List(U8), (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	post! = |ctx, url, body, reply| (ctx.send_http!)("POST", url, [], body, 0, |raw| to_fn(reply(http_try(raw))))

	## POST the picked file `file` (from `Html.on_file`) to `url`. The bytes stay in the browser.
	post_file! : Ctx(s), Str, U32, List(Ctx.Header), (Try(Ctx.Response, Ctx.HttpErr) -> (s -> s)) => {}
	post_file! = |ctx, url, file, headers, reply| (ctx.send_http_file!)("POST", url, headers, file, |raw| to_fn(reply(http_try(raw))))

	## Run `reply` after `ms` milliseconds.
	after! : Ctx(s), U64, (s -> s) => {}
	after! = |ctx, ms, reply| (ctx.send_timer!)("", ms, |_| to_fn(reply))

	## The current time in milliseconds since the Unix epoch.
	now! : Ctx(s), (I64 -> (s -> s)) => {}
	now! = |ctx, reply| (ctx.send_timer!)("", 0, |t| to_fn(reply(t)))

	## Run `reply` `ms` milliseconds after the last call with this `key`.
	## A new call with the same key starts the wait again and drops the old reply.
	debounce! : Ctx(s), Str, U64, (s -> s) => {}
	debounce! = |ctx, key, ms, reply| (ctx.send_timer!)(key, ms, |_| to_fn(reply))

	## Drop the waiting `debounce!` with this key.
	cancel! : Ctx(s), Str => {}
	cancel! = |ctx, key| (ctx.send_cancel!)(key)

	## Hash `bytes` with Web Crypto. `reply` gets the hash, or no bytes on failure.
	digest! : Ctx(s), Ctx.Algorithm, List(U8), (List(U8) -> (s -> s)) => {}
	digest! = |ctx, alg, bytes, reply| (ctx.send_digest!)(algorithm_name(alg), bytes, |h| to_fn(reply(h)))

	## Hash the picked file `file` (from `Html.on_file`).
	digest_file! : Ctx(s), Ctx.Algorithm, U32, (List(U8) -> (s -> s)) => {}
	digest_file! = |ctx, alg, file, reply| (ctx.send_digest_file!)(algorithm_name(alg), file, |h| to_fn(reply(h)))

	## The current URL: path, query and fragment.
	current_url! : Ctx(s), (Str -> (s -> s)) => {}
	current_url! = |ctx, reply| (ctx.send_url!)(|u| to_fn(reply(u)))

	## Write `msg` to the browser console.
	log! : Ctx(s), Str => {}
	log! = |ctx, msg| (ctx.send_log!)(msg)

	## Load `url` (a full page load).
	navigate! : Ctx(s), Str => {}
	navigate! = |ctx, url| (ctx.send_navigate!)(url)

	## Change the URL and add a history entry. No page load.
	push_url! : Ctx(s), Str => {}
	push_url! = |ctx, url| (ctx.send_push_url!)(url)

	## Change the URL in place. No page load, no history entry.
	replace_url! : Ctx(s), Str => {}
	replace_url! = |ctx, url| (ctx.send_replace_url!)(url)

	## Send `value` to the JS handler of port `name` (`app.onPort`).
	port_send! : Ctx(s), Str, Str => {}
	port_send! = |ctx, name, value| (ctx.send_port!)(name, value)

	## Open the `<dialog>` at `selector` as a modal.
	show_modal! : Ctx(s), Str => {}
	show_modal! = |ctx, selector| (ctx.send_show_modal!)(selector)

	## Close the `<dialog>` at `selector`.
	close_modal! : Ctx(s), Str => {}
	close_modal! = |ctx, selector| (ctx.send_close_modal!)(selector)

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
	none = |{}| {
		send_http!: |_, _, _, _, _, _| {},
		send_http_file!: |_, _, _, _, _| {},
		send_timer!: |_, _, _| {},
		send_cancel!: |_| {},
		send_digest!: |_, _, _| {},
		send_digest_file!: |_, _, _| {},
		send_url!: |_| {},
		send_log!: |_| {},
		send_navigate!: |_| {},
		send_push_url!: |_| {},
		send_replace_url!: |_| {},
		send_port!: |_, _| {},
		send_show_modal!: |_| {},
		send_close_modal!: |_| {},
		send_task!: |_| {},
	}

	## The Ctx of a part, made from the Ctx of the whole. `lift` lifts a reply.
	zoom : Ctx(s), (Out.Reply(a) -> Out.Reply(s)) -> Ctx(a)
	zoom = |ctx, lift| {
		send_http!: |m, u, h, b, t, reply| (ctx.send_http!)(m, u, h, b, t, |r| lift(reply(r))),
		send_http_file!: |m, u, h, f, reply| (ctx.send_http_file!)(m, u, h, f, |r| lift(reply(r))),
		send_timer!: |k, ms, reply| (ctx.send_timer!)(k, ms, |t| lift(reply(t))),
		send_cancel!: ctx.send_cancel!,
		send_digest!: |a, b, reply| (ctx.send_digest!)(a, b, |h| lift(reply(h))),
		send_digest_file!: |a, f, reply| (ctx.send_digest_file!)(a, f, |h| lift(reply(h))),
		send_url!: |reply| (ctx.send_url!)(|u| lift(reply(u))),
		send_log!: ctx.send_log!,
		send_navigate!: ctx.send_navigate!,
		send_push_url!: ctx.send_push_url!,
		send_replace_url!: ctx.send_replace_url!,
		send_port!: ctx.send_port!,
		send_show_modal!: ctx.send_show_modal!,
		send_close_modal!: ctx.send_close_modal!,
		send_task!: |task!| (ctx.send_task!)(|aw| lift(task!(aw))),
	}
}

to_fn : (s -> s) -> Out.Reply(s)
to_fn = |f| |s, _, _| f(s)

# The raw status is also the transport channel: 0 did not complete, 1 timed out.
http_try : { status : U16, headers : List({ name : Str, value : Str }), body : List(U8) } -> Try({ status : U16, headers : List({ name : Str, value : Str }), body : List(U8) }, [HttpErr([Timeout, NetworkError])])
http_try = |raw|
	if raw.status == 0 {
		Err(HttpErr(NetworkError))
	} else if raw.status == 1 {
		Err(HttpErr(Timeout))
	} else {
		Ok(raw)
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
	label(http_try({ status: 0, headers: [], body: [] })) == "network" and label(http_try({ status: 1, headers: [], body: [] })) == "timeout" and label(http_try({ status: 404, headers: [], body: [] })) == "ok:404"
}

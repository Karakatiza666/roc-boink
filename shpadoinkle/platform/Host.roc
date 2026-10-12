## Functions the host implements, one for each JS feature. Private to the
## platform: only `Ctx` calls them (through `ctx_for` in main.roc), so a reply
## is typed on the model of its block (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 7).
## The first argument of a function with a reply is the handle of the block
## that started it. The host calls the boxed reply at reply time, if the block
## is still mounted, with the model, the env of the block and the payload. It
## gives the new model. HTTP headers come as "name\tvalue" lines.
Host :: [].{

	## method, url, headers, body, timeout in ms (0: none). Status 0: no response, 1: timeout.
	http! : U32, Str, Str, List({ name : Str, value : Str }), List(U8), U64, Box(({ model : Box(a), env : List(U64), status : U16, headers : Str, body : List(U8) } -> Box(a))) => {}

	## method, url, headers, file id. The browser sends the bytes of the picked file.
	http_file! : U32, Str, Str, List({ name : Str, value : Str }), U32, Box(({ model : Box(a), env : List(U64), status : U16, headers : Str, body : List(U8) } -> Box(a))) => {}

	## key ("": none), delay in ms. The reply gets the time. A new timer with the same key replaces the old one.
	timer! : U32, Str, U64, Box(({ model : Box(a), env : List(U64), time : I64 } -> Box(a))) => {}

	## Drop the timer with this key.
	cancel! : Str => {}

	## algorithm, bytes. The reply gets the hash (no bytes on failure).
	digest! : U32, Str, List(U8), Box(({ model : Box(a), env : List(U64), bytes : List(U8) } -> Box(a))) => {}

	## algorithm, file id.
	digest_file! : U32, Str, U32, Box(({ model : Box(a), env : List(U64), bytes : List(U8) } -> Box(a))) => {}

	## The reply gets the current URL.
	url! : U32, Box(({ model : Box(a), env : List(U64), value : Str } -> Box(a))) => {}

	log! : Str => {}

	navigate! : Str => {}

	push_url! : Str => {}

	replace_url! : Str => {}

	## port name, value.
	port! : Str, Str => {}

	show_modal! : Str => {}

	close_modal! : Str => {}

	## Experimental (docs 11.8): keep a direct-style task. JS runs it later
	## with JSPI. The task gives the reply, which the host applies at the end.
	task! : U32, Box((U32 => Box(({ model : Box(a), env : List(U64) } -> Box(a))))) => {}

	## Experimental: method, url, body. Waits for the response (JSPI). Status 0: no response.
	await_http! : Str, Str, List(U8) => { status : U16, body : List(U8) }

	## Experimental: wait `ms` milliseconds (JSPI).
	await_sleep! : U64 => {}
}

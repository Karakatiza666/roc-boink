## Experimental (docs 9 and 11.8): direct-style effects with JSPI
## (`WebAssembly.Suspending`). A task started with `Ctx.spawn!` or
## `Html.on_click_await` gets an `Await` and waits for a result in place:
## `body = aw.fetch!(url)`. The task does not get the model. It gives the
## write `s -> s`, and the host applies it to the model at the end of the task.
## Other events run while the task waits. The runtime runs one task at a time.
Await :: { http! : Str, Str, List(U8) => { status : U16, body : List(U8) } }.{

	## The platform makes the one `Await` from its hosted function.
	new : (Str, Str, List(U8) => { status : U16, body : List(U8) }) -> Await
	new = |http!| { http!: http! }

	## Send a request and wait for the response: status and body. Status 0: no response.
	request! : Await, Str, Str, List(U8) => { status : U16, body : List(U8) }
	request! = |aw, method, url, body| (aw.http!)(method, url, body)

	## GET `url` and wait for the body as text.
	fetch! : Await, Str => Try(Str, [HttpErr([NetworkError]), BadUtf8])
	fetch! = |aw, url| {
		r = (aw.http!)("GET", url, [])
		if r.status == 0 {
			Err(HttpErr(NetworkError))
		} else {
			Str.from_utf8(r.body).map_err(|_| BadUtf8)
		}
	}
}

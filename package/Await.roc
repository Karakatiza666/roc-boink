## Experimental (docs 9 and 11.8): direct-style effects with JSPI
## (`WebAssembly.Suspending`). A task started with `Ctx.spawn!` or
## `Html.on_click_await` gets an `Await` and waits for a result in place:
## `body = aw.fetch!(url)`. The task does not get the model. It gives the
## write `s -> s`, and the host applies it to the model at the end of the task.
## Other events run while the task waits. The runtime runs one task at a time.
Await :: { http! : Str, Str, List(U8) => { status : U16, body : List(U8) }, sleep! : U64 => {} }.{

	## The platform makes the one `Await` from its hosted functions.
	new : (Str, Str, List(U8) => { status : U16, body : List(U8) }), (U64 => {}) -> Await
	new = |http!, sleep!| { http!: http!, sleep!: sleep! }

	## For tests (docs 11.9): an `Await` that answers from a script, with no
	## host. A request gets the first entry with its method and URL, or status
	## 0 when there is none. `sleep!` returns at once. Run a task with it from
	## an effectful program: `TestHost.run_task!(h, task!, Await.scripted(script))`.
	scripted : List({ method : Str, url : Str, status : U16, body : Str }) -> Await
	scripted = |script| {
		http!: |method, url, _|
			match script.find_first(|e| e.method == method and e.url == url) {
				Ok(e) => { status: e.status, body: e.body.to_utf8() }
				Err(_) => { status: 0, body: [] }
			},
		sleep!: |_| {},
	}

	## Wait `ms` milliseconds. Other events run meanwhile.
	sleep! : Await, U64 => {}
	sleep! = |aw, ms| (aw.sleep!)(ms)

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

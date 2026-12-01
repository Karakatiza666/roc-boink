# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
## Experimental (docs 5.3): direct-style effects with JSPI
## (`WebAssembly.Suspending`). A task started with `Ctx.spawn!` or
## `Html.on_click_await` gets an `Await` and waits for a result in place:
## `body = aw.fetch!(url)`. The task does not get the model. It gives the
## write `s -> s`, and the host applies it to the model at the end of the task.
## Other events and other tasks run while the task waits.
##
## All waits go through one primitive, `wait!(kind, number, a, b, c)`. It gives
## a status (0: no result) and the body:
##
## | Kind | Wait | Fields | Body |
## |---|---|---|---|
## | 1 | HTTP request | a method, b URL, c body | response body |
## | 2 | sleep | number ms | none |
## | 3 | digest | a algorithm, c bytes | hash |
## | 4 | digest of a file | a algorithm, number file id | hash |
## | 5 | time now | none | ms since the Unix epoch, decimal |
## | 6 | current URL | none | URL |
## | 7 | port call | a port name, c value | reply of the JS handler |
Await :: { wait! : U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) } }.{

	## The platform makes the one `Await` from its hosted function.
	new : (U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) }) -> Await
	new = |wait!| { wait!: wait! }

	## For tests: an `Await` that answers from a script, with no host. A wait
	## gets the first entry with its method and URL, or status 0 when there is
	## none. An HTTP request uses its method and URL. The other waits use
	## method "DIGEST", "DIGEST_FILE", "NOW", "URL" or "PORT", and as URL the
	## algorithm ("SHA-256"), the port name or "". `sleep!` returns at once.
	## Run a task with it from an effectful program:
	## `TestHost.run_task!(h, task!, Await.scripted(script))`.
	## The `Io` of a task that runs on it (`Io.of_task`: a `Ctx` task, an await block's
	## task in `TestHost.settle!`) answers as `Io.scripted` does: HTTP from the script
	## (status 0, a network error, when no entry has its method and URL), the rest at once.
	scripted : List({ method : Str, url : Str, status : U16, body : Str }) -> Await
	scripted = |script| {
		wait!: |kind, _, a, b, _|
			if kind == 2 {
				{ status: 200, body: [] }
			} else if kind >= 100 {
				io_answer(kind - 100, a, script)
			} else {
				(method, url) = scripted_key(kind, a, b)
				match script.find_first(|e| e.method == method and e.url == url) {
					Ok(e) => { status: e.status, body: e.body.to_utf8() }
					Err(_) => { status: 0, body: [] }
				}
			},
	}

	## One wait by kind (`wait!`), for core `Io.of_task`.
	op! : Await, U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) }
	op! = |aw, kind, n, a, b, c| (aw.wait!)(kind, n, a, b, c)

	## Wait `ms` milliseconds. Other events run meanwhile.
	sleep! : Await, U64 => {}
	sleep! = |aw, ms| {
		_ = (aw.wait!)(2, ms, "", "", [])
		{}
	}

	## Send a request and wait for the response: status and body. Status 0: no response.
	request! : Await, Str, Str, List(U8) => { status : U16, body : List(U8) }
	request! = |aw, method, url, body| (aw.wait!)(1, 0, method, url, body)

	## GET `url` and wait for the body as text.
	fetch! : Await, Str => Try(Str, [HttpErr([NetworkError]), BadUtf8])
	fetch! = |aw, url| {
		r = (aw.wait!)(1, 0, "GET", url, [])
		if r.status == 0 {
			Err(HttpErr(NetworkError))
		} else {
			Str.from_utf8(r.body).map_err(|_| BadUtf8)
		}
	}

	## The hash of `bytes`. No bytes on failure.
	digest! : Await, [Sha1, Sha256, Sha384, Sha512], List(U8) => List(U8)
	digest! = |aw, alg, bytes| (aw.wait!)(3, 0, algorithm_name(alg), "", bytes).body

	## The hash of the picked file `file` (from `Html.on_file`). No bytes on failure.
	digest_file! : Await, [Sha1, Sha256, Sha384, Sha512], U32 => List(U8)
	digest_file! = |aw, alg, file| (aw.wait!)(4, file.to_u64(), algorithm_name(alg), "", []).body

	## The time in milliseconds since the Unix epoch.
	now! : Await => I64
	now! = |aw| I64.from_str(Str.from_utf8_lossy((aw.wait!)(5, 0, "", "", []).body)) ?? 0

	## The current URL: path, query and fragment.
	current_url! : Await => Str
	current_url! = |aw| Str.from_utf8_lossy((aw.wait!)(6, 0, "", "", []).body)

	## Call the JS handler of port `name` (`app.onPortCall(name, f)`) with
	## `value` and wait for its reply. `f` can give a promise.
	## `NoReply`: no handler, or it failed.
	port_call! : Await, Str, Str => Try(Str, [NoReply])
	port_call! = |aw, name, value| {
		r = (aw.wait!)(7, 0, name, "", value.to_utf8())
		if (r.status == 0) Err(NoReply) else Ok(Str.from_utf8_lossy(r.body))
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

# The answer of `Io` kind `kind` (`Io.of_task` waits for kind 100 + k) from a script, as
# `Io.scripted` gives it: HTTP (kind 1, `text` "METHOD URL" then the headers) from the
# script, `when!` (13) canceled, a line of input (10) none, the rest done.
io_answer : U32, Str, List({ method : Str, url : Str, status : U16, body : Str }) -> { status : U16, body : List(U8) }
io_answer = |kind, text, script|
	if kind == 1 {
		first = text.split_on("\n").first() ?? ""
		match script.find_first(|e| "${e.method} ${e.url}" == first) {
			Ok(e) => packed(e.status, e.body.to_utf8(), "")
			Err(_) => packed(0, [], "no script entry")
		}
	} else if kind == 13 {
		packed(2, [], "")
	} else if kind == 10 {
		packed(0, [], "")
	} else {
		packed(200, [], "")
	}

# An `Io` answer as `Io.of_task` unpacks it: the body, the text, the number (8 bytes, 0)
# and the text length (4 bytes), little endian.
packed : U16, List(U8), Str -> { status : U16, body : List(U8) }
packed = |status, body, text| {
	t = text.to_utf8()
	n = t.len()
	len = [n, n // 256, n // 65536, n // 16777216].map(|x| (x % 256).to_u8_wrap())
	{ status, body: body.concat(t).concat([0, 0, 0, 0, 0, 0, 0, 0]).concat(len) }
}

# The script key of a wait: (method, URL).
scripted_key : U32, Str, Str -> (Str, Str)
scripted_key = |kind, a, b|
	match kind {
		1 => (a, b)
		3 => ("DIGEST", a)
		4 => ("DIGEST_FILE", a)
		5 => ("NOW", "")
		6 => ("URL", "")
		_ => ("PORT", a)
	}

expect scripted_key(3, "SHA-1", "") == ("DIGEST", "SHA-1")

expect scripted_key(1, "GET", "/a") == ("GET", "/a")

expect algorithm_name(Sha256) == "SHA-256"

# An `Io` HTTP wait (kind 1 of `Io`) answers from the script, packed for `Io.of_task`.
expect {
	script = [{ method: "GET", url: "/a", status: 200, body: "hello, world!" }]
	r = io_answer(1, "GET /a\nx\ty", script)
	miss = io_answer(1, "GET /b\n", script)
	r.status == 200 and r.body == "hello, world!".to_utf8().concat([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]) and miss.status == 0 and miss.body.len() == 15 + 12 and miss.body.last() == Ok(0) and miss.body.get(miss.body.len() - 4) == Ok(15)
}

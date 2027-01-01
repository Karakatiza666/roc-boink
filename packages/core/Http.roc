import Io
import Codec

## An HTTP request as a value (design f-fetch.md, revision 2). Build it with
## `Http.request(method, url)` and the setters, send it from a task with
## `send!(io, expect)`, or read it incrementally with `open!`. Building,
## expectations and errors are pure; only `send!` (the host's kind 1) and `open!`
## with its `Transfer` (kinds 105 to 109) do IO.
Http :: {
	method : Http.Method,
	url : Str,
	params : List((Str, Str)),
	headers : List(Io.Header),
	payload : Try(List(U8), Str),
	timeout : U64,
	limit : U64,
	again : Http.Method, List(Io.Header), U64, Try(Http.Response, Http.Error) -> Try(U64, [Done]),
	directives : List(Io.Header),
}.{

	Method : [Get, Post, Put, Patch, Delete, Head, Options, Other(Str)]

	## A response. `url` is the final URL after redirects. A no-cors (opaque)
	## response has status 0 and nothing else to read.
	Response : { status : U16, url : Str, headers : List(Io.Header), body : List(U8) }

	## Why a request gave no value. `Status`: a response outside 2xx (read its
	## body with `error_body`). `Decode`: a body the codec refused. `Encode`: a
	## body value the codec could not write (no request was sent).
	Problem : [Timeout, Network(Str), Status(Http.Response), Decode(Str), Encode(Str)]

	## The error of `send!`. `Canceled` is a tag of its own, so it joins the
	## `[Canceled, ..e]` of every task.
	Error : [Canceled, HttpErr(Http.Problem)]

	## How a response becomes a value, and the media type it asks for (`accept`).
	Expect(a) : { accept : Str, read : Http.Response -> Try(a, Http.Problem) }

	## Cookies and HTTP authentication. Web: fetch's `credentials` (default
	## `SameOrigin`). Native: `Include` keeps the `Set-Cookie` of the responses in the
	## run's cookie jar (in memory) and sends the cookies back by the RFC 6265 domain,
	## path, `Secure` and expiry rules, on every hop of a redirect; `Omit` and
	## `SameOrigin` (the default: an app has no origin) send and keep none.
	Credentials : [Omit, SameOrigin, Include]

	## Web: fetch's `redirect`. Native: `Follow` (at most 20, http(s) only),
	## `Error` (a redirect is `Network("redirect")`), `Manual` (the 3xx response
	## itself, with its `location`; on web an opaque response, status 0).
	Redirect : [Follow, Error, Manual]

	## The fetch options that only a browser has (native hosts ignore them; the
	## check flavor logs each once).
	Web : {
		mode ?: [Cors, NoCors, SameOrigin],
		cache ?: [Default, NoStore, Reload, NoCache, ForceCache, OnlyIfCached],
		keepalive ?: Bool,
		priority ?: [High, Low, Auto],
		integrity ?: Str,
		referrer ?: Str,
		referrer_policy ?: Str,
	}

	## How far a transfer is (`collect!`). `sent`/`send_total`: the request body
	## (the total is `Unknown` for a `body_stream`); `received`/`receive_total`:
	## the response body (the total from `content-length`, when the server gives it).
	Progress : { sent : U64, send_total : Try(U64, [Unknown]), received : U64, receive_total : Try(U64, [Unknown]) }

	## The status and headers of a transfer's response; `url` the final URL.
	Head : { status : U16, url : Str, headers : List(Io.Header) }

	## One event of a transfer, in order: `Sent` while the request body goes out
	## (its `received` fields are 0), `Head` once, a `Chunk` for each piece of the
	## response body as it arrives, then `End` (and `End` again on each later read).
	Event : [Sent(Http.Progress), Head(Http.Head), Chunk(List(U8)), End]

	## A request in flight that a task reads event by event (`open!`). It belongs
	## to the scope that opened it, as a WebSocket does: when that scope ends, the
	## request is aborted. One task reads it.
	Transfer :: { op! : U32, List(U8) => Io.Answer }.{

		## The next event; waits for it. A cancellation point: a canceled task
		## gives `Canceled`, and its scope's end aborts the request.
		next! : Http.Transfer, {} => Try(Http.Event, Http.Error)
		next! = |t, {}| event_of((t.op!)(106, []))

		## One chunk of a `body_stream` request body; waits while the host's
		## buffer is full.
		write! : Http.Transfer, List(U8) => Try({}, Http.Error)
		write! = |t, chunk| done_of((t.op!)(107, chunk))

		## The end of a `body_stream` request body: the server then answers.
		end_body! : Http.Transfer, {} => Try({}, Http.Error)
		end_body! = |t, {}| done_of((t.op!)(108, []))

		## Abort the request now; later reads give `End`.
		cancel! : Http.Transfer, {} => {}
		cancel! = |t, {}| {
			_ = (t.op!)(109, [])
			{}
		}

		## Read the rest of the transfer, calling `report!` after each event that
		## moves it (a `Sent`, a `Chunk`), then read the whole response with `want`:
		## an upload or a download with a progress bar.
		collect! : Http.Transfer, Http.Expect(a), (Http.Progress => {}) => Try(a, Http.Error)
		collect! = |t, want, report!| {
			var $p = { sent: 0, send_total: Err(Unknown), received: 0, receive_total: Err(Unknown) }
			var $head = { status: 0, url: "", headers: [] }
			var $body = []
			var $more = Bool.True
			while $more {
				match t.next!({})? {
					Sent(s) => {
						$p = { ..$p, sent: s.sent, send_total: s.send_total }
						report!($p)
					}
					Head(h) => {
						$head = h
						$p = { ..$p, receive_total: content_length(h.headers) }
					}
					Chunk(c) => {
						$body = $body.concat(c)
						$p = { ..$p, received: $p.received + c.len() }
						report!($p)
					}
					End => {
						$more = Bool.False
					}
				}
			}
			(want.read)({ status: $head.status, url: $head.url, headers: $head.headers, body: $body }).map_err(|p| HttpErr(p))
		}
	}

	# ------------------------------------------------------------ build (pure)

	request : Http.Method, Str -> Http
	request = |method, url| {
		method,
		url,
		params: [],
		headers: [],
		payload: Ok([]),
		timeout: 30_000,
		limit: 0,
		again: |_, _, _, _| Err(Done),
		directives: [],
	}

	## Sugar (thin aliases of `request`): the documented way to start a request.
	get : Str -> Http
	get = |url| Http.request(Get, url)

	post : Str -> Http
	post = |url| Http.request(Post, url)

	put : Str -> Http
	put = |url| Http.request(Put, url)

	patch : Str -> Http
	patch = |url| Http.request(Patch, url)

	delete : Str -> Http
	delete = |url| Http.request(Delete, url)

	head : Str -> Http
	head = |url| Http.request(Head, url)

	options : Str -> Http
	options = |url| Http.request(Options, url)

	header : Http, Str, Str -> Http
	header = |req, name, value| { ..req, headers: req.headers.append({ name, value }) }

	## One path segment, percent-encoded, after a `/`.
	path : Http, Str -> Http
	path = |req, segment| {
		base = if (req.url.ends_with("/")) req.url else "${req.url}/"
		{ ..req, url: "${base}${percent(segment)}" }
	}

	## A query parameter, percent-encoded.
	query : Http, Str, Str -> Http
	query = |req, name, value| { ..req, params: req.params.append((name, value)) }

	## The whole exchange, default 30 s; 0 none.
	timeout_ms : Http, U64 -> Http
	timeout_ms = |req, ms| { ..req, timeout: ms }

	## The largest response body; default the host's (desktop 256 MiB).
	max_bytes : Http, U64 -> Http
	max_bytes = |req, n| { ..req, limit: n }

	## Up to `n` more tries after a timeout, a network error, or a 408, 429, 500,
	## 502, 503 or 504. Only for GET, HEAD, PUT, DELETE and OPTIONS, and for a
	## request with an `idempotency-key` header.
	retry : Http, U64 -> Http
	retry = |req, n| { ..req, again: |method, headers, tried, got| retry_after(n, method, headers, tried, got) }

	credentials : Http, Http.Credentials -> Http
	credentials = |req, c| req.directive(
		"boink-credentials",
		match c {
			Omit => "omit"
			SameOrigin => "same-origin"
			Include => "include"
		},
	)

	redirect : Http, Http.Redirect -> Http
	redirect = |req, r| req.directive(
		"boink-redirect",
		match r {
			Follow => "follow"
			Error => "error"
			Manual => "manual"
		},
	)

	web : Http, Http.Web -> Http
	web = |req, w| req.directive("boink-init", web_json(w))

	## The body: `value` written by `codec`, with `content-type` its media type.
	body : Http, Codec(a), a -> Http
	body = |req, codec, value|
		match codec.encode(value) {
			Ok(bytes) => { ..req.header("content-type", codec.media_type), payload: Ok(bytes) }
			Err(Unencodable(why)) => { ..req, payload: Err(why) }
		}

	## Sugar: `body(Codec.json({}), value)`.
	json : Http, a -> Http where [a.Json.Encodable(err), a.Json.Parseable([InvalidJson(Str)])]
	json = |req, value| req.body(Codec.json({}), value)

	## The picked file `file` as the body; the bytes stay in the host.
	file_body : Http, U32 -> Http
	file_body = |req, file| req.directive("boink-file", file.to_str())

	## At most `len` bytes of the picked file `file` from byte `start` as the body: one
	## part of an upload. `Io.digest_file_range!` gives the hash of the same part.
	file_part_body : Http, U32, U64, U64 -> Http
	file_part_body = |req, file, start, len| req.directive("boink-file", "${file.to_str()}\t${start.to_str()}\t${len.to_str()}")

	## A request body that the task writes while it is sent (`open!`, then
	## `write!` and `end_body!`), with `content-type` `media_type` ("" none).
	## Replaces a `body`. Web: Chromium (fetch's `duplex: "half"`, which needs
	## HTTP/2); another browser answers `Network("request streams: not in this browser")`.
	body_stream : Http, Str -> Http
	body_stream = |req, media_type| {
		typed = if (media_type == "") req else req.header("content-type", media_type)
		{ ..typed.directive("boink-stream", "1"), payload: Ok([]) }
	}

	# ------------------------------------------------------------ send

	## Start the request and return at once with its `Transfer`, whose events the
	## task reads (`next!`, or `collect!` for the whole response with progress):
	## upload and download progress, response streams (NDJSON, server-sent events),
	## request streams (`body_stream`). The timeout runs until the response head
	## arrives; the body then takes as long as the server sends. No retry: a
	## stream that was read cannot be sent again (`send!` retries).
	open! : Http, Io(s) => Try(Http.Transfer, Http.Error)
	open! = |req, io| {
		(n, line, bytes) = req.to_op().map_err(|e| HttpErr(Encode(e)))?
		a = io.op!(105, n, line, bytes)
		if a.status == 200 {
			id = a.num
			Ok({ op!: |kind, chunk| io.op!(kind, id, "", chunk) })
		} else {
			Err(failed(a))
		}
	}

	## Send, then read the response with `expect`. Canceling the task aborts
	## the request (and a retry wait).
	send! : Http, Io(s), Http.Expect(a) => Try(a, Http.Error)
	send! = |req0, io, want| {
		req = if (want.accept == "") req0 else req0.header("accept", want.accept)
		(n, line, bytes) = req.to_op().map_err(|e| HttpErr(Encode(e)))?
		var $try = 0.U64
		var $got = response_of(io.op!(1, n, line, bytes))
		while Bool.True {
			match (req.again)(req.method, req.headers, $try, $got) {
				Ok(ms) => {
					io.sleep!(ms)?
					$try = $try + 1
					$got = response_of(io.op!(1, n, line, bytes))
				}
				Err(Done) => break
			}
		}
		res = $got?
		(want.read)(res).map_err(|p| HttpErr(p))
	}

	## The task that sends `req` and applies `reply` of the outcome to the model in one
	## write: give it to any start (`ctx.run!`, `latest!`, `first!`, `ctx.root()`,
	## `on_click_run`). A cancel applies nothing.
	task : Http, Http.Expect(a), (Try(a, Http.Problem) -> (s -> s)) -> (Io(s) => Try({}, [Canceled]))
	task = |req, want, reply|
		|io|
			match req.send!(io, want) {
				Ok(v) => {
					io.write!(reply(Ok(v)))
					Ok({})
				}
				Err(HttpErr(p)) => {
					io.write!(reply(Err(p)))
					Ok({})
				}
				Err(Canceled) => Err(Canceled)
			}

	# ------------------------------------------------------------ expectations

	## A 2xx body read by `codec`; asks for its media type.
	decoded : Codec(a) -> Http.Expect(a)
	decoded = |codec| {
		accept: codec.media_type,
		read: |r|
			if is_2xx(r.status) {
				codec.decode(r.body).map_err(|Invalid(why)| Decode(why))
			} else {
				Err(Status(r))
			},
	}

	## Sugar: `decoded(Codec.json({}))`.
	as_json : {} -> Http.Expect(a) where [a.Json.Encodable(err), a.Json.Parseable([InvalidJson(Str)])]
	as_json = |{}| Http.decoded(Codec.json({}))

	## Sugar: `decoded(Codec.text)`.
	as_text : Http.Expect(Str)
	as_text = Http.decoded(Codec.text)

	## A 2xx (or an opaque no-cors) response; the body does not matter.
	empty : Http.Expect({})
	empty = { accept: "", read: |r| if (is_2xx(r.status) or r.status == 0) Ok({}) else Err(Status(r)) }

	## The response, whatever its status.
	response : Http.Expect(Http.Response)
	response = { accept: "", read: |r| Ok(r) }

	## Read a response with an expectation (a custom expectation builds on it).
	read : Http.Expect(a), Http.Response -> Try(a, Http.Problem)
	read = |e, r| (e.read)(r)

	## The body of a `Status` problem read by `codec` (a 422's field errors).
	error_body : Http.Problem, Codec(e) -> Try(e, [NoBody])
	error_body = |p, codec|
		match p {
			Status(r) => codec.decode(r.body).map_err(|_| NoBody)
			_ => Err(NoBody)
		}

	## The values of header `name`, joined with ", " (fetch's `Headers.get`).
	header_of : Http.Response, Str -> Try(Str, [Missing])
	header_of = |r, name| {
		want = name.with_ascii_lowercased()
		values = r.headers.keep_if(|h| h.name.with_ascii_lowercased() == want).map(|h| h.value)
		if (values.is_empty()) Err(Missing) else Ok(Str.join_with(values, ", "))
	}

	## A line for the user.
	message : Http.Error -> Str
	message = |e|
		match e {
			Canceled => "Canceled"
			HttpErr(Timeout) => "The request timed out"
			HttpErr(Network(why)) => "The request did not complete (${why})"
			HttpErr(Status(r)) => "The server answered ${r.status.to_str()}"
			HttpErr(Decode(why)) => "Unexpected response: ${why}"
			HttpErr(Encode(why)) => "The request body could not be written: ${why}"
		}

	# ------------------------------------------------------------ for tests and hosts

	full_url : Http -> Str
	full_url = |req|
		if req.params.is_empty() {
			req.url
		} else {
			sep = if (req.url.contains("?")) "&" else "?"
			"${req.url}${sep}${Str.join_with(req.params.map(|(k, v)| "${percent(k)}=${percent(v)}"), "&")}"
		}

	## The kind-1 operation (num, text, bytes), or the encode problem.
	to_op : Http -> Try((U64, Str, List(U8)), Str)
	to_op = |req| {
		bytes = req.payload?
		limit = if (req.limit == 0) [] else [{ name: "boink-max-bytes", value: req.limit.to_str() }]
		lines = Str.join_with(req.headers.concat(req.directives).concat(limit).map(|h| "${h.name}\t${h.value}"), "\n")
		Ok((req.timeout, "${method_name(req.method)} ${req.full_url()}\n${lines}", bytes))
	}

	directive : Http, Str, Str -> Http
	directive = |req, name, value| { ..req, directives: req.directives.keep_if(|d| d.name != name).append({ name, value }) }
}

# A URL component: the unreserved bytes (RFC 3986) as they are, every other byte as `%XX`.
percent : Str -> Str
percent = |text| {
	hex = "0123456789ABCDEF".to_utf8()
	var $out = []
	for b in text.to_utf8() {
		keep = (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '-' or b == '.' or b == '_' or b == '~'
		if keep {
			$out = $out.append(b)
		} else {
			$out = $out.append('%').append(hex.get((b // 16).to_u64()) ?? '0').append(hex.get((b % 16).to_u64()) ?? '0')
		}
	}
	Str.from_utf8_lossy($out)
}

method_name : Http.Method -> Str
method_name = |m|
	match m {
		Get => "GET"
		Post => "POST"
		Put => "PUT"
		Patch => "PATCH"
		Delete => "DELETE"
		Head => "HEAD"
		Options => "OPTIONS"
		Other(s) => s
	}

is_2xx : U16 -> Bool
is_2xx = |s| s >= 200 and s < 300

# A kind-1 answer: 0 network, 1 timeout, 2 canceled, 3 denied, 4 opaque; else the
# status. The host gives the final URL as the pseudo header `boink-url`.
response_of : Io.Answer -> Try(Http.Response, Http.Error)
response_of = |a|
	match a.status {
		0 | 3 => Err(HttpErr(Network(a.text)))
		1 => Err(HttpErr(Timeout))
		2 => Err(Canceled)
		4 => Ok({ status: 0, url: "", headers: [], body: [] })
		status => {
			h = head_of(status, a.text)
			Ok({ status, url: h.url, headers: h.headers, body: a.body })
		}
	}

# The headers of an answer (`name<TAB>value` lines), `boink-url` the final URL.
head_of : U16, Str -> Http.Head
head_of = |status, text| {
	var $url = ""
	var $headers = []
	for line in text.split_on("\n") {
		match line.split_first("\t") {
			Ok({ before, after }) => if before == "boink-url" {
				$url = after
			} else {
				$headers = $headers.append({ name: before, value: after })
			}
			Err(_) => {}
		}
	}
	{ status, url: $url, headers: $headers }
}

content_length : List(Io.Header) -> Try(U64, [Unknown])
content_length = |headers|
	match headers.find_first(|h| h.name.with_ascii_lowercased() == "content-length") {
		Ok(h) => U64.from_str(h.value).map_err(|_| Unknown)
		Err(_) => Err(Unknown)
	}

# A failed answer of a transfer kind (105 to 108): 1 timeout, 2 canceled, any other
# (0 network, 3 denied by `restrict` or not on this host) the network error `text`.
failed : Io.Answer -> Http.Error
failed = |a|
	match a.status {
		1 => HttpErr(Timeout)
		2 => Canceled
		_ => HttpErr(Network(a.text))
	}

done_of : Io.Answer -> Try({}, Http.Error)
done_of = |a| if (a.status == 200) Ok({}) else Err(failed(a))

# Kind 106: `num` 1 sent (`text` "SENT\tTOTAL", an empty total unknown), 2 the head
# (`text` the status, then the header lines), 3 a chunk (`body`), 4 the end.
event_of : Io.Answer -> Try(Http.Event, Http.Error)
event_of = |a|
	if a.status != 200 {
		Err(failed(a))
	} else {
		match a.num {
			1 => {
				(sent, total) = match a.text.split_first("\t") {
					Ok({ before, after }) => (U64.from_str(before) ?? 0, U64.from_str(after).map_err(|_| Unknown))
					Err(_) => (U64.from_str(a.text) ?? 0, Err(Unknown))
				}
				Ok(Sent({ sent, send_total: total, received: 0, receive_total: Err(Unknown) }))
			}
			2 => {
				(first, rest) = match a.text.split_first("\n") {
					Ok({ before, after }) => (before, after)
					Err(_) => (a.text, "")
				}
				Ok(Head(head_of(U16.from_str(first) ?? 0, rest)))
			}
			3 => Ok(Chunk(a.body))
			_ => Ok(End)
		}
	}

## The wait before try `n + 1` (from 0) after `got`, or `Done`: 300 ms, doubled
## each time, at most 10 s; a `retry-after` in seconds when the server gives one.
retry_after : U64, Http.Method, List(Io.Header), U64, Try(Http.Response, Http.Error) -> Try(U64, [Done])
retry_after = |tries, method, headers, n, got| {
	keyed = headers.any(|h| h.name.with_ascii_lowercased() == "idempotency-key")
	safe = keyed or [Get, Head, Put, Delete, Options].contains(method)
	if n >= tries or !safe or !retryable(got) {
		Err(Done)
	} else {
		given = match got {
			Ok(res) => res.headers.find_first(|h| h.name.with_ascii_lowercased() == "retry-after").map_ok(|h| seconds(h.value)) ?? 0
			Err(_) => 0
		}
		if given > 0 {
			Ok(if (given >= 10) 10_000 else given * 1000)
		} else {
			Ok(if (n >= 5) 10_000 else ([300, 600, 1200, 2400, 4800, 9600].get(n) ?? 10_000))
		}
	}
}

# A `retry-after` value in seconds: all numerals, at most 9999 (an HTTP date is not read: 0).
seconds : Str -> U64
seconds = |v| {
	chars = v.to_utf8()
	if chars.is_empty() or chars.any(|b| b < '0' or b > '9') {
		0
	} else {
		chars.fold(0, |acc, b| if (acc < 1000) acc * 10 + (b - '0').to_u64() else acc)
	}
}

retryable : Try(Http.Response, Http.Error) -> Bool
retryable = |r|
	match r {
		Ok(res) => [408, 429, 500, 502, 503, 504].contains(res.status)
		Err(HttpErr(_)) => Bool.True
		Err(Canceled) => Bool.False
	}

web_json : Http.Web -> Str
web_json = |w| {
	q = |s| "\"${s}\""
	fields = [
		w.?mode.map_ok(
			|c| "\"mode\":${
				q(
					match c {
						Cors => "cors"
						NoCors => "no-cors"
						SameOrigin => "same-origin"
					},
				)
			}",
		),
		w.?cache.map_ok(
			|c| "\"cache\":${
				q(
					match c {
						Default => "default"
						NoStore => "no-store"
						Reload => "reload"
						NoCache => "no-cache"
						ForceCache => "force-cache"
						OnlyIfCached => "only-if-cached"
					},
				)
			}",
		),
		w.?keepalive.map_ok(|k| "\"keepalive\":${if (k) "true" else "false"}"),
		w.?priority.map_ok(
			|p| "\"priority\":${
				q(
					match p {
						High => "high"
						Low => "low"
						Auto => "auto"
					},
				)
			}",
		),
		w.?integrity.map_ok(|s| "\"integrity\":${Json.to_str(s)}"),
		w.?referrer.map_ok(|s| "\"referrer\":${Json.to_str(s)}"),
		w.?referrer_policy.map_ok(|s| "\"referrerPolicy\":${Json.to_str(s)}"),
	]
	"{${Str.join_with(fields.keep_oks(|x| x), ",")}}"
}

ok_res : U16, Str -> Http.Response
ok_res = |status, b| { status, url: "", headers: [], body: b.to_utf8() }

expect Http.request(Get, "/s").query("q", "a b").query("n", "1").full_url() == "/s?q=a%20b&n=1"
expect Http.request(Get, "/s?x=1").query("q", "z").full_url() == "/s?x=1&q=z"
expect Http.request(Get, "/users").path("a/b c").full_url() == "/users/a%2Fb%20c"
expect web_json({ keepalive: Bool.True, priority: High, referrer_policy: "no-referrer" }) == "{\"keepalive\":true,\"priority\":\"high\",\"referrerPolicy\":\"no-referrer\"}"
expect Http.read(Http.empty, ok_res(404, "")) == Err(Status(ok_res(404, "")))
expect Http.read(Http.empty, ok_res(0, "")) == Ok({})
expect Http.read(Http.decoded(Codec.text), ok_res(200, "hi")) == Ok("hi")
expect Http.header_of({ status: 200, url: "", headers: [{ name: "Vary", value: "a" }, { name: "vary", value: "b" }], body: [] }, "VARY") == Ok("a, b")
expect {
	r : Try(List(Str), Http.Problem)
	r = Http.read(Http.decoded(Codec.json({})), ok_res(200, "[\"a\",\"b\"]"))
	bad : Try(List(Str), Http.Problem)
	bad = Http.read(Http.decoded(Codec.json({})), ok_res(200, "{"))
	r == Ok(["a", "b"]) and bad.is_err()
}
expect Http.request(Post, "/u").body(Codec.json({}), { name: "Ada" }).to_op() == Ok((30_000, "POST /u\ncontent-type\tapplication/json", "{\"name\":\"Ada\"}".to_utf8()))
expect Http.request(Get, "/u").credentials(Include).credentials(Omit).to_op() == Ok((30_000, "GET /u\nboink-credentials\tomit", []))
expect {
	again = |req, n, got| (req.again)(req.method, req.headers, n, got)
	r = Http.request(Get, "/a").retry(3)
	busy = Ok(ok_res(503, ""))
	post = Http.request(Post, "/a").retry(3)
	keyed = post.header("Idempotency-Key", "k1")
	again(r, 0, busy) == Ok(300) and again(r, 2, busy) == Ok(1200) and again(r, 3, busy) == Err(Done) and again(post, 0, busy) == Err(Done) and again(keyed, 0, busy) == Ok(300) and again(r, 0, Ok(ok_res(404, ""))) == Err(Done) and again(r, 0, Ok({ status: 429, url: "", headers: [{ name: "Retry-After", value: "2" }], body: [] })) == Ok(2000) and again(r, 0, Err(Canceled)) == Err(Done)
}
expect {
	a = response_of({ status: 200, num: 0, text: "content-type\ttext/plain\nboink-url\thttps://x/y", body: [104] })
	a == Ok({ status: 200, url: "https://x/y", headers: [{ name: "content-type", value: "text/plain" }], body: [104] }) and response_of({ status: 1, num: 0, text: "", body: [] }) == Err(HttpErr(Timeout)) and response_of({ status: 2, num: 0, text: "", body: [] }) == Err(Canceled) and response_of({ status: 3, num: 0, text: "denied: 1", body: [] }) == Err(HttpErr(Network("denied: 1")))
}

expect Http.get("/a").to_op() == Http.request(Get, "/a").to_op()
expect Http.post("/u").json({ name: "Ada" }).to_op() == Http.request(Post, "/u").body(Codec.json({}), { name: "Ada" }).to_op()
expect Http.read(Http.as_text, { status: 200, url: "", headers: [], body: "hi".to_utf8() }) == Ok("hi")
expect Http.request(Get, "/u").path("é~").full_url() == "/u/%C3%A9~"
expect seconds("2") == 2 and seconds("120") == 120 and seconds("Wed, 21 Oct 2015 07:28:00 GMT") == 0 and seconds("") == 0 and seconds("99999999999999999999") == 9999
expect {
	a = |num, text, body| { status: 200, num, text, body }
	head = Head({ status: 206, url: "https://x/s", headers: [{ name: "Content-Length", value: "3" }] })
	event_of(a(1, "5\t10", [])) == Ok(Sent({ sent: 5, send_total: Ok(10), received: 0, receive_total: Err(Unknown) })) and event_of(a(1, "7\t", [])) == Ok(Sent({ sent: 7, send_total: Err(Unknown), received: 0, receive_total: Err(Unknown) })) and event_of(a(2, "206\nContent-Length\t3\nboink-url\thttps://x/s", [])) == Ok(head) and event_of(a(3, "", [1, 2])) == Ok(Chunk([1, 2])) and event_of(a(4, "", [])) == Ok(End) and event_of({ status: 3, num: 0, text: "denied: 106", body: [] }) == Err(HttpErr(Network("denied: 106"))) and event_of({ status: 2, num: 0, text: "", body: [] }) == Err(Canceled) and content_length([{ name: "content-length", value: "12" }]) == Ok(12)
}
expect Http.post("/u").body_stream("text/plain").to_op() == Ok((30_000, "POST /u\ncontent-type\ttext/plain\nboink-stream\t1", []))
expect Http.post("/u").json({ a: 1 }).body_stream("").to_op() == Ok((30_000, "POST /u\ncontent-type\tapplication/json\nboink-stream\t1", []))

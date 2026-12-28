---
description: "One HTTP API for every platform: build a request as a value, send it from a task, decode the answer and handle errors."
---

`core.Http` builds a request as a value and sends it from a [task](/docs/boink/tasks). The same code runs on the web, Blitz, DVUI, macOS, Android and iOS. To load a value and share it, use a [load](/docs/boink/loads). To show a value in one place, use [`{#await}`](/docs/boink/await).

```boink Users.boink
<script lang="roc">
import core.Ctx
import core.Http
import core.Io
import core.Writer

User : { id : U64, name : Str }

Model : { users : List(User), note : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { users: [], note: "" }

load! : Io({}), { users : Writer(List(User)), note : Writer(Str) } => Try({}, [Canceled])
load! = |io, w| {
	w.note.write!(|_| "loading")
	match Http.get("/api/users").send!(io, Http.as_json({})) {
		Ok(users) => {
			w.users.write!(|_| users)
			w.note.write!(|_| "")
		}
		Err(Canceled) => return Err(Canceled)
		Err(HttpErr(p)) => w.note.write!(|_| Http.message(HttpErr(p)))
	}
	Ok({})
}
</script>

<main>
	<button onclick={|_, ctx| ctx.at(users, note).first!("load", load!)}>Load</button>
	<p>{note}</p>
	{#each users as u (u.id)}
		<p>{u.name}</p>
	{/each}
</main>
```

`first!` ignores a second click while the request is pending. `latest!` cancels the older request instead.

## The parts of a request

| Part | Names | Notes |
|---|---|---|
| Start | `Http.get`, `post`, `put`, `patch`, `delete`, `head`, `options`, `Http.request(method, url)` | |
| Build | `header`, `query`, `path`, `timeout_ms`, `max_bytes`, `retry` | `query` and `path` encode. Use `path(id)`, not string interpolation, for an id |
| Body | `json(value)`, `body(codec, value)`, `file_body(id)`, `body_stream(type)` | The codec sets `content-type` |
| Send | `send!(io, expect)` in a task, `task(expect, reply)` in a handler | |
| Expect | `Http.as_json({})`, `Http.as_text`, `Http.decoded(codec)`, `Http.empty`, `Http.response` | All but `response` refuse a status outside 2xx |

## Errors

`send!` gives `Err(Canceled)` or `Err(HttpErr(problem))`. A problem is `Timeout`, `Network(why)`, `Status(response)`, `Decode(why)` or `Encode(why)`. `Http.message` gives a line for the user, and `Http.error_body(problem, codec)` decodes the body of a `Status`, such as the field errors of a 422.

The default timeout is 30 seconds. `timeout_ms(0)` sets no timeout. `retry(n)` tries again after a timeout, a network error, or a status 408, 429, 500, 502, 503 or 504, with a growing wait. It applies to `GET`, `HEAD`, `PUT`, `DELETE` and `OPTIONS`, and to a request with an `idempotency-key` header, so a plain `POST` is never sent twice.

## Send from a handler

`req.task(expect, reply)` makes a task for `ctx.run!`, `latest!` or `first!`. `reply` takes the result and returns the change of the model:

```
ctx.run!(Http.post("/log").json(event).task(Http.empty, |_| |m| m))
```

## Streams

`req.open!(io)` gives a transfer at once. `next!` gives its events one at a time (upload progress, the head, each chunk, the end), and `collect!` reads the rest and reports the progress. On macOS, Android and iOS, `open!` gives a `Network` error that says so.

## Platforms

| Subject | Differs on |
|---|---|
| Cookies, redirects, `fetch` options | The web and the native hosts, see [fetch and CORS](/docs/web/http) |
| Picked files as a body | Work on the web and macOS. DVUI, Blitz and Android refuse them |
| Android release APK | HTTPS only. A debug APK also allows `127.0.0.1` |

To test a request, see [Testing](/docs/boink/testing).

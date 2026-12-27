---
description: "HTTP in the browser is fetch, so CORS, cookies and the browser's options apply."
---

[HTTP](/docs/boink/http) explains requests, replies, errors, retries and canceling. In the browser a request is a `fetch`, so the rules of the browser apply.

```boink Quote.boink
<script lang="roc">
import core.Ctx
import core.Http

Model : { text : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "" }
</script>

<main>
	<button onclick={|_, ctx| ctx.run!(
		Http.get("/quote.txt").credentials(Include).web({ cache: NoStore }).task(Http.as_text, |r| |_| { text: r ?? "failed" }),
	)}>Get</button>
	<p>{text}</p>
</main>
```

## What the browser decides

- **The origin.** A path such as `/quote.txt` is sent to the server of the page. A request to another origin needs CORS headers from that server.
- **Cookies.** `credentials` is `SameOrigin` by default. `Include` also sends cookies to another origin, and the server must allow it.
- **Redirects.** `redirect(Follow | Error | Manual)` is the `redirect` option of `fetch`. `Manual` gives a response with status 0 that you cannot read.

## Browser options

`web({ ... })` passes options to `fetch`. Other platforms ignore them.

| Field | Values |
|---|---|
| `mode` | `Cors`, `NoCors`, `SameOrigin` |
| `cache` | `Default`, `NoStore`, `Reload`, `NoCache`, `ForceCache`, `OnlyIfCached` |
| `keepalive` | `Bool` |
| `priority` | `High`, `Low`, `Auto` |
| `integrity`, `referrer`, `referrer_policy` | `Str` |

## Uploads and streams

`file_body` sends a file that the user picked. The bytes stay in the browser and are not copied into the program.

A transfer started with `req.open!` reports progress and gives the response in pieces. A request body that you write while it is sent (`body_stream`) works only in Chromium, over HTTP/2. Other browsers answer `Network("request streams: not in this browser")`.

## While you develop

`boink dev` serves the files of `www/`, so a request for `/quote.txt` gets `www/quote.txt`. It is not an API server and does not forward requests. For your own API, serve the app and the API from [one server](/docs/web/basic-webserver), or allow CORS.

Tasks need JSPI: Chrome or Edge 137, Firefox 153, Safari 27, or later.

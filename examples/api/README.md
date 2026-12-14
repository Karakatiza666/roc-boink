# examples/api

A small client of a JSON API. It shows what `Http` does in an app that talks to a service. Each part of the page is one use of the API.

| Part | What it shows |
|---|---|
| List | `Http.get("/api/users").task(Http.as_json({}), reply)`: the typed answer goes into the model |
| Create | A JSON body, an `idempotency-key` and `retry(2)` (a POST is retried only with a key), the field errors of a 422 shown beside their inputs (`Http.error_body`), and `ctx.first!`, so that a double click sends one request |
| Search | Search as you type under `latest!`: an answer to an older query is dropped with its request |
| Report | A slow request with a Cancel button (`ctx.cancel!`) |
| Flaky | A GET that fails twice is retried; a POST with no key is not |
| Stream | A streamed response (`Http.open!`, `Transfer.next!`): the lines of NDJSON show as they arrive; Stop ends it |
| Upload | An upload with progress (`open!` and `Transfer.collect!`) |
| Login | A cookie login. The browser keeps the cookie (`.credentials(Include)`). A host that keeps no cookie (Blitz in this release) shows a note and turns the part off |

## Run

```sh
tools/zig/zig build host web-apps
node platforms/web/www/serve.mjs 8788 speed       # http://localhost:8788/api/
```

The dev server (`platforms/web/www/serve.mjs`) answers the routes of the example: `/api/users` (GET with `?q=`; POST, which answers 422 with `{"errors":[{"field","message"}]}` for a missing name or a bad email), `/flaky`, `/ndjson`, `/upload`, `/login`, `/me` and `/after/<ms>`.

## Specs

| File | Runs on |
|---|---|
| `specs/api.scm` | the web runner, with staged answers (`stub-http`, `:after`, `:chunks`, `expect-request`) on the test clock |
| `specs/api-web.scm` | the web, with the browser's own `fetch` against the dev server: the 422, the search, the flaky endpoint, the stream, the 256 KiB upload with its progress and the cookie login |
| `specs/api-blitz.scm` | Blitz, with its simulated answers: the list, the 422, the search, Cancel, the retries and the cookie login that finds no cookie jar |

The streams and the upload need the add-on `stream.js`. On the web it loads at the first `Http.open!` (the mount option `addons: { stream: ... }`; a site made by `boink build` has it). See [HTTP on each platform](../../docs/RECIPES.md#http-on-each-platform) for what each host does with each option.

---
description: "Give a web app its own server in Build.roc: boink dev runs it behind the dev server, and boink build writes it beside the site."
---

A web app can have its own server program, for an API or for [server rendering](/docs/web/ssr). The server is a Roc app file in the app directory, on any platform, such as basic-webserver or basic-cli. Name it in `Build.roc`:

```roc Build.roc
build : Build
build = Build.{
	web: Web.site("dist"),
	server: Server.roc("server.roc").answers(Paths(["/api"])).env([("GREETS_DB", "greets.db")]),
}
```

| Part of `Server` | Meaning |
|---|---|
| `Server.roc(file)` | The app file of the server. A path in the app directory |
| `.answers(All)` | The server answers every path. This is the default |
| `.answers(Paths([...]))` | The server answers the paths under these prefixes. boink serves the other paths of the site |
| `.env([(name, value)])` | More environment variables for the server in `boink dev` and `boink test` |
| `.output(path)` | Where `boink build` writes the server program. The default is `build/server` |

`boink new my-app --ssr` makes a server-rendered app with all of this in `src/`: `app.roc`, `server.roc` on basic-webserver, a `Build.roc` that names the server, `routes/` and a spec.

## In dev mode

`boink dev app.roc` builds the server, starts it on a free port and sends requests to it. The [dev server](/docs/web/dev-mode) stays in front, on its own port.

| Request | `answers(All)` | `answers(Paths([...]))` |
|---|---|---|
| `/__boink/*`, the dev client | boink | boink |
| `<base>/_boink/*`, the runtime and the wasm | boink | boink |
| A path under a prefix | The server | The server |
| Any other path | The server | boink |

The server gets these environment variables, and no others:

| Variable | Value |
|---|---|
| `PATH`, `HOME`, `TMPDIR` | Those of boink |
| `HOST` | `127.0.0.1` |
| `PORT` | A free port. Listen on it |
| `BOINK_WWW` | The dev site, with the shell `index.html` and `_boink/` |
| `BOINK_DEV` | `1` |
| The pairs of `.env` | As `Build.roc` gives them |

| You change | What happens |
|---|---|
| The markup | The page gets the new markup with no build. boink builds the server again and starts it |
| Code that the client and the server use | boink builds both. The page loads again when the new server accepts connections |
| A file that only the server uses | boink builds the server again and starts it. The page loads again and keeps its model |
| A file in `www/` | With `answers(All)`, the server starts again, because it reads the shell at its start |
| The server, with an error | The panel over the page shows the report, which starts with `server:`. The last good server continues to run |

Each line that the server writes comes to the terminal with the prefix `server: `. While the server starts again, a request waits at most 20 s. Then it gets a page that loads again when the server is ready. An HTML answer of the server gets the dev client, but a compressed one does not: do not compress when `BOINK_DEV` is set.

The server runs in the app directory. A file that it writes there, in `routes/` or in `www/`, starts a new build. Put a database or uploads in another subdirectory.

## Build and run

`boink build app.roc` writes the site, then the server program, with `--opt=speed`. `--server-opt=OPTION` gives other Roc options to the server build. `boink check` and `boink test` check the server file too.

```sh
boink build app.roc
BOINK_WWW=dist build/server
```

The server of `boink new --ssr` reads `HOST`, `PORT` and `BOINK_WWW`. It serves `_boink/`, `favicon.svg` and `favicon.ico`. Add the other files of `www/` to `site_files` in `server.roc`.

`boink test --host=web` starts the server behind the test server, so a spec with `(setup (page "/PATH"))` opens a page that the server renders. See [Testing](/docs/boink/testing#specs).

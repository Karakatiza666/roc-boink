---
description: "List what an app may do with core.Grant in the grants field of its App. A call without its grant fails before it reaches the host."
---

`core.Grant` lists the services that an app may use. Put the list in the `grants` field of the `App`:

```roc
import core.Grant

main = App.{
	init!, view, ops,
	grants: [
		Grant.http({ origins: ["https://api.example.com"] }),
		Grant.files,
		Grant.notifications,
	],
}
```

| `grants` | What the app may do |
|---|---|
| No field | Everything, as before grants |
| `[]` | Only the free services: time, random bytes, digests, the model, tasks, storage, standard input and output, workers, the region, announce, sounds and the device list |
| A list | The free services and the services of the list |

## The grants

| Grant | Allows |
|---|---|
| `Grant.http({ origins })` | HTTP requests and WebSockets to the origins |
| `Grant.files` | Picked, dropped, pasted and opened files, folders, remembered files |
| `Grant.paths` | The path file system (`pf.File` of Blitz and DVUI) |
| `Grant.clipboard` | `Clipboard` calls from code. The user's own paste into a text field needs no grant |
| `Grant.notifications` | Notifications |
| `Grant.open_urls({ schemes })` | `Os.open!` of a URL with one of the schemes |
| `Grant.open_files` | `Os.open!` of a file path or a `file:` URL |
| `Grant.processes({ programs })` | `Process.run!` and `Process.spawn!` of the programs |
| `Grant.tcp({ endpoints })` | TCP connections to the endpoints |
| `Grant.sqlite` | SQLite databases. A picked file as the database also needs `Grant.files` |
| `Grant.env({ names })` | `Os.env!` of the environment variables |
| `Grant.print` | Print and PDF |
| `Grant.microphone` | `Media.open!` with audio |
| `Grant.camera` | `Media.open!` with a camera |
| `Grant.js` | JS effects (`Js`). A JS function can do all that the page can do, so this grant has no list |

## Rules of the lists

| Grant | Entry | Compare |
|---|---|---|
| `http` | `SCHEME://HOST` or `SCHEME://HOST:PORT`. The scheme is `http` or `https`. No path, no `/` at the end | Scheme and host without case. The port exactly: `https://a.com` is the same as `https://a.com:443`. A WebSocket URL compares `ws` as `http` and `wss` as `https` |
| `open_urls` | A scheme without the colon: `"https"`, `"mailto"`. `"file"` is not allowed | Without case |
| `processes` | A full path: `"/usr/bin/git"` | Letter by letter. A name that the system finds in `PATH` (`"git"`) is refused |
| `tcp` | `Exact(host, port)`, `AnyHostOn(port)` or `AnyEndpoint` | The host without case |
| `env` | A name: `"HOME"` | Letter by letter |

A URL without a scheme (`/api/items`) is the origin of the page on the web, so it needs no grant. A `data:` or `blob:` URL also needs no grant. A URL that starts with `//` is refused: write its scheme.

Each list has at most 64 entries. Each grant can be in the list one time.

## Check the list in a test

The platform checks the list before `init!` with `Grant.check`. A list that is not valid stops the app with a message. Check the list in `roc test` to find the problem earlier:

```roc
expect Grant.check(app_grants) == Ok({})
```

| Problem | Cause |
|---|---|
| `ListedTwice(name)` | The same grant is in the list two times |
| `NotAnOrigin(text)` | An origin of `http` is not `SCHEME://HOST[:PORT]` |
| `NotAScheme(text)` | A scheme of `open_urls` has a character that is not a letter, digit, `+`, `-` or `.`, has fewer than two characters, or does not start with a letter |
| `FileScheme` | `"file"` is in `open_urls`. Use `Grant.open_files` |
| `NotAProgram(text)` | A program of `processes` is not a full path |
| `TooMany(name, count)` | A list has more than 64 entries |

`Grant.describe(problem)` gives the message.

## A call without its grant

A call that the grants do not allow does not go to the host. It fails with the text `not granted: Grant.NAME`, in the error type of the call:

| Call | Error |
|---|---|
| `Http.send!` | `HttpErr(Network("not granted: Grant.http"))` |
| `Os.open!` | `NotGranted` |
| `Os.env!` | `NotGranted` |
| `Process.run!` | `ProcessIo("not granted: Grant.processes")` |
| `Clipboard.text!`, `Media.open!` | `NotHere("not granted: Grant.clipboard")` |
| `Io.read_file!` | `Unreadable("not granted: Grant.files")` |

The operations on a stream, a connection, a process or a capture that a granted call opened need no more grant.

`Grant.guard` is the same pure Roc code on every platform. `Io.restrict` is a different tool: it narrows the `Io` that you give to a library. `Grant` limits the whole app.

## Checks in the macOS host

Some things do not go through a host call. The macOS platform gives the grants to its host, which checks them:

| Thing | Check |
|---|---|
| `<file-button>`, `<drop-zone>`, `<drag-source>` | Without `Grant.files`, the app stops when the element mounts, with `<file-button> needs Grant.files in the grants of the app` |
| An HTTP redirect | A redirect to an origin that is not granted fails the request with `not granted: redirect to ORIGIN` |
| A granted `http://` origin | At the start, the host writes one line to standard error for each origin that has no App Transport Security exception in `Info.plist` |

The other platforms do not check elements and redirects yet: their file elements work without `Grant.files`.

## What `boink build` checks

`boink build` reads the built program. It stops with an error in these cases:

| Case | Apps | Services |
|---|---|---|
| The app has `grants` and uses a service without its grant | All platforms | `Sqlite`, `Tcp`, `Process`, `Files.remember!`, `Notify`, `Print`, `Js` (web) |
| The app uses a service that the web platform does not have, with or without `grants` | Web | `Sqlite`, `Tcp`, `Process`, `Files.remember!` |

The other calls, for example HTTP or the clipboard, fail only when the app runs.

For the sandbox of a macOS app, see [App Sandbox](/docs/macos/bundle#app-sandbox).

## Where grants work

| Part | Status |
|---|---|
| `Grant`, `App.grants`, `Grant.check`, `Grant.guard` | In core |
| The check at start and the guard on host calls | Web, Blitz, DVUI, macOS, iOS, Android |
| The check of elements, redirects and plain HTTP | macOS |
| `boink build` reads the grants of the app, and refuses a service without its grant | In `boink build` and `boink bundle` |
| macOS: the App Sandbox entitlements from the grants | In `boink bundle` |

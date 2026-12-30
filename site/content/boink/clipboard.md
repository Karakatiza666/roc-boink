---
description: "Read and write the system clipboard with core.Clipboard, on every platform."
---

`core.Clipboard` reads and writes the text of the system clipboard. It is the same on every platform.

## From a handler

| Call | What it does |
|---|---|
| `Clipboard.copy!(ctx, text)` | Puts `text` on the clipboard. A failure goes to the console |
| `Clipboard.paste!(ctx, reply)` | Reads the clipboard, then runs `reply` with a `Try(Str, Clipboard.Problem)` |

```roc
import core.Clipboard

Model : { link : Str, pasted : Str }

copy_link! : Model, Ctx(Model) => Model
copy_link! = |m, ctx| {
	Clipboard.copy!(ctx, m.link)
	m
}

paste! : Model, Ctx(Model) => Model
paste! = |m, ctx| {
	Clipboard.paste!(ctx, |r| |now| { ..now, pasted: r ?? "" })
	m
}
```

On the web, call them from a click or a key press: a browser writes the clipboard only then.

## From a task

| Call | Result |
|---|---|
| `Clipboard.text!(io)` | `Try(Str, Clipboard.Problem)` |
| `Clipboard.set_text!(io, text)` | `Try({}, [Denied, NotHere(Str), Canceled])` |

## Problems

| Problem | Meaning |
|---|---|
| `Empty` | The clipboard has no text |
| `Denied` | The user or the browser refused |
| `NotHere(why)` | This host or page cannot use the clipboard. `why` says why |
| `Canceled` | The task was canceled |

## Platforms

| Platform | Read | Write | Notes |
|---|---|---|---|
| Web | Yes | Yes | Needs `https` or `localhost`. The browser can ask the user before a read |
| Blitz | Yes | Yes | Also the platform module `Clipboard` |
| DVUI | Yes | Yes | Also the platform module `Clipboard` |
| macOS | Yes | Yes | Newer versions of macOS can ask the user before a read. A read that the user does not allow gives `Empty` |
| Android | Yes | Yes | Android 10 and later give a read only to the app in front. Else a read gives `Empty` |
| iOS | Yes | Yes | iOS can ask the user before a read. A read that the user does not allow gives `Empty` |

`Io.restrict` without `desktop` answers `NotHere("denied: 40")` for a read and `NotHere("denied: 41")` for a write.

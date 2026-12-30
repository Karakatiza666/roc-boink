---
description: "Open a URL or a file, read an environment variable, announce a text to the screen reader, print and run programs, with core.Os, core.Print and core.Process."
---

`core.Os`, `core.Print` and `core.Process` are calls of the system around the app. Most of them wait, so they run in a [task](/docs/boink/tasks) and take its `io`. `Os.announce!` never waits.

## Open, environment and announce

| Call | What it does |
|---|---|
| `Os.open!(io, target)` | Opens a URL or a file in its default program. `Err(NotGranted)` when the [grants](/docs/boink/grants) do not allow the target |
| `Os.env!(io, name)` | The value of an environment variable, or `Err(NotSet)`. `Err(NotGranted)` when the [grants](/docs/boink/grants) do not list the name |
| `Os.announce!(io, text, Polite)` | Says `text` with the screen reader: VoiceOver on macOS, a hidden live region on the web. `Assertive` interrupts the speech in progress. A live text in a template does the same: `aria-live` of HTML, and of the macOS `text` element |

```roc
import core.Os

open_docs! : Io({}) => Try({}, [OpenFailed(Str), Canceled])
open_docs! = |io| Os.open!(io, "https://example.com/docs")
```

`Os.open!` waits until the opener has handed the target over. A target that starts with `-` is refused with `OpenFailed`, because the system would read it as an option. Write `./-name` for such a file.

## Print and PDF

```roc
import core.Print

save_pdf! : Io({}) => Try(List(U8), Print.Err)
save_pdf! = |io| Print.pdf!(io, "invoice")
```

| Call | What it does |
|---|---|
| `Print.page!(io)` | Opens the print panel for the content of the window. `Ok(Printed)`, or `Ok(Dismissed)` when the user closes the panel |
| `Print.pdf!(io, id)` | The bytes of a PDF of the element with this `id` attribute |

| Error | Meaning |
|---|---|
| `NotGranted` | The [grants](/docs/boink/grants) do not list `Grant.print` |
| `NotHere(why)` | This platform cannot do the call |
| `Failed(why)` | Anything else, for example no element with the id |
| `Canceled` | The task was canceled |

| Where it works | `page!` | `pdf!` |
|---|---|---|
| macOS | yes. It prints the whole page of the key window, also the parts that are scrolled out of sight. The panel is a sheet on the window | yes |
| Web | yes, with `window.print()`. The browser does not say if the user printed, so the answer is `Ok(Printed)` | `NotHere` |
| Blitz, DVUI, iOS, Android | `NotHere` | `NotHere` |

## Programs

```roc
import core.Process

out = Process.run!(io, { program: "git", args: ["log", "-1"] })?
line = Process.text(out)
```

`Process.run!` runs a program to its end. A program that ends with an exit code other than 0 is still an `Ok`: read `out.code`. `Process.spawn!` starts a program whose output you read line by line with `read_line!`, and `write!` sends it input. When the task is canceled, the program is ended.

## Where the calls work

| Calls | Blitz and DVUI | macOS | Web | iOS and Android |
|---|---|---|---|---|
| `Os.open!`, `Os.env!`, `Process` | yes | yes | no | no |
| `Os.announce!` | no effect yet | yes | yes | no effect yet |

Where a call does not work, the host answers that it cannot do it. `Os.open!` and the processes give an error with the reason. `Os.env!` gives `NotSet`.

## Moved modules

`pf.Process` and `pf.Desktop.open!` and `env!` in the platform modules now pass the calls on to `core.Process` and `core.Os`. The platform modules keep their names for one release. They are deprecated in 0.0.10 and go in 0.0.11, so import `core.Os` and `core.Process` in new code.

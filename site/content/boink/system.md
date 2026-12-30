---
description: "Open a URL or a file, read an environment variable, announce a text to the screen reader and run programs, with core.Os and core.Process."
---

`core.Os` and `core.Process` are calls of the system around the app. Most of them wait, so they run in a [task](/docs/boink/tasks) and take its `io`. `Os.announce!` never waits.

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

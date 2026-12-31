---
description: "Test a DVUI app with expect and with test scripts that click, type and check the window."
---

A DVUI app has three kinds of tests.

| Test | What it checks | Command |
|---|---|---|
| `expect` in a script | Your Roc functions | `boink test app.roc` |
| A test script | The window: texts, clicks, typing, tasks | The built program with `--boink-test` |
| A spec in `specs/` | The app on the spec driver of DVUI, with no window | `boink test app.roc`, after the `expect`s. See [Testing](/docs/boink/testing#specs) |

[Testing](/docs/boink/testing) explains `expect`.

## A test script

The test runner is part of the DVUI platform, so every built app has it. A script is a text file. This one tests the counter of [Getting started](/docs/dvui/getting-started):

```sh
expect text label "0"
click button#inc
expect calls 1
click button#inc
click button#dec
expect text label "1"
expect law
```

```sh
boink build --output=my-app app.roc
./my-app --boink-test counter.txt
```

The program prints one line for each step and ends with exit code 0, or 1 at the first step that fails. A script with no window steps opens no window, so it runs on a server too.

A selector is like CSS: `button`, `#inc`, `button#inc`, `.todo label`. A step that acts must match exactly one element. Add `@1` to pick the second match.

| Step | What it does |
|---|---|
| `click SEL`, `type SEL "text"`, `submit SEL`, `toggle SEL` | Act as the user |
| `expect text SEL "text"`, `expect count SEL N`, `expect attr SEL NAME "value"` | Check the window |
| `expect model "text"` | The printed model contains the text |
| `expect calls N` | The number of holes that the last step ran |
| `expect law` | The window matches the model |

## Tests with time and HTTP

A script runs tasks only when it has a `sim` or a `real` line. With `sim`, time moves only by `advance`, and `route` lines answer the requests. Nothing uses the network.

```sh
sim
route GET http://a.test/hints?q=milk 200 "oat milk" 40
type #new "milk"
advance 400
expect requests "GET http://a.test/hints?q=milk"
```

With `real`, the clock and the network are real, and `until 3000 expect ...` waits for a result.

## More checks

| Flag of the program | What it does |
|---|---|
| `--boink-seeds 0..20` | Runs a `sim` script once per seed. The seed changes the order of events that are due at the same time |
| `--boink-check` | Checks a running app after every turn, and for leaks at exit |
| `--boink-run` | Runs the app with no window |
| `--boink-help` | Lists all flags |

To practice this in a small app, do the lesson [Testing](/tutorial/dvui/testing).

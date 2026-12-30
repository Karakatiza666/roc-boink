---
description: "Specs are scripts, run in a checkout of the boink repository, that click through a macOS app and check what it shows."
---

A **spec** is a script that drives an app and checks it. Spec files end in `.scm`. Specs run the real engine, on a Mac against AppKit, and on Linux against a test host that records what AppKit would get.

The spec runner is part of the boink repository, not of the `boink` command. It runs the apps in `examples/macos/`. For your own app, test the Roc code with `expect` and `boink test`. See [Testing](/docs/boink/testing).

```sh
(test "Counter: two clicks up, one down"
  (setup
    (app "examples/macos/counter/app.roc" macos))
  (steps
    (expect-text (css "text") "0")
    (click (role button :name "+"))
    (click (role button :name "+"))
    (click (role button :name "-"))
    (expect-text (css "text") "1")
    (expect-law)))
```

## Run them

| Where | Command in the checkout |
|---|---|
| Linux | `tools/zig/zig build macos-linux-spec` runs the specs of all macOS examples |
| Mac | `scripts/macos.sh spec APP NAME` runs one, after `scripts/macos.sh host test` and `scripts/macos.sh build APP` |

Each spec has a golden file `NAME.verdict` beside it, which contains the expected output, with one line for each step. The run fails when its output differs from that file.

## Parts of a spec

| Part | Examples |
|---|---|
| Locators | `(role button :name "+")`, `(label "Name")`, `(text "2")`, `(css "text")` |
| Actions | `click`, `fill`, `check`, `press`, `focus`, `blur`, `submit` |
| Checks | `expect-text`, `expect-value`, `expect-visible`, `expect-absent`, `expect-count`, `expect-checked` |
| Model and engine | `expect-law`, `expect-calls`, `expect-writes` |
| Effects | `stub-http`, `run-effect` |
| Test host | `host-answer`, `host-event`, `expect-host`, and `folder` in the setup |
| Menus | `menu`, `context-menu`, `menu-button`, `expect-menu-item` ([menus](/docs/macos/menus)) |
| Close and Quit | `close-window`, `expect-held`, `quit`, `answer-question`, `expect-quit` ([windows](/docs/macos/windows#close-and-quit)) |
| Keep running | `reopen`, `expect-running` ([menu bar apps](/docs/macos/menu-bar-apps)) |
| Status items | `status-item` ([menu bar apps](/docs/macos/menu-bar-apps#status-items)) |

## The test host

A spec has no real system services. These steps say what the system answers, what happens outside the app and what the app asked for.

| Step | Meaning |
|---|---|
| `(host-answer "KIND" "TEXT")` | The next request of the service KIND gets TEXT. `:status 5` gives a failure status, `:hold` waits until the task is canceled |
| `(host-answer "pick-folder" "photos")` | The next `Files.pick_folder!` picks the folder `photos` of the setup. With no answer the user closes the panel |
| `(host-answer "file-on-disk" "")` | The next file that `files` or `drop` picks is a real file. The app reads it in the background, and `await-work` delivers the result |
| `(host-event "NAME" "DATA")` | An event from outside, such as `(host-event "media" "prefers-color-scheme dark")` |
| `(expect-host "LINE")` | The app made this request. Each step takes one request off the log |
| `(expect-host)` | No request is left in the log |

`(folder "photos" ("a.png" "x"))` in the setup makes a folder for the services that pick or list folders.

`css` names an element of the template, such as `text` or `vstack`. A macOS tree has no `div`. A spec does not check what the user sees, such as colors or smoothness.

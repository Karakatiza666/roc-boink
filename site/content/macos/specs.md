---
description: "Specs are scripts that click through a macOS app and check what it shows. boink test runs them on Linux and on a Mac."
---

A spec is a script that drives an app and checks it. Spec files end in `.scm`. Specs run the real engine, on a Mac against AppKit, and on Linux against a test host that records what AppKit would get.

Put the specs of your app in its `specs/` directory. `boink test` runs them after the `expect`s. See [Testing](/docs/boink/testing#specs).

```sh
(test "Counter: two clicks up, one down"
  (setup)
  (steps
    (expect-text (css "text") "0")
    (click (role button :name "+"))
    (click (role button :name "+"))
    (click (role button :name "-"))
    (expect-text (css "text") "1")
    (expect-law)))
```

## Run them

```sh
boink test app.roc
boink test --spec='counter*' app.roc
```

| Where | What runs the spec |
|---|---|
| x86_64 Linux | The Linux test host: the engine of the macOS platform with a recorder in place of AppKit. An app on a release URL gets the host of its release |
| An arm64 Mac | The Swift test host, on AppKit views. It needs a checkout of the repository, Xcode and a window server. Run `scripts/macos.sh host test` first |

A golden file `NAME.verdict` beside a spec is optional. When it is there, the lines of the run must be equal to it. `boink test --bless` writes it. The specs of the examples in `examples/macos/` run in a checkout with `tools/zig/zig build macos-linux-spec`.

The test host does not run `test-id` locators, `wait`, `until` and `expect-react`. `expect-rect` checks a frame on the Mac only.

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

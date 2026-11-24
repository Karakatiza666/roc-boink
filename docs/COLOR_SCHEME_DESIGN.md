# Colour scheme and motion preference in Roc (Q6b): design

Status: accepted by the web/boink session, 2026-11-24. No code yet. Queue row Q6b of `docs/gpu/blitz-design.md` section 12.
Reviewers: the web/boink session (core, html, templates) and the desktop session.

## 1. Problem

CSS sees `prefers-color-scheme` on both hosts. Roc code does not.

| Host | CSS sees the scheme | Roc sees it |
|---|---|---|
| Web | yes (browser) | no: only through a port the embedding page writes by hand |
| Desktop (Blitz) | yes, since Q6a: the XDG portal `color-scheme` (`platforms/desktop/host/src/portal.rs`), applied in `platforms/desktop/host/src/window.rs:456-471` and `:754-763` | no |
| DVUI | n/a | yes: `Dvui.on_scheme` (`packages/dvui/Dvui.roc:1260-1263`) |

App logic that needs the value (a chart palette, a canvas, an icon set, a "Theme: system" label)
has no source. The same is true for `prefers-reduced-motion`: the desktop reads it from the portal
since Q8 (`window.rs:651-657`), but only CSS and the animation engine use it. Value animations
(`docs/ANIMATION_DESIGN.md` E1, step A9) will want it in Roc.

Constraints (from the web/boink session):

1. A subscription, not a one-shot effect: a change of preference gives a turn.
2. Zero bytes in a release wasm that does not use it.

User values: keep the identity of `Html`, core and the template language; no large refactor; borrow
from known designs.

## 2. How subscriptions work now

```
Html.every / <boink:every>                 Roc: View.Sub(kind, arg, On(...))   packages/core/View.roc:53-61
        |  lowered by core (or emitted by the template `ops`)
        v
engine: a zero-size node; emits SUB / UNSUB  hostlib/engine/compile.zig:22 (only "task" is special)
        |
   +----+---------------------------------------------+
   v                                                  v
web: runtime.js startSub(kind, arg)          desktop: view.rs flush() records "task", "every"
     platforms/web/www/runtime.js:599-641              platforms/desktop/host/src/view.rs:82-90
     source fires: fire(block, index, data)            window subs: router.rs:189-195, ui.rs:96-102
     -> wasm export `fire` (host.zig:386)              -> Pending::Fire -> engine::fire (ui.rs:113-130)
```

Facts that the design uses:

- The kind is a string, a contract between a frontend and a platform (`View.roc:55-57`). The engine
  and the wasm host have no code for a kind, except `"task"`.
- The web host fires nothing during `apply` (`runtime.js:586-590`, `painting`). Task nodes start
  after the update through the `starts` queue (`runtime.js:294-300`).
- Prior art in this repo: `Dvui.on_scheme : ([Light, Dark], s -> s) -> View(s)`, "once when this
  node mounts, then on every change". The DVUI host keeps the last value sent to each subscription
  (`platforms/dvui/host/widgets.zig:1503-1526`, `scheme_sent`).

Prior art outside:

| Framework | API | What we take |
|---|---|---|
| Elm `Browser.Events` | `onResize : (Int -> Int -> msg) -> Sub msg`; no media query sub (apps use flags plus ports) | a `Sub` whose handler maps data to the model; typed data, not strings |
| Svelte 5 `svelte/reactivity` | `new MediaQuery('(prefers-reduced-motion: reduce)', fallback)`, `.current`; `svelte/motion` `prefersReducedMotion` | the current value at once, then changes; a fallback for the server render |
| Web platform | `matchMedia(q)`, `MediaQueryList` `change` event | the web source, unchanged |
| Media Queries 5 | discrete preference features with keyword values (`dark`/`light`, `reduce`/`no-preference`) | the keyword is the event data |

## 3. Options

| | A. Core `Sub` per feature (`Html.on_scheme`) | B. Html element (an attribute or a `<meta>`-like node) | C. Template element only (`<boink:scheme>`) | D. General media query string (`Html.on_media("(min-width: 40em)")`) | E. One-shot effect (`Host.color_scheme!`) |
|---|---|---|---|---|---|
| Gives a turn on change | yes | yes | yes | yes | no (constraint 1 fails) |
| Release wasm bytes when unused | 0 (unused Roc code is not compiled; host has no per-kind code) | 0 | 0 | 0 | more than 0: a `hosted` entry in every flavor, a host export |
| Fits the `Html` / core identity | yes: same shape as `every`, `on_window`, `on_url_change`; same name as `Dvui.on_scheme` | no: an element that is not in the DOM is a new concept | partial: L3 apps get nothing | yes on the web | no: effects are for tasks |
| Desktop source | portal (exists) | portal | portal | needs Stylo media evaluation per window, plus re-evaluation on each viewport change | portal |
| Typed in Roc | yes (`[Light, Dark]`) | yes | no (template `event` is a string) | no (Bool of a free string) | yes |
| Reduced motion too | yes, one more helper | yes | yes | yes | yes |
| Size of change | small | medium | small, but needs A for L3 | large on the desktop | small |

## 4. Recommendation

Option A, with a wire format that is general over the discrete preference features, so that D-like
growth needs no new kind:

- One new subscription kind `"media"`. Argument: the feature name, then its keyword values, split by
  newlines: `"prefers-color-scheme\ndark\nlight"`. The last value is the default ("no
  preference"). Event data: the keyword that matches now.
- Semantics, the same as `Dvui.on_scheme`: one turn when the node mounts (after the update that
  mounted it), then one turn for each change. A host sends a value to a subscription only when it
  differs from the last value sent to it.
- Typed helpers in `Html` for the features that both hosts have a source for: the colour scheme and
  reduced motion. The raw constructor stays private to `Html.roc` until a third feature has a
  desktop source.
- Templates: `<boink:media feature="..." on={...} />`; `event` is the keyword.
- One rule for both hosts: Roc reads the value that CSS reads. The desktop takes it from the window
  document's viewport, not from a second copy of the portal state, so CSS and Roc never disagree.

Ranged features (`width`, `orientation`) are out of scope: they are layout (CSS, `on_window
"resize"`), and they would need option D's per-window evaluation.

## 5. Roc API

In `packages/html/Html.roc`, next to `on_url_change` (`Html.roc:465-467`):

```roc
## The user's colour scheme (Media Queries 5 `prefers-color-scheme`): once when
## this node mounts, then on every change. `Light` when the system says nothing.
## For looks prefer CSS (`@media (prefers-color-scheme: dark)`); this is for logic.
on_scheme : ([Light, Dark], s -> s) -> View(s)
on_scheme = |k| media("prefers-color-scheme\ndark\nlight", |v, s| k(if v == "dark" Dark else Light, s))

## The user asks for less motion (`prefers-reduced-motion: reduce`): once when
## this node mounts, then on every change.
on_reduced_motion : (Bool, s -> s) -> View(s)
on_reduced_motion = |k| media("prefers-reduced-motion\nreduce\nno-preference", |v, s| k(v == "reduce", s))
```

Private, at module level (as `key_event` is):

```roc
media : Str, (Str, s -> s) -> View(s)
media = |arg, k| Sub("media", arg, On("media", 0, Pure(|s, _, _, ev| k(ev, s))))
```

Use:

```roc
view = View.el("div", [], [
	Html.on_scheme(|scheme, m| { ..m, scheme }),
	View.text_of(|m| if m.scheme == Dark "dark" else "light"),
])
```

Template (`docs/TEMPLATES_DESIGN.md` 4.7 gets one row):

| Element | Core value | `event` |
|---|---|---|
| `<boink:media feature="prefers-color-scheme" on={scheme = event} />` | `Sub("media", "prefers-color-scheme\ndark\nlight", On("media", ...))` | `"dark"` or `"light"` |
| `<boink:media feature="prefers-reduced-motion" on={...} />` | `Sub("media", "prefers-reduced-motion\nreduce\nno-preference", ...)` | `"reduce"` or `"no-preference"` |

`zig/boink/src/gen.zig` keeps the feature table (the values of each feature) and rejects an unknown
feature at compile time (error `SUBSCRIPTION`). The table costs nothing at run time.

## 6. Engine and hosts

### 6.1 Engine (`hostlib/engine`) and the wasm host (`platforms/web/host`)

No change. A `"media"` node is a subscription node like `"every"`. The wasm host passes the kind
string through (`SUB` op) and has the `fire` export already.

### 6.2 Web (`platforms/web/www/runtime.js`)

A new case in `startSub` (`runtime.js:599-641`), about 15 lines:

```js
case 'media': {
  const [feature, ...values] = arg.split('\n');
  const lists = values.map((v) => matchMedia(`(${feature}: ${v})`));
  let sent;
  const send = () => {
    const v = values[lists.findIndex((l) => l.matches)] ?? values.at(-1);
    if (v !== sent) go((sent = v));
  };
  lists.forEach((l) => l.addEventListener('change', send));
  const stop = () => lists.forEach((l) => l.removeEventListener('change', send));
  mounted.push([`${block}:${index}`, stop, send]); // first value after this update
  return stop;
}
```

- `mounted` drains next to `starts` (`runtime.js:294-300`). For each `[id, stop, send]` it calls
  `send` only when `subs.get(id) === stop`. `subs.has(id)` is not enough: a subscription that was
  removed and added again in the same update has the same id, and the old entry must not fire.
- No feature table in JS: the values come from the argument.
- Server render and hydration: the static render uses the model's own default (Svelte's
  "fallback"); the mount turn then corrects it. Looks stay in CSS, so the first paint is right.

### 6.3 Desktop (`platforms/desktop/host`)

| Where | Change |
|---|---|
| `view.rs:82-90` (`flush`) | `Op::Sub` kind `"media"`: record `(block, index) -> (feature, values)` in `v.media`, and queue a mount fire. `Op::Unsub`: remove it and its last sent value |
| `ui.rs` (new `media_fires(k)`) | for each media sub of window `k` (`subs_of(k)`, as `window_event` at `ui.rs:96-102`): the current keyword, from the window document: `viewport().color_scheme` for `prefers-color-scheme`, the reduced-motion flag for `prefers-reduced-motion`, the default value for any other feature. A `Pending::Fire` only when the keyword differs from the last sent |
| `window.rs:647-657` (portal change), `:806-811` (`ThemeChanged`, macOS and Windows), `:754-763` (first answer) | after the documents are updated, `media_fires` for each open window, pushed as the window events are |
| loop, after `flush` | queued mount fires run before the next paint, in the same place as task starts (`view.rs` `next_task_start`) |
| `uiscript.rs:742-749` (`scheme`), `:844-850` (`motion`) | call the same function, so the headless harness tests the Roc path, with log line `sub media "dark"` |

Order at start: the first view mounts while the portal thread reads (`window.rs:905-928`). The mount
fire sends the document's scheme at that time (light). When the first answer comes, before any window
is made, the change path sends `dark` if it differs. Both turns come before the first frame, so
nothing flickers. With no portal, no bus or `BOINK_PORTAL=0`, the value stays the winit theme or
light, as CSS sees it.

## 7. The zero-byte argument

| Part of a release wasm | Why it does not grow for an app that does not use the feature |
|---|---|
| Zig host (`host.wasm`) | no new code: the `SUB` path and `fire` are kind-agnostic (6.1) |
| Engine | no new code |
| Roc of `Html` | Roc compiles only the functions reachable from the app's `provides`; `on_scheme`, `on_reduced_motion`, `media` and their string literals are not reachable |
| Template output | `gen.zig` emits the `Sub` only for a `<boink:media>` in the source; the feature table is compiler data |
| Platform flavor | no new `hosted` entry, no new flavor (unlike option E, or the gates flavor) |

`runtime.js` grows by about 15 lines (about 0.3 KB unminified). It is not part of the wasm and is
the same file for every app (accepted, decision 4).

How to check (a gate of step M1, in `scripts/boink-test.sh` or a new `scripts/media-size.sh`):

1. The real gate. Build four apps with `scripts/roc-build-app.sh ... release` on the commit before
   and after, and expect `cmp` to report byte-identical wasm:
   `examples/counter.roc` (no subscription), `examples/todomvc_tpl` (template, `release-ops`),
   `examples/ports.roc` (`on_port_with`) and `examples/time.roc` (`Html.every`, so the subscription
   path is checked too).
2. A weak extra check: `grep -c prefers- out.wasm` is 0 for those apps. A string can sit in a data
   section in another encoding, so this check alone proves nothing; step 1 decides.
3. Positive control: the new example (`examples/scheme.roc`) contains `prefers-color-scheme` and
   only that app grows.

## 8. Tests

| Level | Test | Cases |
|---|---|---|
| Core | `TestHost` tests in `packages/html/Html.roc` (`TestHost.fire_on(h, "media", 0, "media", "dark")`) | data `dark`/`light`/unknown map to `Dark`/`Light`/`Light`; reduce maps to `True` |
| Templates | `zig/boink` gen tests (`scripts/boink-test.sh`) | lowering of both features; unknown feature, missing `on`, children: `SUBSCRIPTION` errors |
| Shared parity | `tests/parity/media/media_*.txt` in the shared step language, run by `tests/e2e/parity.mjs` (web, `page.emulateMedia({ colorScheme, reducedMotion })`, real `change` events) and by the desktop harness (`scheme`, `motion` steps) | mount value; light to dark gives exactly one turn; same value again gives none; hidden node (`View.show`): no turn and `app.subs()` drops (web); law check `ok` |
| Web e2e | `tests/e2e/scheme_test.roc` (roc-playwright has no `emulateMedia`, so only the default case: mount gives `light`) | smoke in `zig build e2e-web` |
| Desktop real window | `tests/desktop/theme/check.py`: one more case with `examples/desktop/scheme.roc` (shows the scheme as text) on the private D-Bus session with the fake portal | portal dark at start: the Roc text is `dark` (event log `BOINK_LOG_EVENTS`: one `sub media "dark"`); `SettingChanged` to light: one more turn; no portal: `light`, one turn |
| Size | 7, steps 1 to 3 | byte-identical wasm for the 4 apps |

Revert checks (each must make a test fail): remove the mount fire; remove the change fire; remove the
"only when it differs" check (a second identical turn); remove the `mounted` check; weaken it to
`subs.has(id)` (a parity case hides and shows the node in one update, then expects one mount turn
from the new subscription only).

## 9. Steps and gates

Order: M0 and M1 after D4d and before animation A4; M3 with the web/boink session's LSP items; M2
after the M1 commit hash is known.

| Step | Owner | Work | Gate |
|---|---|---|---|
| M0 | web/boink | `Html.on_scheme`, `on_reduced_motion`, private `media` (`packages/html/Html.roc`); core tests; `scripts/api-check.sh` | `scripts/roc-test.sh` passes; revert checks fail |
| M1 | web/boink | `runtime.js` case and `mounted` queue; `examples/scheme.roc`; `parity.mjs` steps `scheme light\|dark`; web e2e smoke | CI steps `e2e-web`, `parity-web` pass; section 7 `cmp` is byte-identical for the 4 apps |
| M2 | desktop | `view.rs`, `ui.rs`, `window.rs`, `uiscript.rs`; the shared `tests/parity/media/*.txt` scripts (written with M2, after M1, run on both hosts); `tests/desktop/theme` case | CI steps `desktop-test`, `desktop-window`, `parity-web` pass; revert checks fail |
| M3 | web/boink | `<boink:media>` in `zig/boink/src/gen.zig`, LSP completion (`zig/boink/src/lsp_analyze.zig`), `docs/TEMPLATES_DESIGN.md` 4.7 row | `scripts/boink-test.sh`, CI step `boink-lsp` |
| M4 | both | `examples/desktop/todos.roc` shows "system" in its Theme label from `on_scheme`; `CHANGELOG.md`; Q6b row done in `docs/gpu/blitz-design.md` | `release` dry run |

## 10. Decisions (were open questions; web/boink session, 2026-11-24)

| # | Question | Decision |
|---|---|---|
| 1 | Kind name | `"media"`. DVUI is frozen and keeps `Sub("window", "scheme", ...)`. If DVUI comes back, it moves to `"media"`, so all frontends use one wire |
| 2 | `Ctx` handler form (`on_scheme_with`) | No, until an app needs it |
| 3 | A value at start with no extra turn (Elm's flags) | No. The mount turn is enough: one path |
| 4 | About 0.3 KB more in `runtime.js` | Accepted. No gate, no per-app trim item |
| 5 | More features (`prefers-contrast`, `forced-colors`, ...) | A helper only for a feature with a desktop source (the portal has `contrast`) |
| 6 | Animation | Left to the app. Built-in animations follow reduced motion in the host. Value animations (A9) may use `on_reduced_motion` in examples; `Motion` does not subscribe by itself |

# Colour scheme and motion preference in Roc (Q6b): design

Status: accepted by the web/boink session, 2026-11-24. M0 and M1 done (web), 2026-11-25; results in 9.1. M2 done (desktop), 2026-11-25; results in 9.2. M3 done (templates), 2026-11-25; results in 9.3. M4 done (desktop), 2026-11-25; results in 9.4. Q6b is done. Queue row Q6b of `docs/gpu/blitz-design.md` section 12.
Reviewers: the web/boink session (core, html, templates) and the desktop session.

## 1. Problem

CSS sees `prefers-color-scheme` on both hosts. Roc code does not.

| Host | CSS sees the scheme | Roc sees it |
|---|---|---|
| Web | yes (browser) | no: only through a port the embedding page writes by hand |
| Desktop (Blitz) | yes, since Q6a: the XDG portal `color-scheme` (`platforms/blitz/host/src/portal.rs`), applied in `platforms/blitz/host/src/window.rs:456-471` and `:754-763` | no |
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
     platforms/web/www/runtime.js:599-641              platforms/blitz/host/src/view.rs:82-90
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
- Templates: `<boink:media feature="..." on={|e| ...} />`; the handler's parameter (`e`) is the keyword (`event` before boink 0.15.0).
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

| Element | Core value | The parameter |
|---|---|---|
| `<boink:media feature="prefers-color-scheme" on={\|e\| scheme = e} />` | `Sub("media", "prefers-color-scheme\ndark\nlight", On("media", ...))` | `"dark"` or `"light"` |
| `<boink:media feature="prefers-reduced-motion" on={\|e\| ...} />` | `Sub("media", "prefers-reduced-motion\nreduce\nno-preference", ...)` | `"reduce"` or `"no-preference"` |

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

### 6.3 Desktop (`platforms/blitz/host`)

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
   `examples/counter_l3/app.roc` (no subscription), `examples/todomvc` (template, `release-ops`),
   `examples/ports_l3/app.roc` (`on_port_with`) and `examples/time_l3/app.roc` (`Html.every`, so the subscription
   path is checked too).
2. A weak extra check: `grep -c prefers- out.wasm` is 0 for those apps. A string can sit in a data
   section in another encoding, so this check alone proves nothing; step 1 decides.
3. Positive control: the new example (`examples/scheme_l3/app.roc`) contains `prefers-color-scheme` and
   only that app grows.

## 8. Tests

| Level | Test | Cases |
|---|---|---|
| Core | `TestHost` tests in `packages/html/Html.roc` (`TestHost.fire_on(h, "media", 0, "media", "dark")`) | data `dark`/`light`/unknown map to `Dark`/`Light`/`Light`; reduce maps to `True` |
| Templates | `zig/boink` gen tests (`scripts/boink-test.sh`) | lowering of both features; unknown feature, missing `on`, children: `SUBSCRIPTION` errors |
| Shared parity | `tests/parity/media/media_*.txt` in the shared step language, run by `tests/e2e/parity.mjs` (web, `page.emulateMedia({ colorScheme, reducedMotion })`, real `change` events) and by the desktop harness (`scheme`, `motion` steps) | mount value; light to dark gives exactly one turn; same value again gives none; hidden node (`View.show`): no turn and `app.subs()` drops (web); law check `ok` |
| Web e2e | `tests/e2e/scheme_test.roc` (roc-playwright has no `emulateMedia`, so only the default case: mount gives `light`) | smoke in `zig build e2e-web` |
| Desktop real window | `tests/blitz/theme/check.py`: one more case with `examples/blitz/scheme_l3/scheme.roc` (shows the scheme as text) on the private D-Bus session with the fake portal | portal dark at start: the Roc text is `dark` (event log `BOINK_LOG_EVENTS`: one `sub media "dark"`); `SettingChanged` to light: one more turn; no portal: `light`, one turn |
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
| M0 (done, 17357a2) | web/boink | `Html.on_scheme`, `on_reduced_motion`, private `media` (`packages/html/Html.roc`); core tests; `scripts/api-check.sh` | `scripts/roc-test.sh` passes; revert checks fail |
| M1 (done, 9.1) | web/boink | `runtime.js` case and `mounted` queue; `examples/scheme_l3/app.roc`; `parity.mjs` steps `scheme light\|dark`; web e2e smoke | CI steps `e2e-web`, `parity-web` pass; section 7 `cmp` is byte-identical for the 4 apps |
| M2 (done, 9.2) | desktop | `view.rs`, `ui.rs`, `window.rs`, `uiscript.rs`; the shared `tests/parity/media/*.txt` scripts (written with M2, after M1, run on both hosts); `tests/blitz/theme` case | CI steps `blitz-test`, `blitz-window`, `parity-web` pass; revert checks fail |
| M3 (done, 9.3) | web/boink | `<boink:media>` in `zig/boink/src/gen.zig`, LSP completion (`zig/boink/src/lsp_analyze.zig`), `docs/TEMPLATES_DESIGN.md` 4.7 row | `scripts/boink-test.sh`, CI step `boink-lsp` |
| M4 (done, 9.4) | both | `examples/blitz/todos_l3/todos.roc` shows "system" in its Theme label from `on_scheme`; `CHANGELOG.md`; Q6b row done in `docs/gpu/blitz-design.md` | `release` dry run |

### 9.1 Results of M0 and M1 (web/boink session, 2026-11-25)

| Step | Where | What |
|---|---|---|
| M0 | `packages/html/Html.roc:447-456` | `on_scheme`, `on_reduced_motion` |
| M0 | `packages/html/Html.roc:486-487` | private `media` |
| M0 | `packages/html/Html.roc:510-543` | 2 expects: keyword to typed value with `TestHost.fire_on(h, "media", n, "media", ...)`; the wire |
| M1 | `platforms/web/www/runtime.js:644-659` | `case 'media'` in `startSub` |
| M1 | `platforms/web/www/runtime.js:301-306`, `:921` | the `mounted` queue, drained after `starts`, with the check `subs.get(id) === stop` |
| M1 | `examples/scheme_l3/app.roc` | the scheme and reduced motion as text; `#log` lists the turns; `#hide`, `#renew` for the parity scripts |
| M1 | `tests/e2e/scheme_test.roc` (part 1) | smoke: mount gives `light`, `no-preference`, `app.subs()` is 2, law ok |
| M1 | `tests/e2e/parity.mjs` | steps `scheme light\|dark`, `expect subs N`, `web: resub` |
| M1 | `scripts/parity-web.sh` | runs `tests/parity/media/media_*.txt` against `examples/scheme_l3/app.roc`; `PARITY_MEDIA_DIR` gives another directory (drafts) |
| M1 | `scripts/media-size.sh` | the gate of section 7 |

The shared scripts were written with M1 as drafts and are in `tests/parity/media/` since M2
(39dfc80): `media_mount`, `media_change`, `media_hide`, `media_renew`.

| Parity case (web) | Script | Result |
|---|---|---|
| mount value: one turn each | `media_mount` | ok |
| light to dark: exactly one turn; same value again: none (scheme and motion) | `media_change` | ok |
| hidden node: no turn, `app.subs()` 2 to 0; shown again: one mount turn with the value of now | `media_hide` | ok |
| removed and added in one update (`#renew`, a new key): one mount turn from each new subscription | `media_renew` | ok |
| the same id removed and added twice in one update (`web: resub`): one turn | `media_renew` | ok |
| law check | all 4 | ok |

On the web, an id never comes back: a block handle has a generation (`unpack` in `hostlib/engine/engine.zig` drops a handle whose
generation is old). So `#renew` does not reach the `subs.get(id) === stop` check; the web-only step
`resub` does. It gives the runtime an op list of its own (UNSUB, SUB, UNSUB, SUB of the colour
scheme subscription's id) through a copy of the wasm exports. The check stays for the desktop,
where M2 decides how a sub is keyed.

| Revert check (each must fail) | Result |
|---|---|
| M0: `on_scheme` maps the wrong keyword | 1 expect fails |
| M0: `on_reduced_motion` is `True` for an unknown keyword | 1 expect fails |
| M0: the order of the keywords in the argument | 1 expect fails |
| M0: kind `"window"` in place of `"media"` | 2 expects fail |
| M1: no mount fire | 4 scripts fail |
| M1: no change fire | `media_change`, `media_renew` fail |
| M1: no "only when it differs" check (2 `change` events per change: one per keyword list) | `media_change`, `media_renew` fail |
| M1: no `mounted` check | `media_renew` fails (resub: 2 turns) |
| M1: `subs.has(id)` in place of `subs.get(id) === stop` | `media_renew` fails (resub: 2 turns) |
| Size gate: `Html.text` adds "!" | 4 apps FAIL (+2 to +115 B) |

Size gate (`scripts/media-size.sh`, release flavor, opt `size`): the packages of `8992efc` and of
the working tree, with the same copy of `platforms/web`.

| App | What it uses | Release wasm | `cmp` | `prefers-` in the wasm |
|---|---|---|---|---|
| `examples/counter_l3/app.roc` | no subscription | 65,452 B | identical | 0 |
| `examples/ports_l3/app.roc` | `on_port` | 67,407 B | identical | 0 |
| `examples/time_l3/app.roc` | `Html.every` | 75,004 B | identical | 0 |
| `examples/subs_l3/app.roc` | `Html.every` (each, show, switch) | 81,446 B | identical | 0 |
| `examples/todomvc` | template, `release-ops` | 92,908 B | identical | 0 |
| `examples/scheme_l3/app.roc` (control) | `on_scheme`, `on_reduced_motion` | 73,880 B | n/a | yes |

CI steps (the commands of `scripts/ci.sh`, each in a scope of 16 GB, time inside the lock):

| Step | Result | Time |
|---|---|---|
| `scripts/roc-test.sh` (`tests/unit/main.roc`) | 97 tests pass | 3 s |
| `test` | pass | 126 s |
| `boink-test` | pass | 17 s |
| `e2e-web-1` (with `scheme_test`, 13 s) | 26/26 pass | 288 s |
| `e2e-web-2` | pass | 292 s |
| `parity-web` (6 anim, 4 media scripts of `tests/parity/media/`) | pass | 11 s |
| `l3-sets` | pass | 301 s |
| `scripts/media-size.sh` | 5 apps identical, control ok | 10 s |

### 9.2 Results of M2 (desktop session, 2026-11-25)

| Where | What |
|---|---|
| `platforms/blitz/host/src/view.rs:37-62` | `Media` and `media_op`: a `media` SUB records the feature, the keywords and its place in op order, with nothing sent; an UNSUB removes it |
| `platforms/blitz/host/src/ui.rs:351-396` | `media_now` (the keyword from the window document's viewport: `color_scheme`, `reduced_motion`; else the default), `media_fires` (only a keyword that differs from the last one sent; mount values in op order), `run_media` (at most 16 rounds) |
| `platforms/blitz/host/src/window.rs:672`, `:792` | the loop turn, after the portal's scheme and motion changes and `ThemeChanged` reached the documents; and once at the start, after the first windows open with the portal's first answer, so the mount values come before the first frame (one turn each) |
| `platforms/blitz/host/src/uiscript.rs:374`, `:1143` | the harness sends them in `settle` (so `scheme` and `motion` go through the same path); new step `expect subs N` (the web's `app.subs()`) |
| `examples/blitz/scheme_l3/scheme.roc` | the desktop copy of `examples/scheme_l3/app.roc` (only the platform line differs) |
| `tests/parity/media/media_*.txt`, `.expected` | the 4 scripts, moved from `.tmp/parity-media/`; `expect subs` runs on both hosts now (no `web:`); `media_change` also goes back to `no-preference`; desktop outputs in `.expected` (`scripts/blitz.sh ui parity/media/NAME`) |
| `tests/blitz/theme/check.py:274-298` | 3 cases with `examples/blitz/scheme_l3/scheme.roc` and `BOINK_LOG_EVENTS`: portal dark and `reduced-motion` 1 (`dark`, `reduce`, both before the first frame); `SettingChanged` to light (one more turn, `light`); no portal (`light`, `no-preference`) |

Decisions:

- A sub is keyed by (block, index). The engine never gives a block id again (9.1), and a SUB always makes a new entry with nothing sent, so a subscription removed and added again in one update cannot get a stale value or lose its mount value. The host's unit test `media_resub_is_fresh` (`view.rs:217`) checks this with an UNSUB, SUB, UNSUB, SUB op list (the desktop form of the web's `resub`).
- No queue of mount fires: one check (`media_fires`) after each update sends both the mount values and the changes. The places of 6.3 (portal change, `ThemeChanged`, first answer) all go through the loop turn, which runs it after the documents are updated.
- Reduced motion: the desktop source is the portal (`reduced-motion`, else GNOME's `enable-animations`, Q8), through the document's `reduced_motion` flag. No new helper (decision 5).

| Revert check (each must fail) | Result |
|---|---|
| no mount fire (`sent` set to the value of now at the first check) | 4 media scripts fail; 3 theme media cases fail |
| no change fire (only an entry with nothing sent fires) | `media_change`, `media_renew` fail; theme `SettingChanged` case fails |
| no "only when it differs" check | 4 media scripts fail |
| stale entry (UNSUB keeps the entry, SUB keeps the old one) | unit test `media_resub_is_fresh` fails; `media_hide`, `media_renew` fail |
| no check in the loop turn | theme `SettingChanged` case fails (no `light` turn) |
| no check at the start (the turn sends them after the first frame) | 3 theme media cases fail (no turn before the first frame) |

| Gate (CI step, working tree with the uncommitted M1 and C1 edits) | Result |
|---|---|
| `blitz-test` | pass, 361 s (ui 64 of 64, with the 4 media scripts; unit test `media_resub_is_fresh`) |
| `blitz-window` | pass, 41 s (theme: 6 scheme, 4 motion and 3 media cases) |
| `parity-web` (the same 4 scripts of `tests/parity/media/`) | pass |
| `blitz-windows`, `blitz-dev-window`, `blitz-a11y`, `blitz-cross`, `blitz-release-smoke` | pass |

### 9.3 Results of M3 (web/boink session, 2026-11-25)

| Where | What |
|---|---|
| `zig/boink/src/gen.zig:14-21` | `media_features`: each feature and its keywords, the default last |
| `zig/boink/src/gen.zig:1120`, `:1123-1187` | `sub_kinds`; `lowerSub`: kind `media`, attribute `feature`; the argument is the feature and its keywords; the handler's event is `media`; an unknown feature is `SUBSCRIPTION` |
| `zig/boink/src/lsp_analyze.zig:216-217`, `:306` | the context `attr_value` (in the quoted value of an attribute) |
| `zig/boink/src/lsp_analyze.zig:705-707`, `:735`, `:755-756` | completion: the tag `boink:media`, its attributes `feature` and `on`, the values of `feature` from `gen.media_features` |
| `zig/boink/src/lsp_analyze.zig:1308` | unit test of that completion (run by `zig build boink-lsp-test`) |
| `tests/boink/media/` | `Media.boink` (both features), golden `Media.roc` and `Media.roc.map`; `app.roc`: `roc check` and 3 expects |
| `tests/boink/err_media_feature/`, `err_media_on/`, `err_media_kids/` | the 3 errors (`messages.txt`); `tests/lsp/client.py` also runs them through the server |
| `docs/TEMPLATES_DESIGN.md` 4.7 | one row for each feature |

Lowering (`tests/boink/media/Media.roc:78-79`):

| Template | Core value |
|---|---|
| `<boink:media feature="prefers-color-scheme" on={\|e\| scheme = e} />` | `Sub("media", "prefers-color-scheme\ndark\nlight", boink_on("media", 0, 0))` |
| `<boink:media feature="prefers-reduced-motion" on={\|e\| motion = e} />` | `Sub("media", "prefers-reduced-motion\nreduce\nno-preference", boink_on("media", 0, 1))` |

| Expect (`tests/boink/media/app.roc`) | What it checks |
|---|---|
| `fire_on("media", 0, "media", "dark")`, then `(1, "reduce")` | the handler's parameter is the keyword; the model and the HTML; law check |
| `subs(Template.lower(view))` equals `subs(Template.lower(l3))` | the L3 form (`Html.on_scheme`, `Html.on_reduced_motion`) has the same ops: code 8, mode, kind `media`, argument |
| `subs(Media.ops)` equals `subs(Template.lower(view))` | the op list boink emits (release-ops) is the same |

| Error (title `SUBSCRIPTION`) | Message |
|---|---|
| `feature="prefers-contrast"` | `` `feature` of `<boink:media>` is `prefers-color-scheme` or `prefers-reduced-motion`, not `prefers-contrast`. `` |
| no `on` | `` `<boink:media>` needs a handler: `on={\|e\| ...}`. `` |
| children | `` `<boink:media>` has no children: write `<boink:media ... />`. `` |

Hover: the subscription elements have no hover of their own (only the handler's write set from
`boink explain`, which `<boink:media>` gets as the others do). No hover was added. No example app:
`examples/scheme_l3/app.roc` stays L3; `tests/boink/media/` is the template form.

| Revert check (each must fail) | Result |
|---|---|
| no kind `media` in `sub_kinds` | 3 error cases fail; `boink gen Media.boink` fails |
| an unknown feature takes the first one | `err_media_feature` fails; golden `Media.roc` differs; 1 expect fails |
| the keywords of `prefers-color-scheme` in the other order | golden differs; 1 expect fails (the L3 compare) |
| the event is the feature, not `media` | golden differs; 2 expects fail |
| LSP: no `boink:media` tag; no `feature` attribute; no `feature` values | the completion unit test fails (each) |

Size: M3 changes boink only, so the gate is on boink's output and on the wasm.

| Gate | Result |
|---|---|
| boink of `HEAD` and of M3: `boink gen` of the 17 templates of `examples/*/` and `tests/boink/*/` (not `media`) | `.roc`, `.roc.map` and exit code `cmp` identical (0 differences) |
| `scripts/media-size.sh` (release wasm, the packages of `8992efc` and of the working tree) | `counter` 64,897 B, `ports` 66,853 B, `time` 74,453 B, `subs` 80,891 B, `todomvc` 92,353 B: identical, 0 `prefers-`; control `scheme` 73,325 B has `prefers-color-scheme` |

The sizes are smaller than in 9.1: both sides use this tree's `platforms/web`, which has C1 (`6e079cb`).

| Gate | Result | Time |
|---|---|---|
| `zig build boink-test` | pass (with `media`, 3 `err_media_*`) | 51 s |
| `zig build boink-lsp-test` | pass (unit tests with the new one; `client.py`: 3 new `messages` cases, worker and in-process) | 81 s |

### 9.4 Results of M4 (desktop session, 2026-11-25)

| Where | What |
|---|---|
| `examples/blitz/todos_l3/todos.roc:39`, `:86-100`, `:132-133` | model field `system_dark : Bool`; `Html.on_scheme` in a scope `system_dark`; the Theme button's label `theme_label`: "Theme: system (light)", "Theme: system (dark)", or "Theme: dark" when the button forces dark |
| `tests/blitz/queue/scheme.scm` | `expect text #theme` after each `scheme light\|dark` step and each click: the label follows the system; forced dark ignores it; back to the system shows the scheme of now |
| `tests/blitz/m2` (`todos`, `ime`), `m3`, `queue` `.expected` and goldens | one `sub media "light"` mount turn at start; a click of Theme is 2 ops (class and label); `todos.rects`, `todos-removed.rects`: the button is 196.6 px wide (the field 243.4 px); pixel goldens `todos-light`, `todos-dark`, `todos-system-dark` with the new label (each image checked by eye) |
| `tests/blitz/a11y/check.py:204-206` | the todos push button is "Theme: system (...)" (the scheme of the session) |
| `tests/lsp/client.py:351-355` | `tests/boink/media/Media.boink` through the server: completion at `feature="` gives `prefers-color-scheme`, `prefers-reduced-motion`; after `<boink:media ` gives `feature`, `on` |

A `Str` field (`system : Str`) made an add and a toggle copy 24 more bytes (`allocs add` 440 B, `allocs toggle` 504 B, over the limits of `tests/blitz/alloc_limits.txt`). A `Bool` field fits in the record's padding: the limits stay as they are.

| Revert check (each must fail) | Result |
|---|---|
| todos without the `Html.on_scheme` line | `queue/scheme` fails: `text of #theme: "Theme: system (light)", expected "Theme: system (dark)"` |
| boink LSP: no completion of the `feature` values (`v.name` compared with `"featurex"`) | `complete: media features` fails (got `[]`) |
| boink LSP: `<boink:media>` attributes only `on` | `complete: media attributes` fails (missing `feature`) |

| Gate (CI step, a clean worktree at 7ca25fb with the M4 files only) | Result | Time |
|---|---|---|
| `blitz-test` | pass (ui 64 of 64; dev keep: todos kept, 190 bytes; allocs within the limits) | 379 s |
| `blitz-window` | pass | 41 s |
| `blitz-a11y` | pass (AT-SPI: counter 5 nodes, todos 10, widgets 70, windows 19) | 17 s |
| `zig build boink-lsp-test` | pass (2 new completion cases, worker and in-process) | n/a |
| `release` (`zig build release`, dry run to `dist/0.0.1/`, gitignored) | pass | 3 s |
| `blitz-windows`, `blitz-dev-window` | pass | 6 s, 41 s |
| `blitz-cross` | pass (4 built) | 488 s |
| `blitz-release-smoke` | pass | 459 s |

## 10. Decisions (were open questions; web/boink session, 2026-11-24)

| # | Question | Decision |
|---|---|---|
| 1 | Kind name | `"media"`. DVUI is a full target again (D8). It keeps `Sub("window", "scheme", ...)` until DV6 of docs/DVUI_PARITY_DESIGN.md moves it to `"media"`, so all frontends use one wire |
| 2 | `Ctx` handler form (`on_scheme_with`) | No, until an app needs it |
| 3 | A value at start with no extra turn (Elm's flags) | No. The mount turn is enough: one path |
| 4 | About 0.3 KB more in `runtime.js` | Accepted. No gate, no per-app trim item |
| 5 | More features (`prefers-contrast`, `forced-colors`, ...) | A helper only for a feature with a desktop source (the portal has `contrast`) |
| 6 | Animation | Left to the app. Built-in animations follow reduced motion in the host. Value animations (A9) may use `on_reduced_motion` in examples; `Motion` does not subscribe by itself |

# Boink animation: design

> Note (0.0.8): `<script module>` in this document is `<script public>` now, and the names that boink reads (`init!` and others) can stand in `<script>`. See [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md).

Status: design, 2026-11-23. Work queue item 6 of `docs/BOINK_WRITES.md`. Steps A0 to A10 are built (section 8). The probes are throwaway, in `.tmp/anim/`.

Read this first (2026-11-26): the animation API for users is in section 10 (animation engines). Since steps E1 to E6 of `docs/ANIMATION_ENGINES.md`, the CSS engine is `html.Anim` (`packages/html/Anim.roc`), and `packages/core/Anim.roc` does not exist. Sections 3 to 8 are the A design and its step log: where they name `packages/core/Anim.roc`, the core schema entries, the spec kinds `fade ...`, `fly ...`, `flip ...` or host code per kind (`runtime.js` `KINDS`, `SLIDE`, `flipSpec`; `motion.rs` `Kind`), that is history. Today every built-in is a `keyframes` spec, and the hosts have no code per kind (both since E4).

Evidence labels: **[source]** read in the named code or doc. **[measured]** run in a probe. **[inferred]** reasoning, not checked. **[docs]** read in a vendor's documentation.

## 0. Summary

- The desktop host passes time 0 to every Blitz `resolve`. So every CSS transition and `@keyframes` animation stays at its first value forever. An element whose style changes while it has a `transition` keeps the window redrawing every frame, and its new style never shows. This is a host bug, not a Blitz gap. With a real clock, Stylo's animations work: transitions, keyframes, interruption and reversal, and the loop goes idle when they end [measured].
- Blitz/Stylo lack `@starting-style`, `prefers-reduced-motion`, transition and animation events, and an equivalent of `getAnimations()`. Each is a missing feature against a spec, so each is patchable under the rule.
- Recommendation: animation is **host-driven, with zero Roc calls per frame**. The engine adds one idea: a removed block with an outro becomes a **leaving block**. It is frozen, and it keeps its handles until the host says its animations ended. The view marks elements with static attributes, so a view without animation costs nothing.
- The main path is Tailwind first. The host sets Headless UI v2's phase attributes (`data-closed`, `data-enter`, `data-leave`, `data-transition`), and the app writes `data-closed:opacity-0` and so on. Svelte's built-ins (`fade`, `fly`, `slide`, `scale`, `blur`) and custom `css(t, u)` functions come second. They compile to keyframes once, when the view is built.
- Value animations (`tweened`, `spring`) live in the model. A frame subscription steps them while it is mounted. For style values, a CSS transition on a style hole is cheaper and is the first advice.

## 1. Findings

### 1.1 Desktop support today

| Feature | State | Evidence |
|---|---|---|
| Stylo's transition and animation engine | Present and wired into Blitz. `resolve(now)` ticks the animation sets, `is_animating()` reports running ones, and removed nodes drop their animations | [source] `blitz-dom/src/stylo/traversal.rs` `resolve_stylist`, `document.rs` `is_animating` |
| The host's clock | `BlitzView::resolve` calls `self.doc.resolve(0.0)` always. Blitz's own shell passes `Instant` time | [source] `platforms/blitz/host/src/blitzview.rs:363`, `blitz-shell/src/window.rs:287-309` |
| Effect of the clock | `transition: opacity 1s` from 0.2 to 1: still 0.2 after 500 and 1,200 ms. `animation: fadein 1s`: still 0 after 1,700 ms | [measured] `.tmp/anim/probe/anim.roc` + `anim.txt` on the headless harness |
| Window loop | `redraw` asks for another frame while `is_animating()`. With time 0 a started animation never ends, so the window redraws at the frame rate for as long as the element lives | [source] `window.rs:456`; [inferred] the endless redraw (not run in a window) |
| With a real clock | Transition 0.2 to 1: 0.6 at 0.5 s, 1 at 1.1 s. Keyframes 0.5 at 0.5 s. Reversed at mid-way: goes back from 1 to 0.6. Re-reversed: from 0.52 toward 1. Infinite animation, then node removed: `is_animating` false. After all ends: `is_animating` false (idle) | [measured] `.tmp/anim/clock/` (blitz-dom alone, the carried patches, `resolve(t)` with chosen `t`) |
| Cost | Tiny document: a resolve while a transition runs takes 11.7 µs, an idle one 0.7 µs. Paint is not measured: Blitz paints the whole scene each frame | [measured] same probe |
| `@starting-style` | Parsed only behind the pref `layout.css.starting-style-at-rules.enabled`, which Blitz does not set. The resolve path (`maybe_resolve_starting_style`) is `cfg(feature = "gecko")`. A new element with `@starting-style { opacity: 0 }` shows at 1 at once | [source] `stylo/matching.rs:347`, `stylesheets/rule_parser.rs:297`; [measured] both probes |
| Entry from `display: none` (`transition-behavior: allow-discrete`) | The property parses for Servo. The entry still jumps (it needs a starting style) | [source] `longhands.toml:2146`; [measured] |
| `prefers-reduced-motion` | Not in Servo's media features. `(reduce)` and `(no-preference)` both evaluate false, so Tailwind's `motion-safe:` and `motion-reduce:` both never apply | [source] `stylo/servo/media_features.rs`; [measured] probe |
| `transitionend`, `animationend` and the other events | Not fired. Servo's script fires them; Blitz has no such code | [source] no use of finished states outside `traversal.rs` |
| `getAnimations()` | No equivalent API | [source] |
| `linear(...)` easing | Supported | [source] `values/specified/easing.rs:43` |
| `inert` | Not implemented in blitz-dom | [source] |

How much is missing: the clock is a host fix of a few lines. The rest is four Blitz/Stylo gaps, each a missing feature (section 7). Nothing needs a change to Blitz's own choices.

### 1.2 The web today

The browser has all of it: CSS transitions and animations, `@starting-style`, `prefers-reduced-motion`, the events, and the Web Animations API (WAAPI). `runtime.js` applies `REMOVE` by removing the node range at once [source] `www/runtime.js:428`. The engine frees a block and emits `remove` in the same step [source] `hostlib/engine/engine.zig:507`.

### 1.3 Svelte and Tailwind practice

- Svelte 5: transitions are local by default (`|global` opts in). The elements of a leaving block stay in the DOM until all its transitions complete. Transitions are bidirectional: an interrupted outro reverses. A `css(t, u)` function is sampled before the start into keyframes for a web animation; `tick` runs every frame and is not recommended [docs]. Intros do not play on the first mount unless `mount(..., { intro: true })` [inferred, from earlier Svelte use].
- Headless UI v2: `data-closed` is present before entering and while leaving, `data-enter` while entering, `data-leave` while leaving, and `data-transition` during both. A parent waits for its children's transitions before it unmounts [docs].
- Radix and `tailwindcss-animate`: `data-state="open|closed"` plus keyframe classes (`animate-in fade-in`); a `Presence` keeps the node until its `animationend` [inferred, from earlier use].
- Tailwind v4: the `starting:` variant is `@starting-style`. `data-*` variants and `motion-safe:`/`motion-reduce:` work on any attribute and media query [inferred].
- Roc packages: roux and rocstache have no animation. roc-ray gives each host cycle a `Time.Cycle` with a simulation clock apart from the monotonic one, and `Input.with_time` to drive it [source, roc-syntax index]. Borrowed here: one host clock, virtual in tests.

## 2. How animation fits the model

| Kind | Who runs it | Roc calls per frame | Engine change |
|---|---|---|---|
| A. State-driven CSS: a class or style hole changes, a `transition-*` class animates it | The host's CSS engine | 0 | None (the desktop needs the clock) |
| B. Enter: a mounted block plays an intro | Host | 0 | Mark the mount as an intro |
| C. Leave: a removed block plays an outro before its nodes go | Host | 0 | Leaving blocks |
| D. FLIP: keyed items slide to their new places | Host (measure, invert, play) | 0 | Mark the reorder |
| E. Values: a number eases or springs and is read by holes or logic | Roc, in the model | 1 handler call, plus the holes that read it | None (a frame subscription) |

A is already the best path for most UI motion. It is pure Tailwind: `class="transition-colors duration-200 {active ? 'bg-primary' : 'bg-muted'}"`.

B, C and D need to know about blocks, so the engine takes part. The engine never waits and never calls Roc for them. It tells the host what happened, and the host runs the CSS.

The block of a removed item cannot keep running its holes. A hole reads the model through the env, and the item is gone. So a leaving block is **frozen**: no hole calls, no handlers, its subscriptions stopped at once. Svelte does the same.

E has two options:

| Option | Cost | Verdict |
|---|---|---|
| E1. The model holds a `Tween` or `Spring` value. A frame subscription calls `step` each frame while mounted | One Roc call and the reading holes per frame (labels keep it small). Pure, testable, works for text, SVG paths and logic | **Recommended** |
| E2. The host interpolates a hole between its old and new value | No Roc calls. Only numbers the host can format; a text hole needs Roc to format | Already exists for style holes as a CSS transition. Not worth a new mechanism |

Performance per frame on the desktop: Stylo restyles only the animating nodes. Layout runs only when the property affects layout (`slide` animates height, so it costs a layout per frame). Paint is the whole scene in Vello each frame for as long as anything animates. It is idle (no resolve, no paint) once nothing runs [source, measured]. On the web, transform and opacity run on the compositor.

## 3. Surface syntax

### 3.1 Options

| Option | For | Against |
|---|---|---|
| S1. Svelte directives only (`transition:fade`) | Familiar to Svelte users | Tailwind users write motion in classes, not in JS parameters |
| S2. Headless UI v1 class lists (`enter="..." enter-from="..."`) | Known pattern | Six attributes per element. v2 replaced it with data attributes |
| S3. **Svelte directive names, with `css` as the Tailwind kind that uses Headless UI v2 phase attributes**, plus the built-ins | One syntax. Tailwind classes do the motion. Built-ins remain for quick use | Two kinds to document |

Recommended: S3. It keeps the template language Svelte-like. The Tailwind path needs no new class vocabulary: Tailwind and Headless UI docs apply as they are.

### 3.2 `.boink`

```html
{#if open}
  <!-- Tailwind first: the host sets data-closed / data-enter / data-leave / data-transition -->
  <div transition:css
       class="transition duration-200 ease-out data-closed:opacity-0 data-closed:scale-95
              data-leave:duration-150 data-leave:ease-in motion-reduce:transition-none">
    ...
  </div>
{/if}

{#if toast}<p in:fly={{ y: 20, duration: 300 }} out:fade>Saved</p>{/if}

{#each todos as todo (todo.id)}
  <li animate:flip={{ duration: 200 }} transition:slide>{todo.title}</li>
{/each}

<div transition:fade|global>...</div>
<div in:custom={spin}>...</div>   <!-- spin : Anim.Custom, from <script> -->
<div in:spin>...</div>            <!-- spin : {} -> Anim, a user function (section 10.4) -->
```

| Directive | Meaning |
|---|---|
| `transition:K` | intro and outro, reversible |
| `in:K`, `out:K` | one side only |
| `\|local` (default), `\|global` | local plays only when the element's own block mounts or goes; global also when a parent's does |
| `animate:flip` | FLIP when the keyed `{#each}` around it reorders. Only on the top element of an item |
| `K` | `css`, `fade`, `fly`, `slide`, `scale`, `blur`, `custom={spec}`, or a user function (`spin`, `Spin.spin`; section 10.4) |
| `{{ ... }}` | a Roc record: `duration`, `delay`, `easing` (a CSS easing string), and the kind's own fields |

A parameter that reads the model is an ordinary attribute hole.

### 3.3 L3 (`Html`) and the core contract

```roc
Html.show(|m| m.open, el("div", [Html.transition(Anim.css), class("transition data-closed:opacity-0")], kids))
el("p", [Html.intro(Anim.fly({ y: 20 })), Html.outro(Anim.fade({}))], [text("Saved")])
el("li", [Html.animate(Anim.flip({})), Html.transition(Anim.slide({}))], ...)
Anim.custom({ duration: 400, css: |t, _u| "transform: scale(${t.to_str()})" })
```

`Html.transition(spec)` is `Attr.Static("data-boink-t", spec)`, and similarly `data-boink-in`, `data-boink-out`, `data-boink-animate`. A spec is a short string. In this design it was `fly y=20 duration=300 easing=cubic-bezier(.2,0,0,1) global`; since E3 and E6 it is `keyframes duration=300 delay=0 easing=... frames=... global` (section 10.3). So:

- There is no new `Attr` variant and no new `Template.Op` field. Each would cost code in every app (docs 7.2 of the signals doc).
- `Anim.custom` samples `css(t, u)` about 30 times when the view is built, and the spec carries the keyframes. There is no Roc call at run time.
- The static render keeps the attributes, so the render law and hydration see the same DOM.
- Tailwind's scanner reads class names from the source text, so classes inside `.boink` and `.roc` strings are generated as usual.

### 3.4 Values

```roc
Model : { bar : Motion.Tween, ... }
# handler: m.bar = m.bar.to(0.8)
# view:   <boink:frame on={|t| bar = bar.step(t)} />   inside {#if bar.moving()}
#         L3: Html.show(|m| m.bar.moving(), Html.on_frame(|t, m| { ..m, bar: m.bar.step(t) }))
```

`Motion.tween({ duration, easing })` and `Motion.spring({ stiffness, damping })` are pure values in core. `step(now_ms)` returns the next value. `moving()` says whether it has settled. The subscription is mounted only while it moves, so the loop is idle otherwise.

## 4. Engine and ops (L1, shared)

### 4.1 Template flags

`compile.zig` sees the static attribute names (and attribute holes with these names). It sets per-template bits: `in`, `out`, `global`, `animate`. A template with no bits takes the same paths as today. The op stream of an app with no animation must stay byte-identical.

### 4.2 Leaving blocks

- `removeBlock(i)` checks `tmpl(i).out` (or, with a `|global` mark, the bit on any child template). With no outro, it does as now. With one, it emits `leave(i)`, stops the block's subscriptions, marks it `leaving`, and moves it from the slot's `kids` to a new `gone` list on the slot. Its handles stay reserved, so they are not reused.
- `leaving` blocks are skipped by refresh, by `runActs` (a late event is dropped, like a stale handle), by the debug check and by `verify`.
- New entry `boink_left(handle)`: the host says the outro ended. The engine emits `remove(i)` and frees the block. The host applies these ops at once; there is no Roc call.
- A parent removed while children are leaving frees them with it. Its own `remove` range covers their nodes.
- Insert anchors do not change. A new mount goes before the slot's anchor, so after the leaving nodes. Keyed moves use live neighbours.

### 4.3 Intros

`mountBlock` from `refreshSlot` or `reconcile` (the block's own condition) emits `intro(i)` after the clone when the template has the `in` bit. A mount from `mountSlot` inside a new parent is not local, so it plays only with `|global`. The first mount and hydration play no intros (Svelte's default).

### 4.4 Revival (interruption)

- `show`: the flag becomes true while its part is in `gone`. The engine moves it back to `kids`, emits `revive(i)`, and refreshes it calling every hole, as a mount does, because it missed writes while frozen.
- `switch`: the key returns to the leaving branch's key.
- Keyed `each`: a new key equals a leaving block's key. The block gets its new index, and the LIS reconcile places it.

The host reverses the CSS: it drops `data-leave`/`data-closed`, sets `data-enter`, and the CSS transition reverses from its current value [measured on the desktop with a clock]. Built-ins restart the opposite keyframes at the current progress.

### 4.5 FLIP

When a reconcile of a slot whose item template has `animate` will insert, remove or move, the engine emits `flip(anchor)` before its first structural op. Pure hole updates emit nothing. The mark of a switch branch, a derive child or an await part counts for the template that holds it (MC4c), so an item whose root is a switch (the rows of a windowed each) flips.

### 4.6 New ops

| Op | Words | Host action |
|---|---|---|
| `INTRO` | first, last | enter phase on the marked elements of the range |
| `LEAVE` | block handle (two words on the web: low, high), first, last | leave phase; when no animation runs there, call `boink_left(handle)` |
| `REVIVE` | first, last | reverse to the enter phase |
| `FLIP` | anchor | record the rects of the marked items before the anchor; after this batch's layout, invert and play |

### 4.7 Sets, labels, culling, checks

- Transitions read nothing, so they add no read set. A spec hole is an ordinary attribute hole with its own set.
- A revived block calls every hole, whatever the write set.
- The frame subscription carries the labels of the motion field, so a frame refreshes only its readers (E2 of the signals doc).
- Lazy each (`Lift.each_lazy`, boink's `lazy`): a row that a range move mounts or unmounts plays no intro, outro or FLIP (MC4, user decision 2026-11-28). A range move is a call of the host's range entry of the slot (`lazyRange`, `rangeMove`: a scroll, a resize, a pin change or the anchor correction): it writes no model field. The engine sets `WINDOW_MOVE` for that refresh, and `introOf`, `removeIn` and `flipFirst` skip their records. A row that a model write inserts or removes inside the range plays as in any each. A row that leaves or comes into the range only through its edge plays nothing (MC4b, the edge-keys rule, below). The rows that a model write keeps mounted slide as in any each (FLIP, MC4c): the row is a plain item of the slot. A row's local intro and outro play when the list creates or removes the item. An author's own show, switch, derive or await in an item keeps the local rule, as in Svelte's `{#each}{#if}`: its part mounts and goes with the item and plays nothing local; `|global` opts in. Unchanged: a row change in a live item, a range move (MC4) and an edge crosser (MC4b) play nothing, the first mount and hydration play no intro, FLIP as above, and `global` keeps its meaning. The engine holds only the rows of the range on every host, DVUI included (its walk draws the rows in view and sizes the rest). FLIP (`animate:flip`) is a CSS behaviour: the web and Blitz play it, and macOS is not required to. The AppKit host plays it on a plain stack of views, but not on the rows of a lazy list: those are NSTableView rows, and AppKit animates a move by itself. On macOS a row of a `list` is an NSTableView row, so it takes the table row kinds, not the layer kinds (MAA2): `in:row_fade` and `out:row_fade` (`.effectFade`), `in:row_slide` and `out:row_slide` (`.slideUp`, `.slideDown`, `.slideLeft`, `.slideRight`; the option `dir` is `Up`, `Down`, `Left` or `Right`, by default `Down` for `in:` and `Up` for `out:`), and `in:row_gap` (`.effectGap`, an insert only: `out:row_gap` and `transition:row_gap` are the boink error REFUSED KIND). AppKit fixes their duration and curve, so they take no options of timing. A row that a model write inserts inside the range is inserted with `insertRows(at:withAnimation:)` and the kind's effect, and a row that goes is removed with `removeRows(at:withAnimation:)` and its effect. Under Reduce Motion a slide or a gap is a fade, unless the kind has `|always`; a fade stays a fade. boink checks the place: a `row_*` kind on an element that is not the row of a `list` (the root element of an `{#each}` item in it) is the error PLACE, and a layer kind (`fade`, `fly`, `slide`, `scale`, `custom`) on such a row is the error ROW KIND, which names the row kind to use (`row_fade`, or `row_slide` for `fly` and `slide`). The web, Blitz and DVUI targets refuse the `row_*` kinds with a message (REFUSED KIND), and macOS refuses the web kinds `crossfade`, `css`, `blur`, `draw` and `fold` with the AppKit alternative. `expect-appkit` counts each effect: `insertFade`, `insertSlideUp`, `insertSlideDown`, `insertSlideLeft`, `insertSlideRight`, `insertGap` and the same six `remove` names. Test `examples/macos/row_effects/specs/row-effects.scm`, revert check `scripts/macos.sh reduce-motion-mutant`. A row that a range move or an edge crossing mounts or unmounts has no intro or outro record (MC4, MC4b), so it does not fade. `animate:flip` on the row of a `list` is the error ROW KIND (the table animates the moves of its rows itself); put it on the root element of an `{#each}` item in a plain stack. Test `examples/macos/fade_rows/specs/fade-rows.scm`, with the Linux test host's revert check `BOINK_LINUX_MUTANT=fallback` (scripts/spec-macos.sh). Tests `hostlib/engine/engine_lazy_test.zig`, `hostlib/engine/engine_anim_test.zig` (EI1: an author's show and switch), `tests/parity/specs/flip_lazy.scm`, `tests/parity/specs/lazy_cross.scm`, `tests/parity/specs/lazy_local.scm`.
- Swap (macOS, MAA3): `transition:swap` on a stack (`<vstack>`, `<hstack>` or `<form>`) plays a content swap as AppKit does, one `CATransition` on the stack's layer, not an outro and an intro. A batch that removes children of the stack and inserts others (an `{#if}`/`{:else}` branch goes and another comes, a `{#match}` case changes, a `{#key}` changes) is a swap: at the batch's end the host adds the transition to the layer, and Core Animation plays it from what was drawn to the new children. `MacAnim.swap({ kind, duration })`: `kind` is `Fade` (the default, `.fade`), `Push(edge)` (`.push`), `MoveIn(edge)` (`.moveIn`) or `Reveal(edge)` (`.reveal`), with `edge` `Left`, `Right`, `Top` or `Bottom`, the edge the new content comes in from (`.fromLeft` and the rest); `duration` is 250 ms by default; the wire is `swap kind=fade|push|movein|reveal [edge=left|right|top|bottom] duration=D [always] [global]`. Under Reduce Motion a push, a move-in or a reveal is a fade, unless `|always`. The stack's own intro and outro play nothing. A batch that only inserts (the first mount) or only removes is no swap. A branch whose element has an outro of its own goes in a later batch (its LEAVE waits), so it is no swap either: the children of a swap stack take no `in:` or `out:`. boink checks the place: `transition:swap` on an element that is not a stack, or on a stack with no child that swaps branches (an `{#if}` with an `{:else}`, a `{#match}` or a `{#key}`; an `{#if}` with no `{:else}` has no other branch and does not count), is the error PLACE, which names the stacks; `in:swap` and `out:swap` are REFUSED KIND (a swap is one transition, `transition:` only). The web, Blitz and DVUI targets refuse `swap` with a message. `expect-appkit` counts each swap by the type it plays, after the Reduce Motion substitution: `transitionFade`, `transitionPush`, `transitionMoveIn`, `transitionReveal`, and the subtype each passes: `transitionFromLeft`, `transitionFromRight`, `transitionFromTop`, `transitionFromBottom`. The subtype's top and bottom are in the layer's space: a layer that is not geometry-flipped (an NSView's backing layer keeps Core Animation's y-up space) takes `.fromBottom` for a swap from the top of the screen and `.fromTop` for one from the bottom. `swapLayerFlipped` counts the swaps whose layer is geometry-flipped (the fact the mapping reads), and `swapViewFlipped` those whose view is flipped (Mac only); the Linux test host counts them from a model of Anim.swift (the containers whose children a batch removed and inserted).
- Disclosure (macOS, MAA4a): `in:disclose`, `out:disclose` or `transition:disclose` on a direct child of a `<vstack>` or `<hstack>` (an `{#if}`, `{#each}` or another block may stand between them) shows and hides the child as AppKit does in a stack: the child's `isHidden` changes in an `NSAnimationContext` group with `allowsImplicitAnimation`, and the stack lays out in the group (`layoutSubtreeIfNeeded`), so the `NSStackView` opens or closes the child's place and the neighbours move. An intro first hides the child at once (the batch laid it out shown) and then shows it in the group; an outro hides it in the group and keeps the node until the group's duration ends, the same LEAVE contract as a layer outro, so a REVIVE in the meantime shows it again from where it is (for the rest of the duration). `MacAnim.disclose({ duration })`, 250 ms by default; the wire is `disclose duration=D [always] [global]`. A stack with a disclosing child is arranged by NSStackView, never placed by frames. Under Reduce Motion a disclosure plays nothing, unless `|always`: the child comes at once, and goes at once (its block is given back after the batch). `slide` is a layer play, paint only: the child's place stays as it is, so `disclose` is the kind for a section that opens and closes. boink checks the place: `disclose` on an element whose parent element is not a `<vstack>` or `<hstack>`, or on a template's top element, is the error PLACE, which names the parent. The web, Blitz and DVUI targets refuse `disclose` with a message (their `slide` changes the layout). `expect-appkit` counts `discloseShow` and `discloseHide`, the animated shows and hides, and `discloseNeighbours`, the disclosures whose layout in the group moved another arranged view of the stack; the Linux test host counts them from a model of Anim.swift (a disclosure of a stack child, and a later element in the stack for a neighbour).
- Spring timing (macOS, MAA4b): `MacAnim.Timing : [Curve(Easing), Spring(Spring)]`, with `Spring := { mass : Dec ?? 1, stiffness : Dec ?? 100, damping : Dec ?? 10 }` (Core Animation's defaults). The two-state kinds take it as their `timing` option, `Curve(...)` by default: `fly`, `slide`, `scale` and `between` (`fade`, `flip`, `keyframes` and `custom` keep `easing`). A spring plays one `CASpringAnimation` per key path, from the closed state to the open one (or back), from rest (`initialVelocity` 0); it lasts the spring's `settlingDuration`, so the option has no duration and the wire has none: `keyframes delay=D easing=spring(mass,stiffness,damping) frames=F`, where `F` is the closed frame (`0%`) and the open one (`100%`) when it is not the own state; other frame times are a `check:` error. The outro keeps the node until the spring settles, as any layer outro does. A FLIP takes no spring (`flip` has no `timing`; a FLIP spec with a spring plays nothing). Reduce Motion is the layer plays' rule: no play unless `|always`. The Linux test host samples the spring from its closed form (under-, critically or overdamped) at the fake clock's time, and takes the settling time as the last millisecond at which the displacement is 0.001 or more from the target; a spec reads the values inside the settling and the end well after it, since the two settling times need not be equal. `expect-appkit springPlay` counts the plays with a spring, on both hosts.

  The host contract (every adapter: web, Blitz, macOS, DVUI) has no new hook and no new word. INTRO, LEAVE and REVIVE name a block, and the host plays the marked elements of that block's own clone (`base`) and the global ones in its range, as before. For a row of a lazy each that block is the item. The host keeps the leave by that handle and, when the outro ends, calls `left` (`boink_left`, `boink_engine_left`) with it; the engine frees the item with its nodes (one REMOVE of the item's range). REVIVE carries the same handle and range as the LEAVE it cancels. A late `left` after a revival gives false, as for any block.

  The edge-keys rule (MC4b). The edge keys are A, the key of the row just above the range, and Z, the key of the row just below it ("none" at an end of the list). The engine keeps A and Z of the last refresh in the lazy state of the slot (`edges`): two keys for each lazy each, O(1) in the range and in the list, and no copy of the model. They come from Roc: the header hole of the lazy each (`Lift.lazy_header`, `Lift.lazy_kept_header` with `keep_if`) gives them with the length, and the engine reads them at each refresh of the slot, only while the rows can animate. At a model write, with A and Z the old edge keys and A' and Z' the new ones:

  | Row | Plays |
  |---|---|
  | A leaver that is Z' or lies after it in the old list, or that is A' or lies before it | nothing (it goes at once) |
  | An enterer that is A or lies before it in the new list, or that is Z or lies after it | nothing (it mounts with no intro; revival still applies) |
  | Any other leaver (a real removal inside the range) | its outro |
  | Any other enterer (a new row) | its intro |
  | Any row at a range move | nothing (MC4); the engine keeps A' and Z' |

  The rule is exact for every single insert, removal and range move, and for batches at one place (k inserts or removals at one place, a prepend). Exact membership of an enterer in the old list needs O(list) state (`.tmp/design/mc4bc.md` 2.2). The known differences from the exact rule:

  | # | Case | Edge rule | Exact rule |
  |---|---|---|---|
  | T1 | A row moved from the range to a far place (not the new edge row), or removed and added again far away | its outro | nothing |
  | T2 | A row moved from a far place (not the old edge row) into the range | its intro | nothing |
  | T3 | A sort or shuffle of a lazy list with animated rows | outros and intros, except at the edges | nothing; kept rows slide |
  | T4 | One update inserts new rows on the far side of the old edge row and also pulls that edge row in | the new row beyond the edge row: no intro | its intro |
  | T5 | One update removes the old edge row and pulls further rows in through that edge | the pulled-in row: its intro | nothing |
  | T6 | One update pushes rows out and removes a row beyond the new edge row | the removed row: no outro | its outro |
  | T7 | One update pushes a row out and inserts a new row just outside that edge | the pushed-out row: its outro | nothing |
- Render law (both check hosts): skip leaving nodes, and ignore the four phase attributes and the host's inline animation style.

## 5. Hosts

### 5.1 One contract

| Step | Host action |
|---|---|
| Enter, `css` | Insert with `data-closed data-enter data-transition`. Flush the style once. Remove `data-closed`. When the element's animations end, remove `data-enter data-transition` |
| Leave, `css` | Set `data-leave data-transition`, flush, set `data-closed`. Make the nodes inert (ignore their events). Wait for the animations under the range to end, then `boink_left` |
| Built-in or custom | Run its keyframes (built from the spec, `both` fill), then the same end detection |
| End detection | "No running or pending animation or transition on the element or its subtree." With `motion-reduce:transition-none` there is none, so the removal is immediate. A guard timer ends a stuck leave (10 s) |
| Reduced motion | The CSS kind follows the app's CSS. Built-ins become instant when the user asks for reduced motion (option, section 9) |

### 5.2 Web (`runtime.js`, shared area)

- Flush: read `getComputedStyle(el).opacity` (forces style), no frame wait.
- End: `Promise.all(el.getAnimations({ subtree: true }).map((a) => a.finished))`.
- Built-ins: `el.animate(keyframes, { duration, delay, easing, fill: 'both' })`. Custom: the sampled keyframes.
- FLIP: `getBoundingClientRect` before and after, then `animate([{ transform: inverse }, { transform: 'none' }])`. A leaving item in a FLIP list gets `position: absolute` at its old place (Svelte's `fix_position`).
- Size: the new ops and the runner are a few KB of JS. The engine part is a gate (A4).

### 5.3 Desktop (Rust host, desktop area)

- Clock: one `Instant` at start. Every `resolve` passes the seconds since then. The harness uses a virtual clock (5.4, 6).
- Loop: as now, redraw while `is_animating()`, then `Wait`. Leaving blocks are checked after each resolve. A frame subscription keeps the loop at the frame rate while mounted.
- Flush: apply the first attributes, `resolve(now)`, apply the second, `resolve(now)`. Stylo then sees a before-change style. One extra resolve per batch, not per element.
- End: the Blitz `getAnimations` patch (7, B3).
- Built-ins and FLIP: no WAAPI in Blitz, so the host writes `@keyframes` rules into one host `<style>` element. It registers them when a template arrives (the `TEMPLATE` op), not mid-animation, because a stylesheet change restyles the document. It then sets an inline `animation:`. FLIP used an inline transform plus a transition (8.6.6); since E2 it is a `keyframes` play with the inline variables `--boink-dx`, `--boink-dy`, `--boink-sx`, `--boink-sy` (`docs/ANIMATION_ENGINES.md` 12.4).
- Reduced motion: the OS setting through the portal (`org.gnome.desktop.interface enable-animations`, next to Q6a's colour scheme in `portal.rs`). macOS and Windows read their own settings later.

### 5.4 The frame clock

One host clock drives Stylo, the keyframes, the frame subscription's `event` (ms), and FLIP. In tests it is virtual and moves only when the script says so. This is roc-ray's simulation clock idea.

## 6. Tests

| Host | Mechanism |
|---|---|
| Desktop harness | Virtual clock, at 0 at start. New `advance MS` moves it, resolves, and runs leave checks and frame subscriptions; `wait MS` also moves it by MS. New `expect animating true\|false` (`is_animating`, leaving blocks, frame subscriptions), `expect leaving N`, `motion reduce\|no-preference`. `expect css` and `expect pixels` at fixed virtual times |
| Web e2e | Playwright `page.clock` for timers and rAF. A check-build hook `__boink.anim.seek(ms)` pauses every `document.getAnimations()` entry and sets its `currentTime`. `__boink.anim.active()` counts running ones. Screenshots at fixed times |
| Engine (Zig) | Ops for leave, left, revive, parent removal during leave; events of a leaving block dropped; handles not reused before `left`; TodoMVC's ops byte-identical |
| Core (`roc test`) | `Motion.step` values at fixed times; `Anim.custom` sampling |
| Idle | After the last animation: `expect animating false`, and on a window run the frame counter stops (`BOINK_LOG_TIMING`) |

Each Blitz patch has a test that fails without it, as for 0028-0034.

## 7. Blitz and Stylo gaps under the patch rule

| # | Gap | Spec | Kind | Patch |
|---|---|---|---|---|
| B1 | `prefers-reduced-motion` absent for Servo | Media Queries 5, `prefers-reduced-motion` | missing feature | Stylo 0002 (the feature and a device field), Blitz (a setter as for the colour scheme) |
| B2 | `@starting-style` off and Gecko-only | CSS Transitions 2, 3.1 starting style | missing feature | Stylo: the pref and the Servo path of `maybe_resolve_starting_style`; Blitz sets the pref |
| B3 | No `getAnimations()` equivalent | Web Animations 1, `Animatable.getAnimations({ subtree })` | missing feature | Blitz: a read-only query over the animation sets |
| B4 | No transition or animation events | CSS Transitions 1 section 6, CSS Animations 1 section 4 | missing feature | Blitz: queue `transitionrun/start/end/cancel`, `animationstart/end/iteration/cancel` on the state changes in `resolve_stylist`. Gives `ontransitionend` handlers. Not needed by the engine path |
| B5 | `inert` | HTML, the `inert` attribute | missing feature | optional; the host ignores leaving nodes' events anyway |
| B6 | `display` entry with `allow-discrete` | CSS Transitions 2 | missing feature | check after B2 |
| - | Time 0 in `resolve` | - | **host bug**, not Blitz | A0 |

## 8. Steps

Owner areas: **shared** (engine, core, boink, web) and **desktop** (Rust host, Blitz patches). A0 to A3 touch no shared file and can start now. A4 onward touch the engine, so they come after W6, as the queue says.

| Step | Layer | Owner | Work | Gate |
|---|---|---|---|---|
| A0 | L1 desktop host | desktop | The clock: `Instant` time in `resolve`; harness virtual clock, `advance`, `expect animating` | The probe as `tests/blitz/queue/anim_clock`: the transition at 0.6 after 500 ms, keyframes at 0.5, `expect animating false` after the end. Fails without the fix (measured: 0.2 stays). A window run: the frame counter stops when idle. **Done** (2026-11-23, desktop queue Q8) |
| A1 | Stylo, Blitz, host | desktop | B1, the portal setting, harness `motion` | Both media queries evaluate right in both modes. Fails without the patch. **Done** (2026-11-23, desktop queue Q8) |
| A2 | Stylo, Blitz | desktop | B2 | A new element with `@starting-style` reads 0.5 at 500 ms; Tailwind v4 `starting:` works. Fails without the patch. **Done** (2026-11-23, desktop queue Q8) |
| A3 | Blitz, host | desktop | B3, then B4 and the event routing | Blitz unit tests; an `ontransitionend` handler test. **Done** (2026-11-23, desktop queue Q8) |
| A3w | Web host, tests | shared (tests/e2e, runtime.js) after a desktop probe | Parity check, asked by the user 2026-11-24: animation is part of the HTML frontend, so the same app must animate the same way in the browser and on the desktop. Port `tests/blitz/queue/anim.roc` (CSS and Tailwind 4 transitions, `@keyframes`, `motion-safe:`/`motion-reduce:`, `starting:`, `::before`, transition plus `animate-*`, the eight transition and animation events reaching app handlers) to the web platform and check it with Playwright at fixed virtual times (`page.clock`, `emulateMedia({ reducedMotion })`, `getAnimations` seek), comparing values and event logs with the desktop expectations. Gaps found (for example `runtime.js` not delegating animation events) go to their owner | The same values and event logs on both hosts, within stated tolerances; each gap fixed or queued. **Done** (2026-11-24, 8.2): 62 of 66 checks the same, no web gap; the 4 differences and an event-order difference are desktop deviations, queued as Q8e and Q8f |
| A4 | L1 engine, compile, web runtime, desktop opdom; L3 | shared, then desktop | Template bits, leaving blocks, `boink_left`, `INTRO`/`LEAVE`, the `css` kind, render law and debug check, `Html.transition/intro/outro`, `Anim.css` | Zig tests of 4.2; TodoMVC ops byte-identical; web release host growth stated and accepted; a dialog test on both hosts: values mid-way, nodes present at 100 ms and gone after 200 ms, `expect animating false` after. **Shared part done** (2026-11-25, 8.3): engine, compile, core `Anim`, `Html`, web host and `runtime.js`; the web half of the dialog test passes; the release host grows by about 1.8 KB per app (accepted by the user, 2026-11-25). **Desktop half done** (2026-11-25, 8.3.4): the adapter's hooks and `boink_engine_left`, the Blitz applier's phases, the end check (Blitz 0052) and the guard, the inert range, the render law; the dialog scripts pass on the desktop with the same values |
| A5 | L1 engine | shared | Revival for `show` and `switch`, then keyed `each` | A toggle at 50 %: one element, its opacity goes back up from about 0.5. **Shared part done** (2026-11-25, 8.4): engine revival for `show`, `switch` and keyed `each` (also the mounts of edit reports), op `REVIVE(14)` and its `runtime.js` phase; `dialog_revive.txt` passes on the web (one element, 0.5 then 0.75 after 50 ms, 1 after 150 ms); the release host grows by 850 B per app. **Desktop half done** (2026-11-25, 8.4.4, `1bd4f2f`): adapter `revive` and `REVIVE(14)`; the Blitz applier drops the leave, removes its inert and leaving marks, and moves its elements to the enter phase; `dialog_revive` passes on the desktop with the web's values |
| A6 | L4 boink, lsp | shared | Now steps D3 (`transition:`, `in:`, `out:`, `\|local`/`\|global` as core schema entries; `boink explain`) and D5 (`animate:`, placement check) of docs/BOINK_SCHEMA.md, after T5 (D1, D2). No directive name in the parser | Goldens; the same ops as the L3 form (BOINK_SCHEMA.md section 7). **D3 done** (2026-11-25, BOINK_SCHEMA.md 12); D5 (`animate:`) open |
| A7 | core `Anim`; both hosts | shared, then desktop | Now step D4 of docs/BOINK_SCHEMA.md: built-ins, `Anim.custom`, reduced motion; Roc and hosts only, no boink change | Pixel goldens at fixed times on both hosts; keyframes registered once per template (a counter); `git diff --stat zig/boink` empty. **Shared part done** (2026-11-25, 8.5): `fade`, `fly`, `slide`, `scale`, `blur` and `.always()` in core, the `anim` arg set entries, the web host (keyframes from the spec, registered once per spec, restart at the current progress on revival, reduced motion instant); `tests/parity/builtin/` passes on the web with style values at fixed times; `git diff zig/boink` empty. **D4b done** (2026-11-25, 8.5.7): `Anim.custom`, the `.boink` modifier `\|always`, `linear()` easings, every spec value percent-encoded; web host and `tests/parity/builtin/` scripts. **Desktop half done** (2026-11-25, 8.5.8): the seven `builtin_*` scripts pass on the desktop with the web's values; Stylo patch 0009 |
| A8 | engine, both hosts | shared, then desktop | `animate:flip`, leaving items fixed in place | Mid-reorder goldens; an each without the mark has identical ops. **Shared part done** (2026-11-25, 8.6): engine hook `flip(anchor)` and op `FLIP(15)`, `runtime.js` (first rects at the op, leaving items out of the flow, a translate to zero after the ops, reduced motion unless `always`), `Anim.flip`, `Anim.animate`, `Html.animate`; `.boink` `animate:` with `place = each_item_root` (D5); `tests/parity/flip/` passes on the web; TodoMVC ops byte-identical; the release host grows by 387 to 390 B per app. **Desktop half**: open, contract 8.6.5 |
| A9 | core `Motion`, L3 `Html.on_frame`, `<boink:frame>`, both hosts | shared, then desktop | Values and the frame subscription | Values at virtual times; hole calls per frame equal the readers; idle when settled. **Shared part done** (2026-11-25, 8.7): core `Motion` (tween, spring; deterministic in `t`), `Html.on_frame` (kind `frame`, the frame time in ms as an `F64`), `<boink:frame>` (a schema entry; its `value` gives `event`), the web host on `requestAnimationFrame`; `tests/parity/frame/` passes on the web with exact values at virtual times, 3 and 2 hole calls per frame (the readers), no frame after the value settled; the `.boink` and L3 ops byte-identical; the 78 release apps and the host byte-identical; `runtime.js` +604 B. **Desktop half**: open, contract 8.7.5 |
| A10 | `packages/ui`, examples | shared | Dialog, menu, select and toast with `Anim.css` and Tailwind; todos with `animate:flip` | Their goldens on both hosts **Done** (2026-11-25): `packages/ui` select, menu, dialog (with backdrop) and new toasts with `Anim.css` and `Ui.css` phase-attribute rules (Tailwind `data-closed:` equivalents, `--ui-in`/`--ui-out` times; reduced motion: no transition); FLIP on the L3 todos (`examples/todomvc_l3`, `examples/blitz/todos_l3/todos.roc`); `tests/parity/ui/` gives the same values on both hosts, plus `todos_flip` (web) and `m3/todos-flip` (desktop); pixel goldens unchanged; release: 77 of 79 identical, todomvc +254 B, widgets +16,999 B. The template TodoMVC has no `animate:flip`: boink dev level 2 rejects a template with static directives (`markup.zig` reads `boink_spec_0` as records only) |

## 8.1 Decisions (2026-11-23)

Taken by the desktop manager session under the user's standing instruction (best long-term behaviour, keep Boink's identity, decide with the design agent's recommendations). The user can still change any of them before its step is built; the syntax (1) is the one most worth a look, since it is part of the template language.

| Question | Decision |
|---|---|
| 1. Main syntax | Svelte's names (`transition:`, `in:`, `out:`, `animate:`, `\|local`/`\|global`) plus `transition:css` as the Tailwind path (Headless UI v2 phase attributes, `data-closed:` etc.) |
| 2. An outro interrupted by a re-show | The leaving block reverses (as Svelte) |
| 3. Intros on first render | Off by default, with an app option |
| 4. Reduced motion for built-ins | Instant by default, with an opt-out per transition |
| 5. Tweened and spring values | Held in the model, stepped by a frame subscription mounted only while a value moves |
| 6. The desktop clock fix | Now, as desktop queue Q8 with A1-A3 after it, ahead of the shared steps |

## 8.2 A3w findings (2026-11-24)

The parity check of step A3w. The committed web test is `tests/e2e/parity.mjs` (headless Chromium 1248, Playwright 1.64); the shared app and scripts are in `tests/parity/anim/` (Q14): `anim_blitz.roc` and `anim_web.roc` (the same app on each host, with a wrapper per animated element that logs all eight event kinds into `#all`), `anim_tw.css` and the six `anim_*.txt`.

### 8.2.1 Method

| Item | Desktop | Web |
|---|---|---|
| App | `tests/parity/anim/anim_blitz.roc` (until Q14: `tests/blitz/queue/anim.roc`) | `tests/parity/anim/anim_web.roc`: the same source. Only the header changes; `roc build --replace-dep ./platforms/blitz/main.roc ./platforms/web/main.roc` also builds it unchanged [measured] |
| Steps and expectations | `tests/parity/anim/anim_*.txt` (`scripts/blitz.sh ui parity/anim/...`) | The same files, read by `tests/e2e/parity.mjs` (the probe `drive.mjs` before) |
| Clock | The harness's virtual clock | A page hook: each animation is paused when it is first seen, then set to `currentTime = vt - start`; past its end it gets `finish()`, so the browser's own end, fill and events apply |
| Reduced motion | `motion reduce` | `page.emulateMedia({ reducedMotion })` |
| Viewport | `size 200 300` | `viewport: 200x300` |
| Events | The app's handlers (`#log`, `#all`) | The same handlers through `runtime.js` |

`page.clock` does not move CSS animations. After `page.clock.runFor(500)` the opacity stays 0; after 600 ms of real time with the clock paused it is 0.62. `performance.now()` reads the fake clock (1000), `document.timeline.currentTime` the real one (647) [measured, `probe.mjs`]. So the seek hook is necessary.

### 8.2.2 Values

| Script | Checks | Same | Differs |
|---|---|---|---|
| `anim_clock` (A0) | 13 | 13 | 0 |
| `anim_motion` (A1) | 6 | 6 | 0 |
| `anim_starting` (A2, Q8b) | 11 | 10 | 1 |
| `anim_events` (A3) | 10 | 8 | 2 |
| `anim_mix` (Q8a, Q8d) | 17 | 16 | 1 |
| `anim_timing` (Q8c) | 9 | 9 | 0 |
| All | 66 | 62 | 4 |

All opacity values (0, 0.15, 0.25, 0.5, 0.6, 1), colours (`rgb(...)` and Tailwind's `oklch(0.527 0.154 150.069)`, `oklch(0.505 0.213 27.518)`), `transform: none`, the scroll offsets (948, 848), `expect animating`, the logs in `#log` and the render law are the same strings on both hosts. No tolerance was necessary.

| Case | Desktop | Chromium | Verdict | Cause |
|---|---|---|---|---|
| `anim_starting` `expect animations #s3 1` (a `::before` transition) | 1 | 0 (1 with `subtree`) | differs | Desktop deviation. Web Animations 1 6.8: without `subtree`, "return the relevant animations for target", and the target is the element, not its pseudo-element. Blitz 0037 `get_animations` takes every set whose node is the element, pseudo-elements too |
| `anim_mix` `expect animations #m3 1` (a `::before` animation) | 1 | 0 (1 with `subtree`) | differs | The same |
| `anim_events` `expect animations #boxes 0 subtree` (after `#a1` ended, `forwards` fill) | 0 | 1 (`finished`) | differs | Desktop deviation. Web Animations 1 4.6.7: an animation is relevant if "its associated effect is current or in effect"; a `forwards` fill is in effect after its end. Blitz 0037 drops finished animations |
| `anim_events` `expect animations #boxes 1 subtree` | 1 | 2 (1 not finished) | differs | The same (`#a1`'s fill and `#t1`) |

### 8.2.3 Events

The eight kinds reach `Html.on` handlers on both hosts. `runtime.js` adds one capture listener on the root per event kind, at the first `ON` op of that kind (`listen`, `platforms/web/www/runtime.js:1451`), so an app without these handlers pays nothing. The capture listener sees an event of a pseudo-element (target: the originating element) and bubbling to more than one handler, as the desktop router does.

| Script | Sequence of (element, kind) in `#all` |
|---|---|
| `anim_clock`, `anim_motion`, `anim_events`, `anim_mix`, `anim_timing` | The same on both hosts, including `transitionstart`, `animationiteration` and `animationcancel` (the removed `animate-bounce`), which have no handler in `anim.roc` |
| `anim_starting` | The same events at the same times, in a different order inside one frame (below) |

| Frame | Desktop | Chromium | CSS Transitions 2 4.1 and Web Animations 1 4.4 step 6 |
|---|---|---|---|
| First show (run, start) | s1, s2, s3 | s3, s1, s2 | s1, s2, s3 (tree order; `::before` after its element) |
| Ends at 1 s | a1, then s1, s2, s3 | s1, s2, s3, then a1 | s1, s2, s3, then a1 (CSS Transitions 2 4.1: CSS Transitions have an earlier composite order than CSS Animations) |
| Second show (run, start) | s3, s2, s1 | s3, s1, s2 | s1, s2, s3 |
| Ends | s3, s2, s1 | s1, s2, s3 | s1, s2, s3 |

Blitz 0037 sorts the events of one resolve by node id, which follows allocation, not tree order, and it puts no transition before an animation. Chromium puts a pseudo-element's transition events before the other elements' events (a Chromium difference from the spec). An app must not depend on the order of simultaneous events of different elements.

The step in which an event shows differs, and this is a test artefact: the desktop harness applies a click's style change at the next `advance`, Chromium at the next frame after the click. The order of the logs is the same.

### 8.2.4 Results

| Item | Result |
|---|---|
| Web platform gaps | None for A0 to A3. Only the event data option changes `runtime.js` (+119 B code) |
| Event data | Both hosts: the property or animation name, then " ::before" or " ::after" when a pseudo-element runs it ("opacity", "fadein ::before"). Web done 2026-11-24 (`runtime.js` onEvent, 0885c66); desktop: Q8g, done 2026-11-24 (the router, `router.rs` `anim_data`). Before, `""` for a `div` on both hosts: a Tailwind `transition` animates many properties, so one change can give several `transitionend` events that a handler could not tell apart |
| Desktop queue | Q8e: Blitz 0037 `get_animations`, spec semantics (no pseudo-elements without `subtree`; finished animations that fill are relevant), and the harness's `expect animations` gains a count of the animations that are not finished. Q8f: Blitz 0037 event order (scheduled time, then transitions before animations, then tree order with pseudo-elements, then transition generation and property name). **Done** (2026-11-24): Blitz 0045 and Stylo 0008 (Q8e: `expect animations` counts the relevant ones, as `getAnimations().length` on the web; the host's own check counts only pending and running ones), Blitz 0046 (Q8f) |
| Effect on A4 to A10 | The web end check `Promise.all(el.getAnimations({ subtree: true }).map((a) => a.finished))` sees pseudo-elements and resolves at once for an ended `forwards` animation. The desktop end check must count the animations that are not finished: after Q8e, `get_animations` also returns finished ones. The web seek hook of section 6 needs no hook in `runtime.js`: a test init script is enough. `page.clock` does not drive CSS, so the hook is necessary. roc-playwright 0.15.1 has no `emulateMedia`, clock, init script or wheel, so the web parity runner uses Node Playwright from `tools/playwright` |
| Permanent test | Web half done (0885c66): `tests/e2e/parity.mjs` + `scripts/parity-web.sh`, CI step `parity-web` after `l3-sets`; the shared scripts are in `tests/parity/anim/` (Q14: one set of `anim_*.txt` for both hosts, the app as `anim_blitz.roc` and `anim_web.roc`; the desktop runs them as `parity/anim/anim_*` in `blitz-test`) |

## 8.3 A4 shared part (2026-11-25)

The engine, compile, core, `Html`, web host and `runtime.js` parts of step A4. The desktop half follows the contract in 8.3.3 (work in 8.3.4).

### 8.3.1 What was built

| Part | Result |
|---|---|
| Template bits (4.1) | `hostlib/engine/compile.zig` `animBits`: `data-boink-t` sets `ANIM_IN` and `ANIM_OUT`, `data-boink-in` `ANIM_IN`, `data-boink-out` `ANIM_OUT`, `data-boink-animate` `ANIM_FLIP` (for A8). A static spec whose last token is `global` also sets `ANIM_GLOBAL_IN`/`ANIM_GLOBAL_OUT` of its side; an attribute hole with these names sets the side bits only. HTML output only (`Template.anim`); a marked element gets a ref |
| Leaving blocks (4.2) | `hostlib/engine/engine.zig`: `removeIn` (all removals from a slot: `show`, `switch`, `reconcile`, edit reports, drop self) makes a block leave when its template has `ANIM_OUT` or a block under it has `ANIM_GLOBAL_OUT`: `H.leave(i)`, then `freeze` (the subtree is not live, its subscriptions stop, optional `H.onLeave` per block), and it moves to the slot's `gone`. `left(handle)` frees it with `REMOVE`. `removeBlock` first removes and frees the leaving blocks under a block (`removeGone`). `LIVE` counts live blocks only, `LEAVING` the frozen ones |
| Intros (4.3) | `mountNew` (the mounts of a refresh) calls `H.intro(i)` after the whole mount when the template has `ANIM_IN` or a block under it `ANIM_GLOBAL_IN`. The first mount, `devSwap` and a mount in a new parent play none |
| Not built | Revival (A5), FLIP (A8), built-ins (A7; a spec of another kind runs as `css`), the lazy-each exception of 4.7 (built in MC4: the range move) |
| Core and L3 | `packages/core/Anim.roc` (`Anim.css`, `text`; since E6 `packages/html/Anim.roc`); `Html.transition`, `Html.intro`, `Html.outro` (static attributes) |
| Web host | Ops `INTRO` (12) and `LEAVE` (13), export `boink_left` (`platforms/web/host/host.zig`, `ops.zig`, `main.roc` exports) |
| `runtime.js` | 5.1 and 5.2 for the `css` kind. The elements that play: the marked ones of the block's own clone (a stamp per clone of a template with marks; the clone of the range's last node) and those whose spec ends in `global`. Leaving nodes are `inert` and `onEvent` drops their events. End: no running or pending animation under the range, infinite ones aside, or the 10 s guard. The render law skips leaving nodes and the four phase attributes |
| Debug check | `verify` walks `kids` only, so a leaving block is not checked; a test fails when a leaving block stays counted live |

### 8.3.2 Gate

| Gate | Result |
|---|---|
| Zig tests of 4.2 | `hostlib/engine/engine_anim_test.zig`, 6 tests, testing allocator (no leak): bits; a leaving block (no `REMOVE`, `LEAVE` with its handle, 1 `UNSUB`, not live, no hole call, debug check quiet, new handles on re-show, `REMOVE` at `left`, a second `left` is a no-op); nested leaves in both orders; a leaving item whose part (no outro) goes; global marks; `devSwap` and `devDeinit` with a leaving block |
| Revert checks, engine | 9 mutants, all fail the tests: no leave, still counted live, kept in kids, no `removeGone`, no intro, no global, no `UNSUB` at leave, no bits (`.tmp/a4/zig-mutants.sh`) |
| TodoMVC ops | Decoded op streams over the 12 steps of `scripts/boink-ops-diff.mjs` (check host): `todomvc` 157 lines and `todomvc` 121 lines, byte-identical to 3bffa81 |
| Release wasm, 78 apps (`-Dboink-release`, `--opt=speed`) | The 38 reference apps byte-identical; the 40 boink apps +1,811 to +1,820 B (counter 75,386 -> 77,198; todomvc 157,932 -> 159,743; widgets 480,379 -> 482,190): the host. With the new host in both builds, the new packages (`Anim`, `Html`) give 78 of 78 byte-identical apps |
| Web release host (`targets/release/wasm32/host.wasm`) | Object 103,554 -> 106,913 B; code 60,400 -> 62,241 B (+1,841): `boink_left` 316, `removeIn` 239, `removeGone` 211, `animBits` 209, `hasAnim` 193 (global only), `freeze` 187, `stopSubs` 154, `mountNew` 125, the rest 207. Check host object 131,782 -> 135,015 B. `runtime.js` 62,917 -> 68,498 B (source) |
| Web dialog test | Draft `.tmp/a4p/dialog/` (for `tests/parity/dialog/`): `dialog_web.roc`, `dialog_desktop.roc`, `dialog_tw.css`, `dialog_open.txt`, `dialog_motion.txt`. Opacity 0, 0.5 at 100 ms, 1 at 250 ms on enter; on leave the nodes are present with 0.5 at 100 ms and gone at 250 ms; `expect animating false` and the render law after; under reduced motion no animation. `scripts/parity-web.sh` runs them (`PARITY_DIALOG_DIR`) |
| Revert checks, web | 4 mutants of `runtime.js` fail the dialog scripts: leave at once, law sees leaving nodes, law sees phase attributes, no `data-closed` at intro (`.tmp/a4/web-mutants.sh`). `Html.transition` with another name fails the `Html` expect |

### 8.3.3 Op encoding and host contract (both hosts)

| Item | Contract |
|---|---|
| `INTRO first last` | Block mounted by a refresh. After the batch: the marked elements of the range (own clone, or spec ending in `global`) get `data-closed data-enter data-transition`, a style flush, no `data-closed`; when their animations end, no `data-enter data-transition` |
| `LEAVE block first last` | `block` is the block handle. The marked elements get `data-leave data-transition` (no `data-enter`), a flush, `data-closed`. The range is inert. When no unfinished animation runs under the range (infinite ones aside; 10 s guard), the host calls the left entry with `block`; the engine then emits `REMOVE first last` |
| Engine hooks (`H`) | `intro(i: u32) void`, `leave(i: u32) void` (both required together: `ANIM = @hasDecl(H, "leave")`), optional `onLeave(i: u32) void` per frozen block. A host without them removes every block at once (DVUI) |
| Engine entry | `E.left(handle: u32) bool`: true when it freed a leaving block (ops to apply); false for a live, stale or inner handle. `E.LEAVING` counts frozen blocks |
| Web ABI | Export `boink_left(handle: u32) u32` (1: ops to apply), in every web flavor |
| Ownership | A marked element always has a node ref. A host finds the elements of the block's own template by its clone (web: a stamp on the nodes of each clone of a template with marks; the clone of `lastNode`) |

### 8.3.4 Desktop half (done 2026-11-25)

| Item | Result |
|---|---|
| Adapter (`platforms/blitz/engine/engine.zig`, `ops.zig`) | `Native.intro` and `leave` emit `INTRO(12) a=first b=last c=base` and `LEAVE(13) a=block b=first c=last d=base` (the base handle of the block's clone: the host finds its own marked elements by it). `onLeave` calls `boink_host_on_free` (the tasks of the frozen block are canceled, the R9 snapshot kept while the block is still live); `onFree` skips a frozen block. Export `boink_engine_left(bh) u32` (a mutating entry, under `IN_ENGINE`) |
| Op reader (`host/src/engine.rs`) | `Op::Intro`, `Op::Leave`, `engine::left` |
| Blitz applier (`host/src/blitzview.rs`) | INTRO and LEAVE set the phase attributes on the playing elements: the refs of the clone at `base` (a clone of a template with ` data-boink-` records its number of refs) and those whose spec says `global`. After the batch (`phases`): a style pass, then `data-closed` off (intro) or on (leave), and a second style pass, which starts the transitions at the animation clock. A leaving range is `inert` (Blitz hit-tests an inert node as with `pointer-events: none`, patch 0050) and gets the router's `LEAVING` mark. `finished_leaves`: no animation under the range that is pending, running or paused, infinite ones aside (`end_time` of Blitz 0052), or 10 s on the animation clock (`GUARD_S`); an intro that ended loses `data-enter data-transition` |
| Host loop | `ui::run_leaves` calls `engine::left` for each finished leave and applies its REMOVE: in the harness after each step (`settle`) and in `until`, in the window after the queued animation events of each turn; the window also wakes at the guard (`ui::next_leave_guard`). With no Blitz document (the M0 driver) `view::flush` ends every leave at once |
| Events | The router gives the events of a chain with the `LEAVING` mark to no handler; the subscriptions still get them (`runtime.js` `onEvent`) |
| Render law | `opdom` and the Blitz canon skip leaving nodes; the Blitz canon skips the four phase attributes |
| `expect animating` | true while a leave waits (`Blitz::is_animating`) |
| Tests | `tests/parity/dialog/dialog_open.txt` and `dialog_motion.txt` on the desktop (`parity/dialog/...` in `scripts/blitz.sh`; the attribute steps are no longer web-only: both hosts give the same values); `tests/blitz/queue/leave.scm` (an infinite animation under a leaving block, the guard of a paused one, a global spec, no handler for the events of a leaving block) and `tests/blitz/m0/leave.txt` (no Blitz: every leave ends at once) |

## 8.4 A5 shared part (2026-11-25)

Revival (4.4) in the engine, the web host and `runtime.js`. The desktop half follows the contract in 8.4.3.

### 8.4.1 What was built

| Part | Result |
|---|---|
| Hook | Optional `H.revive(i: u32) void`. Revival is on when the host has `leave` and `revive` (`REVIVE` in `hostlib/engine/engine.zig`). A host without `revive` mounts a new block as in A4; a host without `leave` (DVUI) is unchanged |
| Where | `mountNew` (all the mounts of a refresh: `show`, `switch`, keyed reconcile, the `insert`/`append`/`prepend` edit reports) first looks in the slot's `gone` list for a block with the same template and key (`takeGone`). A `show` part has key "". A `switch` part now keeps its switch key in its block (only on a host with revival), so a branch comes back only for its own key, also for a `switch` with one template for all keys |
| Revive | The block leaves `gone` and goes to `kids`. `thaw` undoes `freeze` on its subtree (live, counted in `LIVE`, its subscriptions start again with `SUB`); the leaving blocks under it stay leaving. An item gets its new index and a `MOVE` before its new next sibling. Then `refreshBlock` with every hole and slot called (read sets, gates, quiet and shape writes and edit reports are off for it), so only changed values are written. Then `H.revive(i)` with the range after the refresh. The block is marked as mounted in this refresh (no second visit) |
| `left` after a revival | No op, false: the block is live (A4 code, now tested) |
| Web op | `REVIVE(14) first last` (not a DOM op; `ops.zig`, `host.zig`) |
| `runtime.js` | A LEAVE gives its range's nodes one leave record (`__boinkLeaving`, the playing elements, `off`). REVIVE takes the record of the range's last node: `off` (the leave wait ends without `boink_left`; `phases` sets no `data-closed` for a leave that is off), its own nodes not inert and not leaving (a leaving block under it keeps its record), and its elements to the enter phase: no `data-leave`, `data-enter data-transition`, then in `phases`, after the style flush, no `data-closed`. The transitions reverse from the current value; when they end, no `data-enter data-transition` |
| Not built | Desktop half (8.4.3); revival in the edit report path other than its mounts is the same code, but it has no test with sets; built-in kinds (A7) must restart their keyframes at the current progress |

### 8.4.2 Gate

| Gate | Result |
|---|---|
| Zig tests | `hostlib/engine/engine_anim_test.zig`, 9 new tests (15 in all, 73 engine tests), testing allocator, no leak: show revival (same block and handle, 1 `REVIVE` last, no clone, no intro, 1 `SUB`, new text, a third item mounted); the same with sets (the write set has only the flag; the text hole is still called); `switch` back to a leaving branch (revives) and to a new branch (mounts, no revival); a `switch` with one template (only the same key revives); keyed `each` `a b c` to `a c d` to `b d a` (b revives at index 0, `MOVE` before d, new item text, c leaves; d did not take b's node handles); `left` after a revival (false, no op; the block can leave again and go); nested (an item leaving in a leaving part comes back with it, its `REVIVE` before the part's; an item whose outro ended mounts again); `devSwap` with a revived block (one `REMOVE`, one `UNSUB`, no leak); revival by a quiet write (the part's each still reconciles). The A4 tests that showed a part again now call `left` first |
| Revert checks, engine | 13 mutants, all fail tests (`.tmp/a5/zig-mutants.sh`): no revival, no refresh, read set kept, no `revive` op, no resubscribe, kids not thawed, no item move, no new index, template-only match, no switch key at a refresh mount, no switch key at the first mount, not taken out of `gone`, quiet write kept |
| Revert checks, web | `.tmp/a5/web-mutants.sh` on `dialog_revive.txt`: REVIVE ignored (click on the inert part times out), range stays inert (same), `data-leave` kept (FAIL), enter phase not run (9 FAIL), engine without revival (14 FAIL: 2 elements). One survivor: `boink_left` called after a cancelled leave; the engine's `left` returns false for a live block, so nothing shows (both layers guard) |
| TodoMVC ops | Decoded op streams over the 12 steps of `scripts/boink-ops-diff.mjs` (check host, method of A4): `todomvc` 157 lines and `todomvc` 121 lines, byte-identical to 07ed23c |
| Release wasm, 78 apps (`-Dboink-release`) | The 38 reference apps byte-identical; the 40 boink apps +850 B each (counter 77,198 -> 78,048; todomvc 159,743 -> 160,593; widgets 482,190 -> 483,040): the host |
| Web release host (`targets/release/wasm32/host.wasm`) | Object 106,913 -> 108,214 B (+1,301); code section 62,579 -> 63,522 B (+943) |
| Web dialog test | `tests/parity/dialog/dialog_revive.txt`: open, leave, at 100 ms (opacity 0.5) toggle again: `#dlg`, `#tw` and `#box` count 1, opacity 0.5, no `data-leave` or `data-closed`, `data-enter`; 0.75 at +50 ms (CSS Transitions 1 shortens the reversed transition to 100 ms), 1 at +150 ms, no phase attribute, `expect animating false`, the render law; then its own close button works (not inert) with a full outro. No `parity.mjs` change |
| Suites (07ed23c + A5, each capped: 16 GB, 600 s) | `zig build test` (443 node tests, 0 fail; Zig and `roc test` steps pass), `boink-test`, `boink-lsp-test`, `dvui-check`, `e2e-web-1` 26/26, `e2e-web-2` 26/26, `l3-sets` 21/0, `parity-web` (13 scripts, `dialog_revive` among them) pass. `blitz-test` (the host built with the new engine): sched 13 of 14 (the known `search` golden mismatch from C4), ui 64 of 64, sets, edits, allocs and dev pass; the step then reached the 600 s limit of the cap (CI gives it 1800 s), so the parts after dev did not run |

### 8.4.3 Desktop half (contract)

| Item | Contract |
|---|---|
| Adapter (`platforms/blitz/engine/engine.zig`) | Add `pub fn revive(i: u32) void` to `Native`: emit `REVIVE(14) a=first b=last c=base` (as INTRO, with the base handle of the block's clone). Revival is then on. The engine calls `sub` again for the subscriptions of the revived subtree (the tasks that `onLeave` canceled are not started again; a task node is a subscription, so it starts again). No new export: a late `boink_engine_left` gives 0 |
| Op reader (`host/src/engine.rs`) | `Op::Revive { first, last, base }` |
| Blitz applier | At REVIVE: find the range's leave (the playing elements recorded at LEAVE); drop it from the pending leaves, so `finished_leaves` never calls `left` for it; the nodes of that leave lose `inert` and the router's `LEAVING` mark (a leaving block under it keeps its own); on each of its elements remove `data-leave`, set `data-enter` and `data-transition`, and in `phases` (after the first style pass) remove `data-closed`, then the second style pass: the Stylo transition reverses from its current value. The element is then an entering element: when its animations end, remove `data-enter data-transition` |
| Tests | Add `parity/dialog/dialog_revive tests/parity/dialog/dialog_desktop.roc` to `scripts/blitz.sh`; the same values are expected (0.5, 0.75, 1) |

### 8.4.4 Desktop half (done 2026-11-25)

| Item | Result |
|---|---|
| Adapter | `Native.revive` emits `REVIVE(14) a=first b=last c=base`; revival is on; a late `boink_engine_left` gives 0 |
| Applier | The leave is found by the clone's base handle (`Leave::base`) and dropped. Its top nodes lose this block's `LEAVING` mark, and `inert` when no other leave marks them. Its playing elements (`Leave::els`) lose `data-leave`, get `data-enter data-transition`, and go from `fresh_out` to `fresh_in`, so `phases` takes `data-closed` away after the first style pass. No Blitz patch: Stylo reverses the transition with the shortened duration |
| Tests | `parity/dialog/dialog_revive` (attribute steps shared); `queue/revive` (A4 leftover: tasks stop at `onLeave` and do not restart, the task node restarts); `guard_window_check` (A4 leftover: the loop wakes at the 10 s guard, the outro ended at 10,300 ms) |
| Revert checks | 9 mutants, all killed (`docs/gpu/blitz-design.md` §12 A5) |
| Follow-up | `parity/nest/nest_tops`: an item that leaves in a part that leaves and comes back keeps its own leave (fixes in the Blitz applier and the text DOM); a REVIVE can come in the batch of its LEAVE (two task writes in one turn); the text DOM's REVIVE arm is live code. The web host has the nested fault (`docs/gpu/blitz-design.md` §12, A5 follow-up) |
| Web follow-up | `runtime.js` matches the desktop: a node keeps one leave record per leave (`__boinkLeaving` is a list), a REVIVE takes the newest record of the range's last node and removes only that one (a node stays inert while another leave marks it), and a LEAVE does not play an element that is already under a leave's mark. A LEAVE and its REVIVE in one batch: no `boink_left`, no inert node (no change necessary). Test: `nest_tops.txt` (the 5 cases of `parity/nest/nest_tops`, same values; `parity.mjs` step `wait N` as on the desktop), 14 FAIL before, pass after; 3 mutants killed. `runtime.js` 69,846 -> 70,709 B (+863) |

## 8.5 D4/A7 shared part (2026-11-25)

Built-in kinds, reduced motion and the web host (step A7 = D4 of docs/BOINK_SCHEMA.md). Only Roc, the core schema and `runtime.js` changed; `git diff zig/boink` is empty. The desktop half follows the contract in 8.5.5. `Anim.custom` is not built: its wire format is an open question (8.5.6).

### 8.5.1 What was built

| Part | Result |
|---|---|
| Kinds (`packages/core/Anim.roc`; since E6 `packages/html/Anim.roc`, on `between`) | `fade`, `fly`, `slide`, `scale`, `blur` (the set of 3.2). Each is a function of a nominal options record whose fields all have a default (`Fade := { duration : U64 ?? 400, ... }`), so `fade({})`, `fade({ duration: 200 })` and the `.boink` forms `in:fade` and `in:fade={{ duration: 200 }}` work |
| `always` | `Anim.always : Anim -> Anim`: the built-in also plays under reduced motion (decision 4 of 8.1). The token `always` goes before `global` (the engine reads `global` as the last token). No effect on `css` |
| Core schema (`packages/core/boink.zon`) | the five kinds are new entries of the `anim` arg set (completion and hover). No new directive, modifier or form |
| Web host (`platforms/web/www/runtime.js`) | the kind dispatch, the keyframes, the registration once per spec, the restart at the current progress, reduced motion (8.5.3). A kind the runtime does not know plays as `css`, as before |
| Test runner (`tests/e2e/parity.mjs`) | step `expect keyframes N` (`app.keyframes()`) |
| Tests | `tests/parity/builtin/` (`builtin_web.roc`, `builtin_desktop.roc` draft, 4 scripts) in `scripts/parity-web.sh` (`PARITY_BUILTIN_DIR`); `tests/boink/check_map_builtin` (a wrong field type of `fly` at its `.boink` column) |

### 8.5.2 Kinds and their spec

History: these kind specs were replaced by `keyframes` specs at E3 and E6, and the hosts lost their per-kind code at E4 (`docs/ANIMATION_ENGINES.md` 13, 17, 18); the current texts are in section 10.2. Every field has a default; the spec has every field, in this order, so a host needs no default table. Lengths are px, times ms. The easing is a CSS easing with its spaces removed (since D4b, 8.5.7: only the spaces next to `,`, `(` and `)`; every value is percent-encoded, so `linear(0, 0.25 50%, 1)` is `linear(0,0.25%2050%25,1)`).

| Kind | Fields (default) | Closed state (the intro starts here, the outro ends here) | Spec of `kind({})` |
|---|---|---|---|
| `fade` | `duration` (400), `delay` (0), `easing` (`linear`) | `opacity: 0` | `fade duration=400 delay=0 easing=linear` |
| `fly` | common (easing `cubic-bezier(0.33, 1, 0.68, 1)`), `x` (0), `y` (0), `opacity` (0) | `transform: translate(Xpx, Ypx); opacity: O` | `fly duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) x=0 y=0 opacity=0` |
| `slide` | common (cubic out), `axis` (`Y`; or `X`) | size 0 on the axis: `height` (or `width`), its two paddings, margins and border widths `0px`; `overflow: hidden` | `slide duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) axis=y` |
| `scale` | common (cubic out), `start` (0), `opacity` (0) | `transform: scale(S); opacity: O` | `scale duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) start=0 opacity=0` |
| `blur` | common (easing `cubic-bezier(0.65, 0, 0.35, 1)`), `amount` (5), `opacity` (0) | `filter: blur(Apx); opacity: O` | `blur duration=400 delay=0 easing=cubic-bezier(0.65,0,0.35,1) amount=5 opacity=0` |

Spec grammar: `kind (name=value)* [always] [global]`, one space between tokens. A number is Roc's `Dec.to_str` without a trailing `.0` (`20`, `0.5`, `-12.5`). The defaults are Svelte's (`svelte/transition`), with its easings as CSS `cubic-bezier` (cubic out, cubic in-out).

| Point | Svelte | Here | Why |
|---|---|---|---|
| Open state | the element's computed opacity and transform, read when it plays | the element's own style: the other end of the keyframes is implicit (WAAPI) or the underlying value (`@keyframes` with one end) | no measure except for `slide`; the same on both hosts. A `fly` from opacity 0 to an element with `opacity: 0.5` ends at 0.5 in both |
| Easing | a JS function applied to `t` | a CSS easing of the effect (two keyframes, so per-keyframe and per-effect easing are the same) | the desktop has no JS; `@keyframes` takes `animation-timing-function` |
| `fly` units | number or string | number (px) | the spec has no unit token |

### 8.5.3 Web host

History: the kind dispatch and the closed states per kind below were removed at E4 (`docs/ANIMATION_ENGINES.md` 17.2, 18.2). Registration, play, end, restart and reduced motion stay as written.

| Item | Result |
|---|---|
| Dispatch | `spec(text)`: the first token is the kind. `fade`, `fly`, `slide`, `scale`, `blur`: a motion. Any other kind: the `css` path of 8.3 (phase attributes) |
| Registration | a spec text is parsed once, into `specs` (a `Map`): at the TEMPLATE op that carries it (each ` data-boink-t\|in\|out="..."` of the template's HTML), or at its first play (a spec from an attribute hole). `registered` counts the parses; `app.keyframes()` gives it |
| Play | INTRO, LEAVE and REVIVE put the built-in elements in `motions`; `phases` starts them after the ops: `el.animate(frames, { duration, delay, easing, fill: 'both' })`. Intro: `[closed (offset 0), open (offset 1)]`, outro: `[open, closed]`, where `open` is empty (implicit keyframe) except for `slide` (the measured size, paddings, margins and borders, and `overflow: hidden`). A built-in element gets no phase attribute |
| End | the outro: the leave's end check of 8.3 (the motion is an animation under the range). The intro: when it finished, the motion is cancelled, so no fill stays |
| Restart at the current progress | when an element has a running motion of the other side (a REVIVE during the outro, a LEAVE during the intro), that motion's progress `p` (0 to 1 of its active time) is read, it is cancelled, and the new one starts with `delay = -(1 - p) * duration`. So a fade at opacity 0.5 comes back from 0.5 (linear easing gives the same value; another easing gives the same progress) |
| REVIVE spec | the element's intro spec (`data-boink-in`, else `data-boink-t`), else its outro spec played back |
| Kinds mixed | a `css` phase that takes over from a motion cancels the motion; a motion that takes over removes the four phase attributes |
| Reduced motion | at play time, `matchMedia('(prefers-reduced-motion: reduce)')`: no motion unless the spec has `always`. An intro shows the open state at once; an outro ends at once (no animation under the range, so `boink_left` comes in the same turn) |
| Size | `runtime.js` 70,709 -> 75,791 B (source, +5,082) |

### 8.5.4 Gate

| Gate | Result |
|---|---|
| Roc expects (`packages/core/Anim.roc`) | 14 new: each kind with `{}` and with fields, the easing without spaces, `always` before `global` and once, no effect on `css`. `roc test packages/core/main.roc`: 66 passed |
| `roc check` at the `.boink` line | `tests/boink/check_map_builtin` (new golden): `in:fade={{ duration: 200 }}` and `out:slide` pass; `in:fly={{ y: "up" }}` is `type mismatch` at `Sheet.boink:15:19` (the value), two times (the view and the op list, as 12.3). With the `Anim.roc` of 424133b the report differs (`does not exist`) |
| No boink change | `git diff --stat zig/boink` in the D4 worktree (424133b + D4): empty. `boink gen` of the twin template with the boink of 424133b and with the main tree's: identical output, with `Anim.intro(Anim.fade({ duration: 200 }))`, `Anim.outro(Anim.slide({}))` |
| Directive ops equal the L3 ops | `.tmp/d4/twin/` (boink: `in:fade={{ duration: 200 }} out:slide`, `transition:scale\|global={{...}}`, `in:blur={{...}} out:fly\|global={{...}}`, `transition:fade`; and its L3 twin), decoded op streams over 3 toggles (the D3 method): 12 lines each, byte-identical (TEMPLATE with the specs, CLONE, INTRO, LEAVE, REVIVE) |
| Web values at fixed times (`tests/parity/builtin/`, `parity.mjs` style values) | `builtin_motion` (52 steps), `builtin_revive` (40), `builtin_reduce` (28), `builtin_once` (17): all pass. Mid-way values listed in 8.5.5 |
| Keyframes registered once | `builtin_once`: `expect keyframes 9` after the first plays and after 4 more toggles (one with an interrupted intro) |
| Release wasm, 78 apps (`-Dboink-release`, worktrees at 424133b with and without D4) | 77 byte-identical. `parts` (no `Anim`): the same size (136,324 B), 8 bytes differ: two index pairs in another order, the effect of a changed `Anim.roc` that 12.3 found for D3 |
| `runtime.js` (source) | 70,709 -> 75,791 B (+5,082) |
| Suites (D4 worktree, each capped: 16 GB, 600 s) | `scripts/roc-test.sh` on `packages/core/main.roc` (66 passed), `zig build test` (Zig and node tests 0 fail, `roc test` steps pass), `boink-test` (77 PASS, `check_map_builtin` among them), `e2e-templates` 19/0, `e2e-web-1` 26/26, `e2e-web-2` 26/26, `l3-sets` 21/0, `parity-web` (19 scripts, the 4 `builtin_*` among them): pass. `boink-lsp-test`: fails at one `lsp_analyze.zig` unit test (8.5.6); `tests/lsp/run.sh` alone with the `client.py` of 424133b: pass; with the `client.py` of 68475e4 (its D3 checks): one check fails in both server modes, the exact list after `in:` (8.5.6) |

Mutants (`.tmp/d4/mutants.py`, in a worktree; each test run has a time limit: 150 s for a parity run, 300 s for `roc test`). All 13 fail a test:

| Mutant | Killed by |
|---|---|
| `fade`: delay written as the duration | 5 Roc expects |
| `fly`: `x` and `y` swapped | 1 Roc expect |
| `slide`: `X` written as `y` | 1 Roc expect |
| `scale`: `start` written as `opacity` | 1 Roc expect |
| `blur`: default `amount` 4 | 1 Roc expect |
| `always` appended after `global` | 1 Roc expect |
| host: every kind plays as `css` (dispatch) | motion 24, revive 15, reduce 3, once 2 checks fail |
| host: reduced motion ignored | reduce: 9 |
| host: no cache of a spec (registration at each play) | once: 2 |
| host: revival starts at 0, not at the current progress | revive: 20 |
| host: `fly` keyframes with `x` and `y` swapped | motion 3, revive 2 |
| host: `slide` open size not measured | motion 2, revive 2 |
| host: the intro's fill kept after its end | motion 3, revive 1 |

### 8.5.5 Desktop half (contract)

The same app and scripts must pass on the desktop: `tests/parity/builtin/builtin_desktop.roc` (only the platform line differs from `builtin_web.roc`) with `builtin_motion.txt`, `builtin_revive.txt`, `builtin_reduce.txt`, `builtin_once.txt`. No engine, op or ABI change: INTRO, LEAVE and REVIVE stay as in 8.3.3 and 8.4.3.

| Item | Contract |
|---|---|
| Kind | the first token of the spec (`data-boink-in`/`-out`, else `data-boink-t`). `fade`, `fly`, `slide`, `scale`, `blur`: built-in. Any other: the `css` phases of 8.3.4 (unchanged) |
| Spec | 8.5.2: `kind name=value ... [always] [global]`. Fields: `duration`, `delay` (ms), `easing` (a CSS easing, no spaces), then the kind's fields. Every field is present |
| Registration | at the TEMPLATE op: for each spec of a built-in kind in the template's HTML (not yet registered), write its `@keyframes` rules into the host `<style>` element (5.3): one for the intro (`from` = the closed state of 8.5.2) and one for the outro (`to` = the closed state). The other end is absent, so Stylo uses the element's own value. Key the rules by the spec text, so a spec is registered once for all templates; a spec that arrives only at play (an attribute hole) is registered then, once. A counter of registrations gives the harness step `expect keyframes N` (the web counts the same: one per distinct spec text of a built-in kind) |
| `slide` | the open size is measured when it plays (after layout): set the measured values as custom properties on the element (for example `--boink-size`, `--boink-p1`, `--boink-p2`, `--boink-m1`, `--boink-m2`, `--boink-b1`, `--boink-b2`), and the registered rule uses `var(...)` at the open end and `0px` at the closed end, with `overflow: hidden` at both ends; `axis=y`: `height`, `padding-top/bottom`, `margin-top/bottom`, `border-top/bottom-width`; `axis=x`: the `width` and left/right ones. If Stylo does not take `var()` in keyframes, write one rule per measured size (and count only the spec registration) |
| Play | after the batch (`phases`), on each playing element: inline `animation: <rule> <duration>ms <easing> <delay>ms 1 both`. No phase attributes for a built-in element. A css phase that takes over from a built-in removes the inline animation; a built-in that takes over removes the four phase attributes |
| End | outro: the leave's end check (8.3.4: no unfinished animation under the range). Intro: when its animation ended, remove the inline `animation`, so no fill stays |
| Restart | an element whose built-in of the other side runs (REVIVE during an outro, LEAVE during an intro): read its progress `p` = elapsed active time / duration (0 to 1), remove it, and start the new one with `animation-delay: -(1 - p) * duration` ms (no spec delay) |
| REVIVE spec | the intro spec of the element, else its outro spec (the outro's rule played as an intro: `from` = its closed state) |
| Reduced motion | the OS setting (and harness `motion reduce`): no built-in animation unless the spec has the token `always`. Then an intro shows at once and an outro ends at once |
| Harness | new step `expect keyframes N` |
| D4b additions | 8.5.7.3: decode every value; the kind `custom` (`frames=`); `linear()` easings; the scripts `builtin_custom`, `builtin_custom_revive`, `builtin_always` |
| Values to match | `builtin_motion`: at 100 ms of 200 ms linear: opacity `0.5`, `matrix(1, 0, 0, 1, 0, 10)` (fly y=20), height `10px` (slide), `matrix(0.75, 0, 0, 0.75, 0, 0)` (scale start 0.5), `blur(5px)`; `builtin_revive`: 0.5, 0.75, 1 at +0, +50, +100 ms after a revival at 100 ms of the outro; `builtin_reduce`; `builtin_once`: `expect keyframes 9` |

### 8.5.6 Not built, and open questions

| Item | State |
|---|---|
| `Anim.custom` (3.3: `css(t, u)` sampled about 30 times, "the spec carries the keyframes") | **done in D4b** (8.5.7) with option (a): one token `frames=` with the keyframes percent-encoded, the same rule for every value (decided for D4b; the user can still change it) |
| A value with a space | **done in D4b** (8.5.7): `linear()` with percentage stops works for every kind |
| `\|always` modifier in `.boink` | **done in D4b** (8.5.7): one `mods` entry per directive; `tests/boink/err_directive_mod/messages.txt` made again. The language server's list after `in:css\|` is now `in:css\|local`, `in:css\|global`, `in:css\|always` (8.5.7.5) |
| Language server tests (the new arg-set entries) | the exact lists in `zig/boink/src/lsp_analyze.zig`, `zig/boink/src/gen.zig` and `tests/lsp/client.py` that change with D4b: 8.5.7.5 |
| Desktop half | 8.5.5 and 8.5.7.3; done in 8.5.8 |

## 8.5.7 D4b (2026-11-25)

The two items that D4 left: the `.boink` modifier `|always` and `Anim.custom`, with `linear()` easings. Only Roc, the core schema, `runtime.js` and tests changed; `git diff zig/boink` is empty.

### 8.5.7.1 What was built

| Part | Result |
|---|---|
| `\|always` (`packages/core/boink.zon`) | one entry `.{ .name = "always", .method = "always" }` in the `mods` of `transition`, `in` and `out`. `in:fade\|always` lowers to `Anim.intro(Anim.fade({}).always())` |
| Order of `\|always` and `\|global` | gen applies the methods in source order (`zig/boink/src/gen.zig` `staticCall`), so `\|global\|always` gives `.global().always()`. `Anim.always` already puts `always` before a last `global`, and `Anim.global` adds `global` last, so both orders give `... always global` (Roc expects). No gen change |
| `Anim.custom` (`packages/core/Anim.roc`; since E6 `packages/html/Anim.roc`, the same text) | `custom : Custom -> Anim`, `Custom := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", css : (Dec, Dec -> Str) }`: the form of 3.3. `css(t, u)` gives the style at `t` (0 closed, 1 open; `u = 1 - t`). It is called 26 times when the view is built (`t` = 0, 0.04, ... 1; exact decimals), and the spec carries the result |
| Encoding (`Anim.encode`, `Anim.decode`) | every value of a spec: each ASCII byte other than a letter, a digit and `-_.,()#/:;!{}*+` becomes `%XX` (upper-case hex). So a space is `%20`, `%` is `%25`, `"` `<` `&` `>` `'` `=` and control bytes are encoded too (the spec is an HTML attribute; the runtime reads it from the template's HTML text). Bytes 128 and up stay. Numbers, names and the D4 easings do not change |
| Easing | `tight`: the spaces next to `,`, `(` and `)` go (as before for `cubic-bezier` and `steps`); then the value is encoded. `linear(0, 0.25 50%, 1)` is `easing=linear(0,0.25%2050%25,1)` |
| `.boink` kind `custom` | a new entry of the `anim` arg set. The template form makes sense: `in:custom={spin}` with `spin : Anim.Custom` in the `<script>`, or the options in place: `out:custom\|always={{ duration: 200, css: \|t, u\| "opacity: ${t.to_str()}" }}`. A script constant needs the annotation `Anim.Custom`: Roc fills the defaults of a nominal record only at a literal (without it, `roc check` says the record lacks `delay` and `easing`) |
| Web host (`runtime.js`) | `spec()` decodes every value (`decodeURIComponent`; the raw text if it is not valid). `KINDS.custom` parses the `frames` body into WAAPI keyframes (`offset` = the percentage / 100; a property name with a hyphen in camel case, `--name` as it is). `motion()`: the intro plays the frames as they are, the outro plays them back (`offset` 1 - o, reversed). Registration once per spec, the restart at the current progress, reduced motion and `always` are those of 8.5.3, unchanged |
| Tests | Roc expects in `Anim.roc` (14 new); golden `tests/boink/anim_always` (gen, explain, `roc check`, `roc test`: the static ops equal the L3 twin); `tests/boink/err_directive_mod/messages.txt` made again; `tests/parity/builtin/`: the part `#box3` (`#toggle3`) in `builtin_web.roc` and the draft `builtin_desktop.roc`, and the scripts `builtin_custom`, `builtin_custom_revive`, `builtin_always` |

### 8.5.7.2 Spec

Grammar (8.5.2, unchanged): `kind (name=value)* [always] [global]`. Every value is encoded (8.5.7.1), so a value has no space and the last tokens stay `always` and `global`.

| Kind | Fields | Spec of the example |
|---|---|---|
| `custom` | `duration` (400), `delay` (0), `easing` (`linear`), `frames` | `custom({ css: \|t, _u\| "opacity: ${t.to_str()}" })`: `custom duration=400 delay=0 easing=linear frames=0%25{opacity:%200.0}4%25{opacity:%200.04}...100%25{opacity:%201.0}` |

`frames`, decoded, is a `@keyframes` body: `P%{style}` for P = 0, 4, ... 100, where `style` is `css(P / 100, 1 - P / 100)`. It is in the intro's order (0 % is the closed state). The easing is the effect's easing, as for the built-ins; with Svelte's `t = easing(p)` the values are the same (to the 26-frame sampling).

### 8.5.7.3 Desktop contract additions

| Item | Contract |
|---|---|
| Values | decode every value of a spec (`%XX`, upper or lower case hex, is the byte XX). For the D4 specs this changes nothing, except a `linear()` easing |
| Easing | after decoding, a CSS easing that can be `linear(...)` with percentage stops (`linear(0, 0.25 50%, 1)`). If Stylo does not take `linear()`, the desktop reports it as a gap (the web takes it) |
| Kind `custom` | a built-in kind (8.5.5 rules: no phase attributes, end, restart, reduced motion, `always`, the counter). Registration: the decoded `frames` is the body of the intro's `@keyframes` rule as it is; the outro's rule has each `P%` as `(100 - P)%` (the same styles), so the easing still runs forward in time. Do not use `animation-direction: reverse` for it: that reverses the easing too |
| REVIVE spec | as 8.5.5: the intro spec, else the outro's frames played as an intro (the intro rule) |
| Values to match | `builtin_custom`: `#cust` at 100 ms of 200 ms: opacity `0.5`, `matrix(1, 0, 0, 1, 20, 0)`, `margin-left` `4px`; `#lin` (`linear(0, 0.25 50%, 1)`): `0.25` at 100 ms, `0.625` at 150 ms; outro at 50 ms: `#cust` 0.75, `#lin` 0.875; `expect keyframes 3`. `builtin_custom_revive`: 0.5, 0.75, 1 at +0, +50, +100 ms after a revival at 100 ms of the outro; 0.25 then 0.125 for an outro from 50 ms of the intro. `builtin_always`: under `motion reduce`, `#cust` and `#lin` are instant, `#glob` (`... always global`) plays |

### 8.5.7.4 Gate

| Gate | Result |
|---|---|
| Roc expects (`packages/core/Anim.roc`) | 15 new: the encoding (`: ; % space ( ) ,`, `" < & > ' =`, a tab, bytes over 127, lower-case hex), the round trip, a `linear()` easing, `tight` of a `cubic-bezier` with spaces, `always` and `global` in both orders, `custom` (first and last frames, 26 frames, delay and easing, `always global`). `roc test packages/core/main.roc`: 81 passed |
| boink | new golden `tests/boink/anim_always` (gen, explain, `roc check`, `roc test`: 3 expects); `err_directive_mod/messages.txt` made again. `scripts/boink-test.sh`: 83 PASS, 0 FAIL. `git diff zig/boink`: empty |
| Web values at fixed times | `builtin_custom` (43 steps), `builtin_custom_revive` (30), `builtin_always` (24): pass; the 4 scripts of D4 pass with the new part in the app (`expect keyframes 9` holds: the part `#box3` registers its 3 specs only when it first shows) |
| Release wasm, 78 apps (`-Dboink-release`, worktrees at 716019b with and without D4b) | 77 byte-identical. `parts` (no `Anim`): the same size (136,324 B), 8 bytes differ: the index-pair reorder that D3 and D4 found after a change of `Anim.roc` |
| `runtime.js` (source) | 75,791 -> 76,792 B (+1,001) |
| Suites (each capped: 16 GB, 600 s) | `scripts/roc-test.sh` (81 passed), `zig build test` (pass), `e2e-templates` 19/0, `e2e-web-1` 26/26, `e2e-web-2` 26/26, `l3-sets` 21/0, `parity-web` (22 scripts, 7 `builtin_*`): pass. `zig build boink-test` and `boink-lsp-test` stop at a Zig unit test with the modifier list (8.5.7.5); the goldens alone (`scripts/boink-test.sh`) pass, and `tests/lsp/run.sh` alone has 2 failures, both exact lists (8.5.7.5) |

Mutants (`.tmp/d4bb/mutants.py`, `.tmp/d4bb/mut.sh`, in the worktree; each run has a time limit: 300 s for `roc test`, 200 s for a parity run, 120 s for a boink build). All 11 fail a test:

| Mutant | Killed by |
|---|---|
| encode: a space kept | 5 Roc expects; parity `builtin_custom` 19, `builtin_custom_revive` 8 |
| encode: a `%` kept | 8 Roc expects; parity 24 and 14 |
| `always` after `global` (`Anim.always`) | 2 Roc expects (the host reads both orders, so the parity scripts do not see it) |
| easing: every space removed (the D4 rule) | 1 Roc expect; parity 15 and 14 |
| `custom`: `u` given as `t` | 1 Roc expect; parity 8 and 1 |
| host: no decoding | parity 19 and 8 |
| host: no `custom` kind (it plays as `css`) | parity 17 and 8 |
| host: the outro plays the frames in the intro's order | parity 6 and 2 |
| host: a hyphenated property name not in camel case | parity `builtin_custom` 5 (`margin-left`) |
| host: a `linear()` easing played as `linear` | parity `builtin_custom` 4 |
| schema: `\|always` with no method | golden `anim_always` (`Sheet.roc` differs) |

### 8.5.7.5 Language server lists

`packages/core/boink.zon` changes two lists that tests owned by another session check exactly. No change to them in D4b.

| Place | Want (today) | Got (D4b) |
|---|---|---|
| `tests/lsp/client.py` "complete: the modifiers after in:css\|" | `in:css\|local`, `in:css\|global` | `in:css\|local`, `in:css\|global`, `in:css\|always` |
| `tests/lsp/client.py` "complete: the kinds after in:" | `in:css`, `in:fade`, `in:fly`, `in:slide`, `in:scale`, `in:blur` | the same, then `in:custom` |
| `zig/boink/src/lsp_analyze.zig` "static directives (D3)" | `expectEqual(2, mods.len)` after `in:css\|` | 3 (`mods[0]`, `mods[1]` unchanged) |
| `zig/boink/src/gen.zig` "static directives (D3): the errors, at their places" | the message starts with "Unknown modifier `\|glbal`: the modifiers of `in:` are `\|local` and `\|global`." | "... are `\|local`, `\|global` and `\|always`." |

All other `client.py` checks pass in both server modes (151 PASS lines).

## 8.5.8 D4 and D4b desktop half (done 2026-11-25)

The contracts of 8.5.5 and 8.5.7.3, with no engine, op or ABI change. Details, the revert
checks and the gates: `docs/gpu/blitz-design.md` 12, "D4: built-in kinds".

| Item | Result |
|---|---|
| Spec | `platforms/blitz/host/src/motion.rs` `Spec::parse`: every value decoded (`%XX`, either case; the raw text if not UTF-8); a missing or bad number gets Svelte's default |
| Registration | at the TEMPLATE op, else at the first play; once per spec text. Two rules per spec (`boink-kN-in`, `boink-kN-out`) in one host `<style>` in each window document's `<head>`; harness `expect keyframes N` |
| `slide` | the measured open values as custom properties; Stylo takes `var()` in keyframes, so one rule per spec is enough |
| `custom` | the decoded `frames` body is the intro rule; the outro rule has each `P%` at `(100 - P)%`. A body with a brace in a style gives an empty rule |
| `linear()` easing | Stylo takes it (`#lin`: 0.25 at 100 ms, 0.625 at 150 ms). No gap |
| Play, restart, end, reduced motion | as 8.5.5: inline `animation` after the batch's first style pass; `delay = -(1 - p) * duration` from the host clock; an intro loses its inline animation at its end; under reduced motion no animation unless `always` |
| Stylo patch 0009 | Stylo kept a `<time>` as f32 seconds (`200ms` = 0.2000000029 s), so a transition or animation still ran at its end time, and the scripts' checks at exact end times failed (`builtin_reduce`; the leave of `#def` in `builtin_motion`). The times are now read at the value the style gave. Patch rule: a bug against the spec |
| Tests | the seven `tests/parity/builtin/builtin_*` scripts on the desktop with the web's values (`scripts/blitz.sh ui`); unit tests of the parser, the decoding, the `custom` rules, the registration at TEMPLATE and mixed kinds; 15 revert checks, all killed |
| Window | a probe: 1 frame by the host after the animations ended, then idle (0 host frames) |

## 8.6 D5/A8 shared part (2026-11-25)

FLIP for keyed `each` items (4.5, 4.6): the engine hook and op, the web host, `Anim.flip` and `Anim.animate` in core, and the `.boink` directive `animate:` with its placement rule (step D5 of docs/BOINK_SCHEMA.md). The desktop half follows the contract in 8.6.5.

### 8.6.1 What was built

| Part | Result |
|---|---|
| Template bit | No change: `data-boink-animate` sets `ANIM_FLIP` since A4 (`hostlib/engine/compile.zig` `animBits`), and the marked element gets a ref |
| Engine hook (`hostlib/engine/engine.zig`) | Optional `H.flip(anchor: u32) void` (`FLIP = @hasDecl(H, "flip")`). `flipFirst`: when the item template of an each has `ANIM_FLIP`, the host gets `flip(anchor)` with the each's anchor node handle (`anchorOf`). A host without `flip` gets no call and the same ops as before |
| Where | `reconcile`: after the plan, when it removes, inserts or moves an item (`reorders`: an old item not kept, a new key, or a kept item off the LIS), before the first such op (the removals, then the mounts and moves). `applyEdits`: before the first report that is not `update`. `dropSelf`: before the writer's item goes. Pure hole updates, quiet writes, gated-equal lists and the first mount emit nothing |
| With A4 and A5 | A leaving item is in the slot's `gone`, not in the plan; its LEAVE comes after the FLIP. A revived item (A5) is a new key of the plan, so the FLIP comes before its MOVE and REVIVE. `left` and `devSwap` emit no FLIP |
| Web op | `FLIP(15) anchor` (`platforms/web/host/ops.zig`, `host.zig` `flip`); not a DOM op (`ops.count`) |
| `runtime.js` | FLIP: the rects (`getBoundingClientRect`) of the elements with `data-boink-animate` among the anchor's previous siblings; the first rect of an element in an update is kept. After the ops (`flipPlay`, before `phases`): a recorded element that leaves gets `position: absolute`, its width and height, and `left`/`top` so that its box stays where it was (Svelte's `fix_position`; its style attribute before is kept); each other recorded element loses its running FLIP, then all new rects are read, then each element whose place changed plays `translate(dx, dy)` to `translate(0, 0)`, `dx = first.left - last.left`, `dy = first.top - last.top`, with the spec's duration, delay and easing, `fill: backwards`, `composite: add` (it adds to the element's own transform and to a running motion). REVIVE: an element that `fix` took out of the flow gets its style attribute back (unless a write changed it since). A rect read during a running FLIP includes its translate, so a reorder in flight starts each item where it is |
| Reduced motion | `matchMedia('(prefers-reduced-motion: reduce)')` at play time: no FLIP unless the spec has `always`; the items take their places at once. A leaving item still leaves the flow |
| Core (`packages/core/Anim.roc`; since E6 `packages/html/Anim.roc`, `flip` on `move_between`) | `Flip := { duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "cubic-bezier(0.33, 1, 0.68, 1)" }`, `flip : Flip -> Anim`, `animate : Anim -> Attr(s)` (`Static("data-boink-animate", spec)`). `Html.animate` is an alias |
| boink | core schema entry `animate` (`static`, `call = "Anim.animate"`, arg set `animate` with `flip`, modifier `\|always`, `place = each_item_root`); `zig/boink/src/schema.zig` `Place.each_item_root`; `zig/boink/src/gen.zig` `checkMods` and `itemRoot` (8.6.3). Gen has no animation name |
| Language server | completion offers `animate:` only in the start tag of a keyed each item's root (`lsp_analyze.zig` `itemRootAt`, the same `gen.itemRoot` rule); after `animate:` the arg set (`animate:flip`), after `animate:flip\|` the modifier `animate:flip\|always` |
| Record point (fix, 2026-11-26) | `runtime.js` `flipFirst`: before the first op of a batch, a pre-pass over the batch's ops records the rects for every FLIP op; the FLIP op itself records nothing. Before, the record was at the op, so an earlier op of the batch (an item of another list removed above) made the first rects wrong: the items jumped part of the way. Only after a template with `data-boink-animate` arrived. Test `tests/parity/flip/flip_batch.txt`; `engines_glide` leave step 20, 20, 30 px (was 10, 10, 20) |
| Not built | A scale part of FLIP (Svelte also scales a changed size): only the translate. A distance-based default duration (Svelte: `sqrt(d) * 120` ms): a fixed 400 ms. The FLIP of `applyEdits` has no test of its own (the same `flipFirst`; `dropSelf` is tested by `flip_remove`) |

### 8.6.2 Spec

| Kind | Fields (default) | Spec of `flip({})` |
|---|---|---|
| `flip` | `duration` (400), `delay` (0), `easing` (`cubic-bezier(0.33, 1, 0.68, 1)`, Svelte's cubic out) | `flip duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1)` |

The grammar and the encoding are those of 8.5.2 and 8.5.7 (`timing`: the easing without the spaces next to `,` `(` `)`, every value percent-encoded); `.always()` adds `always`. The attribute is `data-boink-animate`. A host plays any kind of a `data-boink-animate` spec as `flip` and reads only `duration`, `delay`, `easing` and `always`. History: since E3 and E6 `flip({})` is a `keyframes` spec with `translate(var(--boink-dx),var(--boink-dy)) scale(var(--boink-sx),var(--boink-sy))`, and since E4 a host plays the frames of the spec, not a `flip` kind (section 10.3; `docs/ANIMATION_ENGINES.md` 17, 18).

### 8.6.3 Placement (`place = each_item_root`)

| Case | Result |
|---|---|
| `{#each xs as x (x.id)}<li animate:flip>...</li>{/each}` | allowed: the one element of the item body (white space text and `{@const}` lines next to it are allowed) |
| On an element inside the item root, in an `{#if}` of the item, in the `{:else}` body, outside any each, or in an each without a key | boink error `PLACE` at the attribute: "`animate:flip` goes only on the root element of a keyed `{#each}` item: ..." |
| A body with two elements | the existing error `ONE ROOT` of the each |

Golden `tests/boink/err_animate_place` (on a `<span>` in the item root); 6 more cases in the gen unit test "static directives (D3): the errors, at their places".

### 8.6.4 Gate

| Gate | Result |
|---|---|
| Zig engine tests (`hostlib/engine/engine_anim_test.zig`, testing allocator, no leak) | 5 new: a reorder, an insert and a removal give one `flip` with the anchor of the marked each, before its first such op, none for the each without the mark in the same view, none for a hole update or an equal list; no flip without the mark; a leaving sibling (the flip before its LEAVE, a reorder while it leaves flips again, its `left` does not); after a revival (the flip before the revived item's MOVE and REVIVE, a later reorder flips it as a live item); `devSwap` with a leaving marked item (no flip, nothing leaks) |
| TodoMVC ops | decoded op streams over the 12 steps (A4 method, check host, `.tmp/d5/ops-todo.sh`): `todomvc` 157 lines and `todomvc` 121 lines, byte-identical to 18fd263 |
| Web parity (`tests/parity/flip/`, `scripts/parity-web.sh`, `PARITY_FLIP_DIR`) | `flip_reorder` (33 checks), `flip_leave` (28), `flip_revive` (25), `flip_reduce` (13), `flip_remove` (11): pass. Mid-way transforms at fixed times, the exact end rects, a reorder in flight, a reorder during a leave, a revival during the outro, reduced motion with and without `always`, the drop-self path, `expect animating false` and the render law at the end |
| `.boink` and L3 ops | 8.6.3 and docs/BOINK_SCHEMA.md 14: 73 lines each, byte-identical, 12 FLIP ops |
| Release wasm, 78 apps (`-Dboink-release`, worktrees at 18fd263 with and without D5) | the 38 reference apps byte-identical; the 40 boink apps +387 to +390 B (counter 78,062 -> 78,449; todomvc 160,607 -> 160,994; widgets 483,054 -> 483,441; `parts` 136,324 -> 136,711, the host only): the host |
| Web release host (`targets/release/wasm32/host.wasm`) | object 108,228 -> 108,783 B (+555); code section 63,536 -> 63,958 B (+422) |
| `runtime.js` (source) | 76,792 -> 81,025 B (+4,233, about half of it comments) |
| Suites (worktree at 956e9a0 + D5, each capped: 16 GB, 600 s; blitz-test 1500 s) | `zig build test` (165 s), `scripts/roc-test.sh` on `packages/core/main.roc` (86 passed), `boink-test` (87 PASS, `anim_flip` and `err_animate_place` among them), `boink-lsp-test` (`tests/lsp/run.sh`: 0 failed; the `client.py` lists do not change: `animate:` is not offered after `<p ` there), `e2e-templates` 19/0, `e2e-web-1` 26/26, `e2e-web-2` 26/26, `l3-sets` 21/0, `parity-web` (all scripts, the 5 `flip_*` among them), `dvui-check`, `blitz-test` (the host built with the new engine; 679 s): pass |

Mutants (`.tmp/d5/mutants.py`, `.tmp/d5/one.sh`, in the worktree; each run has a time limit: 500 s for a Zig test, 150 s for a parity run, 300 s for `roc test`). All 19 fail a test:

| Mutant | Killed by |
|---|---|
| engine: no `flip` call | 2 engine tests |
| engine: a flip also when nothing moves | 2 engine tests |
| engine: no check of the mark | 2 engine tests (no flip without the mark) |
| engine: the flip after the removals | 2 engine tests (order) |
| engine: no flip in `dropSelf` | parity `flip_remove` 3 |
| host: no inverse (the translate starts at 0) | parity, `flip_leave` 9 and more |
| host: the rects in the wrong order (`last - first`) | parity, `flip_leave` 8 and more |
| host: reduced motion ignored | `flip_reduce` 5 |
| host: no fix of a leaving item | `flip_leave` 9 |
| host: no unfix at REVIVE | `flip_revive` 16 |
| host: a running FLIP not stopped before the new rects | `flip_reorder` 2, `flip_leave` 1 |
| host: no rects recorded at the FLIP op | `flip_leave` 11 and more |
| boink: the placement rule bypassed | gen unit test (errors at their places) |
| boink: the `animate` entry with `place = any` | gen and schema unit tests |
| boink: `itemRoot` takes the last of two elements | gen unit test (`PLACE` expected) |
| lsp: `animate:` offered everywhere | 2 lsp unit tests |
| Roc: `delay` and `duration` swapped | 5 Roc expects |
| Roc: the easing not made tight and encoded | 4 Roc expects |
| Roc: attribute `data-boink-flip` | 1 Roc expect |

### 8.6.5 Desktop half (contract)

The same app and scripts must pass on the desktop: `tests/parity/flip/flip_desktop.roc` (only the platform line and the header comment differ from `flip_web.roc`) with `flip_reorder.txt`, `flip_leave.txt`, `flip_revive.txt`, `flip_reduce.txt`, `flip_remove.txt`. INTRO, LEAVE and REVIVE are as in 8.3.3 and 8.4.3.

| Item | Contract |
|---|---|
| Adapter (`platforms/blitz/engine/engine.zig`, `ops.zig`) | Add `pub fn flip(anchor: u32) void` to `Native`: emit `FLIP(15) a=anchor` (the other words 0). FLIP is then on. No new export |
| Op reader (`host/src/engine.rs`) | `Op::Flip { anchor }` |
| Record (before the batch: all FLIP ops of the batch, before its first op) | for the anchor of each FLIP op of the batch, with the layout as it is before the batch's first op: for each element sibling before the anchor node (walk back to the first child) with the attribute `data-boink-animate`, not yet recorded in this batch: its first rect = its border box in client px plus the translation of its current computed transform (the web's `getBoundingClientRect` includes the running FLIP translate; Blitz's client rect does not). Keep the first record of an element in a batch |
| After the batch (before the A4 phases) | 1. Fix: a recorded element under a leave mark (its block or a block around it leaves) and not fixed already: stop its running FLIP; if its computed `position` is not `absolute` or `fixed`: keep its `style` attribute, set inline `position: absolute`, its computed `width` and `height`, then `left` and `top` so that its border box is at its first rect (the web reads the used `left`/`top` after the change and adds the difference of the rects). 2. For each other recorded element that is still in the document: stop its running FLIP (remove its inline FLIP transform and transition), then read all new rects, then for each with `dx = first.x - last.x`, `dy = first.y - last.y` not both 0 and not (reduced motion and no `always`): play the translate from `(dx, dy)` to `(0, 0)` over `duration` ms after `delay` ms with the easing |
| Play (5.3: an inline transform and a transition) | set inline `transform: translate(dxpx, dypx)` and `transition: none`, a style pass, then `transition: transform <duration>ms <easing> <delay>ms` and `transform: translate(0px, 0px)` (or none), a style pass; at its end remove both inline properties. During the delay the element stays at its first place (the web's `fill: backwards`). The computed `transform` at time t of a linear 200 ms FLIP from `(0, -60)` is `matrix(1, 0, 0, 1, 0, -60 * (1 - t / 200))`; at the end `none`. An element with a transform of its own: the web adds the translate to it (`composite: add`); the desktop may override it while the FLIP runs (to be noted as a deviation) |
| REVIVE | a fixed element of the revived range's top nodes, when no other leave marks it: its `style` attribute as before the fix, unless a write changed the attribute since |
| End | `expect animating` is true while a FLIP runs (a Stylo transition). A FLIP does not hold a leave: a leaving element has no FLIP |
| Reduced motion | the OS setting and harness `motion reduce`: no FLIP unless the spec has `always`; the fix of a leaving element still applies |
| Values to match | `flip_reorder`: at a reverse of `a b c d` (20 px items from y 80), `#a` `matrix(1, 0, 0, 1, 0, -60)`, `#b` -20, `#c` 20, `#d` 60, at +100 ms half; a reverse again at 100 ms starts at `#a` 30, `#b` 10, `#d` -30, then 15 at +100 ms; at the end `none` and `expect rect #a 0 80 100 20`. `flip_leave`: `#b` leaves (fade 200 ms): `position: absolute`, rect `0 100 100 20`; `#c`, `#d` from 20; `#c2` from 40 (`#b2` went and `#b` left the flow above it); a reverse at 100 ms: `#c` 10, `#d` 50, `#a` -40; `#b` gone at 200 ms. `flip_revive`: `#b` back first at 100 ms of its outro: `position: static`, no `style` attribute, opacity 0.5, transform from 20, `#a` -20, `#c` and `#d` -10. `flip_reduce`: `#list` moves at once, `#list2` (`always`) from -60; after a drop under reduced motion `#a2` from 40. `flip_remove`: `#c` removes itself (`Html.on_click_remove`, the drop-self path): `position: absolute` at `0 120 100 20`, `#d` from 20, gone at 200 ms |
| Tests | add `parity/flip/flip_reorder`, `flip_leave`, `flip_revive`, `flip_reduce`, `flip_remove` with `tests/parity/flip/flip_desktop.roc` to `scripts/blitz.sh`; the harness has `expect rect` already. The scripts click `#c>.rm` (a child selector) |

### 8.6.6 Desktop half (done 2026-11-25)

The contract of 8.6.5: the adapter's `flip` hook and the op `FLIP(15)`, no ABI change. Details,
the revert checks and the gates: `docs/gpu/blitz-design.md` 12, "D5: FLIP".

| Item | Result |
|---|---|
| Adapter, op reader | `platforms/blitz/engine/engine.zig` `Native.flip`, `ops.zig` `FLIP`; `host/src/engine.rs` `Op::Flip { anchor }` |
| Record | as 8.6.5, from a style pass before the batch's first op. Blitz's client rect has the transform (Blitz patch 0021), so the rect alone is the place with the running FLIP's translate; no translation is added |
| Fix, play, REVIVE | as 8.6.5 (`blitzview.rs` `flip_play`). The fix sets `left: 0px` and `top: 0px`, a style pass, then moves the box to its first rect |
| Stop | a running FLIP gets `transition: none` and an identity translate, which cancels it. Only removing its `transition` does not: a transition whose end value does not change runs on (CSS Transitions 1, 3) |
| End | on the host clock in ms; the transition is cancelled there (`transition: none`, a style pass), then the element has no inline FLIP value. Stylo alone ends a FLIP that started at 100 ms with 200 ms after 300 ms (the f64 sum 0.30000000000000004 s) |
| Values | the five `tests/parity/flip/flip_*` scripts pass on the desktop with the web's values (`scripts/blitz.sh ui`) |
| Deviations | an element with a transform of its own: the transition goes from the translate to its own transform (no `composite: add`); Blitz fires `transitionrun`, `transitionstart` and `transitioncancel` for a desktop FLIP |
| Patches | none |
| Window | a probe: the animations ended, then 0 frames by the host (idle) |

## 8.7 A9 shared part (2026-11-25)

Values that move (3.4, 2 row E): core `Motion`, the frame subscription `Html.on_frame` (kind `frame`), its `.boink` form `<boink:frame>`, and the web host. The desktop half follows the contract in 8.7.5.

### 8.7.1 What was built

| Part | Result |
|---|---|
| Core (`packages/core/Motion.roc`) | One opaque type `Motion` (names `Motion.Tween` and `Motion.Spring` for the model's type). `tween({ value ?? 0, duration ?? 400, easing ?? Linear })`, easings `Linear`, `QuadIn`, `QuadOut`, `QuadInOut`, `CubicIn`, `CubicOut`, `CubicInOut`, `SineIn`, `SineOut`, `SineInOut` (`svelte/easing`). `spring({ value ?? 0, stiffness ?? 170, damping ?? 26, precision ?? 0.01 })`: mass 1, time in seconds, the exact solution of the damped spring (under, critically and over damped), so the value at a time does not depend on the frames before. Methods: `to(x)`, `set(x)` (jump, settled), `step(t)`, `moving()`, `value()`, `target()`, `velocity()`; `is_eq` derived |
| Time rule | `to(x)` marks the motion pending; the first `step(t)` after it is the start (that frame gives the value it had). A new target while it moves starts from its value, and a spring keeps its velocity. A time before the start counts as the start. A tween settles at `t >= start + duration`, a spring when the distance and the velocity (per second) are both below `precision`; then `value()` is the target and `moving()` is false |
| L3 (`packages/html/Html.roc`) | `on_frame : (F64, s -> s) -> View(s)` = `Sub("frame", "", On("frame", 0, Pure(...)))`; the handler gets `F64.from_str(ev) ?? 0`. In a `scope` of the field it writes, a frame calls only the holes that read that field (labels, `docs/BOINK_WRITES.md` 3.1) |
| Schema (`packages/html/boink.zon`) | sub entry `frame` (order 7, no argument, `event = .kind`). New `Sub` fields (`zig/boink/src/schema.zig`): `value`, a Roc expression of the event text `{ev}` that the handler's parameter is (`F64.from_str({ev}) ?? 0`), and `value_type` (`F64`) for the language server. Default: the text, `Str`. In html, not core: a host with HTML frames gives it (web, desktop) |
| boink (`zig/boink/src/gen.zig`) | data only: `BindKind.event` carries the schema `value`; the handler's prelude binds its parameter: `t = F64.from_str(ev) ?? 0` (`event = ...` before boink 0.15.0). No kind name in gen. `<boink:frame on={\|t\| bar = bar.step(t)} />` in `{#if bar.moving()}` lowers to the same `Sub` as `Html.on_frame`, with its write set above the mode bits (E2) |
| Language server (`zig/boink/src/lsp_analyze.zig`) | `boink:frame` after `<` (schema list, its `doc`); after `<boink:frame ` only `on`; the handler's parameter (`event` before boink 0.15.0) completes with "F64, the event of <boink:frame>: ..." and hovers as `t : F64` (`eventDetail`, from `value_type` and `doc`; other handlers keep "Str, the event data") |
| Web host (`runtime.js` `startSub`) | case `frame`: `requestAnimationFrame`; each callback fires the handler with `String(t)` (the rAF time stamp, ms), then asks for the next frame only if the subscription is still on. Its stop sets it off and cancels the pending frame, so an UNSUB in the update of its own frame or between two frames ends it: no rAF callback, no turn after it |
| Engine, host wasm, ops | no change: `SUB`/`UNSUB` (ops 10, 11) carry the kind as text |
| Parity runner (`tests/e2e/parity.mjs`) | the page's `requestAnimationFrame` is the virtual clock's: its callbacks run only at `advance` (one frame for each, after the animation seek; `advance 0` is a frame at the same time) with the virtual time. New steps `expect calls N` (`app.stats.calls`: hole calls of the last update) and `expect frames N` (frame callbacks run since the start); `expect animating` is also true while a frame callback is pending |
| Not built | A `delay` of a tween; a value other than an `F64` (a record or a colour: step several motions); several frame subscriptions in one turn (each is its own turn, in SUB order); `Html.on_frame` in a `.writes(...)` form (use `Html.scope`) |

### 8.7.2 Payload

| Item | Value |
|---|---|
| Op | `SUB block index "frame" ""`; `UNSUB block index` |
| Event data | the frame time in ms of the host clock as decimal text: the rAF time stamp on the web (`"16.7"` style, fractional), the virtual time in a test (`"150"`) |
| Handler | `On("frame", mode, ...)`; L3 mode 0, boink its mode and write set |
| The handler's parameter in `.boink` (`\|t\|`) | `F64.from_str(ev) ?? 0` |

### 8.7.3 Gate

| Gate | Result |
|---|---|
| Roc (`roc test`) | `packages/core/main.roc` 100 expects (14 new in `Motion.roc`: tween values at fixed times, deterministic in `t`, `moving` false at and after the end, a settled motion unchanged by `step` and by the same target, a time before the start, a retarget mid-way (0.5, then 0.25, then 0 at 100 ms steps), `set`, the easings, a critically damped spring against `1 - 2 e^-1`, an underdamped one that overshoots and settles, an overdamped one, a spring retarget that keeps its velocity, the settle threshold); `packages/html/main.roc` 107 (2 new: the wire `frame\|\|frame`; a `show` on `moving()` with `on_frame` on the test host: `0 0 0.25 0.5 1`, the subscription mounted, then gone) |
| Values at virtual times (`tests/parity/frame/`, `scripts/parity-web.sh`, `PARITY_FRAME_DIR`) | `frame_tween` (26 checks), `frame_stop` (13), `frame_spring` (13): pass on the web. The values in thousandths at fixed virtual times are exact (`250`, `500`, `750`, `375` of the tween; `26424`, `59399`, `80085`, `90842` of the spring, which are 100 (1 - (1 + 10 s) e^(-10 s))) |
| Hole calls per frame equal the readers | `expect calls 3` on each tween frame (the readers of `bar`: its show, `#bar`, `#barbox`) and `expect calls 2` on each spring frame (its show, `#spring`), in an app of 6 holes; the frame of the `.boink` twin calls the same counts (below) |
| Idle when settled | after the settling frame: `expect subs 0`, `expect animating false` (no pending rAF callback), `expect frames 7` before and after `advance 1000`; a click that stops the motion between two frames cancels its pending frame (`frame_stop`) |
| `.boink` and L3 ops (D3 method, `.tmp/a9/twin.sh`) | `tests/boink/frame/Frame.boink` and its L3 twin on the check host, 45 batches over 3 clicks of `#go`/`#back`, a `#stop`, `#kick`, 46 virtual frames and `#inc`: 115 op lines each, byte-identical, 3 `SUB` and 3 `UNSUB` of kind `frame`; no law failure, no pending frame and no subscription at the end. Hole calls are the same on each frame batch (3, or 2 for the spring); a click calls fewer holes in the `.boink` app (its handler writes one field; the L3 `on_click` at the root writes all) |
| Golden | `tests/boink/frame` (`Frame.roc` with `e = F64.from_str(ev) ?? 0`, `event = ...` before boink 0.15.0; `app.roc`: `roc check`, 126 `roc test` expects with the twin's HTML and `Sub` ops) |
| Release wasm, 78 apps (`-Dboink-release`, worktrees at 9a10246 with and without A9) | all 78 apps and the release host byte-identical (79 files). A first build differed in `parts` by a 12-byte reorder (same size): the cause was only a doc comment change in `packages/core/View.roc` and `TestHost.roc` (the list of sub kinds), found by bisection (`.tmp/a9/x1` to `x6`); those two comments are not changed |
| Web release host (`targets/release/wasm32/host.wasm`) | no change |
| `runtime.js` (source) | 81,025 -> 81,629 B (+604) |
| Suites (worktree at 9a10246 + A9, each capped: 16 GB, 600 s; desktop 1500 s) | `zig build test` (119 s), `scripts/roc-test.sh` on `packages/core/main.roc` (100 passed), `boink-test` (90 PASS, `frame` among them), `e2e-templates` 19/0, `e2e-web-1` 26/26, `e2e-web-2` 26/26, `l3-sets` 21/0, `parity-web` (all 23 scripts, the 3 `frame_*` among them), `dvui-check`, the desktop host build (143 s) and `blitz-test` (532 s): pass. `boink-lsp-test`: the Zig unit tests pass; `tests/lsp/client.py` fails one check only, "complete: schema order of boink:* tags after <" (8.7.4) |

Mutants (`.tmp/a9/mutants.py`, `.tmp/a9/one.sh`, in the worktree; each run has a time limit: 300 s for `roc test`, 150 s for a parity run, 500 s for a Zig unit test). All 13 fail a test:

| Mutant | Killed by |
|---|---|
| Motion: the tween's progress is half (`elapsed / (duration * 2)`) | 3 Roc expects |
| Motion: a tween moves at its end time (`>` for `>=`) | 2 Roc expects |
| Motion: a spring settles when the distance or the velocity is small (`or`) | 5 Roc expects |
| Motion: the spring's segment starts from the last velocity, not the velocity at the start (not deterministic in `t`) | 1 Roc expect |
| Motion: the first step after `to` is not the start | 4 Roc expects |
| host: the stop keeps the rAF loop (no `cancelAnimationFrame`, not off) | `frame_stop` 5, `frame_spring` 1 (`animating` true, frames go on) |
| host: the payload is `Date.now()`, not the frame time | `frame_spring` 4, and more |
| L3: the frame subscription writes all (`Lift.scope("/", ...)` around it), not its scope's labels | `frame_tween` 4, `frame_spring` 2 (`calls` 6 for 3 and 2) |
| L3: the handler gets 0, not the time | `frame_spring` 7, and more |
| schema: the `frame` entry without `value` (`event` is the text) | gen and schema unit tests |
| schema: the kind is `frames` | schema and lsp unit tests |
| gen: the schema's `value` ignored | gen unit test |
| lsp: `event` is "Str" in `<boink:frame>` | lsp unit test |

### 8.7.4 Language server lists

`<` in a `.boink` file now lists `boink:port`, `boink:every`, `boink:window`, `boink:url`, `boink:task`, `boink:media`, `boink:frame` (schema order). `tests/lsp/client.py` ("complete: schema order of boink:* tags after <") checks the old list of six and must add `boink:frame` (not changed here). The Zig unit tests check the list by label.

### 8.7.5 Desktop half (contract)

The same app and scripts must pass on the desktop: `tests/parity/frame/frame_desktop.roc` (only the platform line and the header comment differ from `frame_web.roc`) with `frame_tween.txt`, `frame_stop.txt`, `frame_spring.txt`. Roc code (`Motion`, `Html.on_frame`) is shared; only the host part is new.

| Item | Contract |
|---|---|
| Sub kind | the host's subscription table gets kind `frame` (argument ""). No engine, adapter or ABI change: it arrives as `SUB` with the kind text, as `every` and `media` do |
| Window run | while at least one `frame` subscription is mounted, the loop runs at the frame rate (redraw each frame, as while `is_animating()`). On each frame, before the resolve, fire each mounted `frame` subscription once, in SUB order, with the host clock (5.3: ms since the start `Instant`, the clock that Stylo gets) as decimal text. A subscription that a fire mounts waits for the next frame. With no `frame` subscription and nothing animating, the loop waits (idle) |
| Stop | an UNSUB stops it at once, also one in the update that its own fire made: no fire after it |
| Harness `advance MS` | move the virtual clock by MS, then fire each mounted `frame` subscription once with the virtual time in ms (an integer as text, `"150"`), in SUB order, then the resolve and the leave checks as now. `advance 0` fires one frame at the same time. `click` fires no frame |
| `expect animating` | also true while a `frame` subscription is mounted (6: "frame subscriptions") |
| New harness steps | `expect calls N`: the engine's hole calls of the last dispatch (`STAT_CALLS`, as the web's `stat_calls`); `expect frames N`: the number of `frame` fires since the start; `expect subs N` (if missing): the mounted subscriptions |
| Values to match | `frame_tween`: after `#go` and `advance 0`, `#bar` `0`, then `250` (width `25px`), `500`, `750` each 50 ms; `#back` at 0.75, `advance 0`, then `375` and `0` each 100 ms; 3 hole calls per frame; `expect frames 7`, `subs 0`, `animating false`, and still 7 after `advance 1000`. `frame_stop`: `#stop` at `250`: `subs 0`, no frame after it; `#go` again: `625` after 100 ms, `1000` after 200 ms, 5 frames in all. `frame_spring`: `#kick`, `advance 0` then each 100 ms `26424`, `59399`, `80085`, `90842` (thousandths of 100 (1 - (1 + 10 s) e^(-10 s))); 2 hole calls per frame; settled (`subs 0`, `100000`) within 2000 ms of 16 ms steps |
| Numbers | the values are Roc's (`F64` sums, `pow`, `round_to_i64_try` of thousandths) on both hosts. Native and wasm IEEE results of `+ - * /` and `sqrt` are the same; `pow`, `sin`, `cos` come from Roc's builtins on both. A difference in the last bit could change a thousandth only at a half; the scripts' values are not near one |
| Tests | add `parity/frame/frame_tween`, `frame_stop`, `frame_spring` with `tests/parity/frame/frame_desktop.roc` to `scripts/blitz.sh`; a window probe: the frame counter stops when the value settled |

### 8.7.6 Desktop half (done 2026-11-25)

The contract of 8.7.5, host only (no engine, adapter or ABI change). Details, the revert checks
and the gates: `docs/gpu/blitz-design.md` 12, "A9: frame subscriptions".

| Item | Result |
|---|---|
| Table | `host/src/view.rs`: the `frame` subscriptions in SUB order, each with the frame of its mount; an UNSUB removes one at once |
| Window | the turn after a drawn frame fires each subscription mounted before that frame once, in SUB order, with the host clock in ms (`ui::run_frames`); the window of a mounted subscription asks for its next frame. None mounted: the loop waits |
| Stop | before each fire the subscription must still be mounted, so an UNSUB from an earlier fire of the same frame, or from its own fire, ends it with no fire after it |
| Harness | `advance MS` is one frame with the virtual time; `until` moves in frames of 16 ms while one is mounted (as the web runner); `expect animating` is also true while one is mounted; `expect calls N` (`STAT_CALLS` of the last update), `expect frames N` |
| Values | the three `tests/parity/frame/frame_*` scripts pass on the desktop with the web's values (`frame_desktop.roc`, its header comment no longer says draft); `queue/frames` checks the order of two subscriptions in one frame |
| Window | `frame_window_check`: frames while the subscription of `tests/blitz/queue/frame.roc` is mounted, 0 frames by the host after its end |
| Patches | none |

## 9. Questions for the user (as asked; decided in 8.1)

1. **Main syntax.** (a) S3: Svelte directive names, with `transition:css` driving Headless UI v2 phase attributes, plus the built-ins. (b) Svelte built-ins only. (c) Headless UI v1 class lists. Recommended: (a).
2. **Interruption.** (a) Re-showing reverses the leaving block (Svelte, Headless UI). (b) A new block mounts while the old one fades out. Recommended: (a). It is step A5, and it needs leaving blocks to keep their handles.
3. **Intros on the first mount.** (a) Off, as in Svelte, with an app option to turn them on. (b) Always on. Recommended: (a).
4. **Reduced motion for built-ins.** (a) Instant by default, with `|always` to opt out. (b) The app decides. Recommended: (a). The CSS kind always follows the app's own CSS.
5. **Values.** (a) Model-held `Tween`/`Spring` with a frame subscription. (b) Host-interpolated holes. Recommended: (a). Style values use CSS transitions.
6. **Timing of A0.** The time-0 bug affects any Tailwind `transition` class on the desktop today. Recommended: take A0 now, as desktop work queue item Q8, before the rest of item 6.

## 10. Animation engines (2026-11-26)

This section is for users. The design and the step log are in `docs/ANIMATION_ENGINES.md`.

### 10.1 One engine per platform

An engine is a Roc module with its own animation type. The frontend schema of a platform names its engine (field `engine`, `docs/BOINK_SCHEMA.md` 19).

| Frontend | Platforms | Engine module | Type | State |
|---|---|---|---|---|
| `html` | `platforms/web`, `platforms/blitz` | `html.Anim` (`packages/html/Anim.roc`), the CSS engine | `Anim` | built (E1 to E6) |
| `dvui` | `platforms/dvui` | none | - | step E8: its own module (`dvui.Tween` in the design) |
| macOS | T18 | `MacAnim` (design only) | - | T18 |

| Rule | Result |
|---|---|
| An animation is a value of one engine's type | a value of another engine's type is a `roc check` type error at the call (L3) or at the arg of the `.boink` directive |
| `.boink` directives lower to calls of the target's engine | `in:fade` is `Anim.intro(Anim.fade({}))`, with `import html.Anim` in the generated module |
| A target with no engine has no animation directives | on DVUI, `in:fade` is the boink error `UNKNOWN DIRECTIVE` with the hint "the dvui target has no animation engine" |
| `packages/core` has no animation type | core has `AnimSpec` (text helpers for engine authors) and `Motion` (values for any engine, 3.4) |
| The host plays the spec | there is no Roc call at run time. A function that you write runs once, when the view is built |

### 10.2 The CSS engine: built-ins

`html.Anim` holds the default animations. Each built-in is a function of an options record. Each field has a default, so `fade({})` and `.boink` `in:fade` work.

| Kind | Options (default) | Made with |
|---|---|---|
| `css` | none | no frames: the host sets the Headless UI phase attributes, and the app's CSS (Tailwind) does the motion (3.2, 8.3) |
| `fade` | `duration` (400), `delay` (0), `easing` (`linear`) | `between`, closed `opacity: 0` |
| `fly` | `x`, `y` (px, 0), `opacity` (0); easing cubic out | `between`, closed `transform: translate(x, y); opacity` |
| `slide` | `axis` (`Y` or `X`); easing cubic out | `between`, closed: 7 longhands at `0px`; open: the same 7 at `measured(p)` |
| `scale` | `start` (0), `opacity` (0); easing cubic out | `between`, closed `transform: scale(start); opacity` |
| `blur` | `amount` (px, 5), `opacity` (0); easing cubic in-out | `between`, closed `filter: blur(amount); opacity` |
| `flip` | `duration`, `delay`, easing cubic out | `move_between`, closed `translate(dx, dy) scale(sx, sy)`; for `animate:` |
| `custom` | `css : (Dec, Dec -> Str)` (required) | 26 samples of `css(t, u)` (8.5.7) |

Every kind has `duration` (ms), `delay` (ms) and `easing` (a CSS easing). Cubic out is `cubic-bezier(0.33, 1, 0.68, 1)`, cubic in-out is `cubic-bezier(0.65, 0, 0.35, 1)`.

| Call | `.boink` | Effect |
|---|---|---|
| `Anim.transition(a)`, `Html.transition(a)` | `transition:K` | intro and outro (`data-boink-t`) |
| `Anim.intro(a)`, `Html.intro(a)` | `in:K` | intro only (`data-boink-in`) |
| `Anim.outro(a)`, `Html.outro(a)` | `out:K` | outro only (`data-boink-out`) |
| `Anim.animate(a)`, `Html.animate(a)` | `animate:K` | FLIP of a keyed `each` item (`data-boink-animate`) |
| `a.global()` | `\|global` | also plays when a parent block mounts or goes |
| `a.always()` | `\|always` | also plays under reduced motion (no effect on `css`) |
| `a.text()` | - | the spec text |

### 10.3 The generic primitives

The built-ins use these calls. Your own animation uses them too. All give `Anim`.

| Call | Options | Spec | Exact |
|---|---|---|---|
| `Anim.between` | `duration`, `delay`, `easing`, `closed : Str`, `open : Str` (`""`: the element's own style) | `keyframes`, frame `0%` is `closed`, frame `100%` is `open` | yes |
| `Anim.keyframes` | `duration`, `delay`, `easing`, `frames : List((Dec, Str))`, `t` from 0 to 1 | `keyframes`, the frames as given (`(0.6, ...)` is `60%`) | yes |
| `Anim.move` | `duration`, `delay`, `easing`, `css : (Dec, Dec, Delta -> Str)` | `keyframes`, 26 samples of `css(t, u, delta)`; for `animate:` | sampled |
| `Anim.move_between` | `duration`, `delay`, `easing`, `closed : (Delta -> Str)` | `keyframes`, frame `0%` is `closed(delta)`; for `animate:` | yes |
| `Anim.measured(prop)` | a CSS property name | the text `var(--boink-m-PROP)`: the host reads the computed value of PROP before the play | - |
| `Anim.delta` | - | `{ dx, dy, sx, sy }`: the texts `var(--boink-dx)` and so on | - |
| `Anim.custom` | `duration`, `delay`, `easing`, `css : (Dec, Dec -> Str)` | `custom`, 26 samples of `css(t, u)` | sampled |

Default `duration` 400, `delay` 0, `easing` `linear` for each generic call. `t` goes from 0 (closed) to 1 (open), and `u` is `1 - t`. The easing is for the whole play. A frame body is CSS declarations: `"transform: scale(0); opacity: 0"`. Do not put a `;` in a CSS string value.

| Wire | Example (`Anim.fade({})`) |
|---|---|
| `keyframes duration=D delay=D easing=E frames=F [always] [global]` | `keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}` |

The FLIP delta (`move`, `move_between`, `flip`):

| Field | Text | The host binds |
|---|---|---|
| `dx`, `dy` | `var(--boink-dx)`, `var(--boink-dy)` | the old place minus the new place, a length in px |
| `sx`, `sy` | `var(--boink-sx)`, `var(--boink-sy)` | the old size divided by the new size, a number |

The delta is CSS text, not a Roc number:

| You can | You cannot |
|---|---|
| use `calc()`, `min()`, `max()`, `clamp()`: `"calc(${d.dx} * 0.5)"` | branch on the delta in Roc (`if dx > 100`) |
| use the same `css(t, u)` form as Svelte, with `d` added | set the duration from the distance (Svelte `sqrt(d) * 120`) |

Use `between` or `keyframes` for a curve that is affine in `t` (all the built-ins): the spec is short and the values are exact. Use `custom` or `move` only for a curve that is not affine.

### 10.4 Your own animation function

An animation function is a normal Roc function. It takes an options record and gives the engine's type (`Anim`).

| Form | Type | `.boink` use |
|---|---|---|
| no options | `spin : {} -> Anim` | `in:spin` (lowers to `spin({})`) |
| options with defaults | a nominal record: `Options := { duration : U64 ?? 250, ... }`, `pop : Options -> Anim` | `in:pop`, `in:pop={{ duration: 100 }}` |
| a `custom` value | `spin : Anim.Custom` | `in:custom={spin}` |

Roc fills the `??` defaults only for a nominal record type. With a plain record type, `in:pop` (the value `{}`) is a type error.

Where boink finds the name (R1 search order, `gen.resolveArg`; `docs/BOINK_SCHEMA.md` 19.4):

| # | Where the name is | `.boink` | Lowering | `boink explain` |
|---|---|---|---|---|
| 1 | a top-level name of the `<script>` | `in:spin` | `Anim.intro(spin({}))` | `(<script>)` |
| 1b | a name of the `<script module>` | `in:spin` | `Anim.intro(Sheet.spin({}))` (`Sheet`: the generated module) | `(<script module>)` |
| 2 | an `import X exposing [spin]` line of a script | `in:spin` | `Anim.intro(spin({}))` | `(import X)` |
| 3 | a qualified name | `in:Spin.spin` | `Anim.intro(Spin.spin({}))` | `(qualified)` |
| 4 | else, the engine | `in:fade` | `Anim.intro(Anim.fade({}))` | `(html.Anim)` |

| Rule | Result |
|---|---|
| A script name shadows a built-in of the same name | a `<script>` `fade` wins over `Anim.fade`; `boink explain` shows `(<script>)` |
| The value of the directive must not read the model | as for the built-ins (`docs/BOINK_SCHEMA.md` 2.4). Use a constant or a literal record |
| Modifiers work on your function | `in:spin\|global\|always` is `Anim.intro(spin({}).global().always())` |
| A wrong name or type is a `roc check` error at the arg | `html.Anim.spinn does not exist`; a function of another engine's type: `type mismatch` |
| The language server | completes, after `in:`, the built-ins and then each script function whose annotation gives the engine's type |
| `boink dev` | a change of a built-in with literal options is level 2 (no build). A user name is level 1 (a build), with the reason in the terminal |
| L3 | call the function: `Html.intro(spin({}))` |

### 10.5 Worked example

A module of the app with a transition that has options (`Pop.roc`, the form of `packages/html/Anim.roc`):

```roc
import html.Anim

## `in:pop`: the element grows past its full size, then settles.
Pop :: [].{
	Options := { duration : U64 ?? 250, delay : U64 ?? 0, easing : Str ?? "ease-out", overshoot : Dec ?? 1.1 }

	pop : Options -> Anim
	pop = |o| Anim.keyframes({
		duration: o.duration,
		delay: o.delay,
		easing: o.easing,
		frames: [(0, "transform: scale(0); opacity: 0"), (0.7, "transform: scale(${Anim.num(o.overshoot)})"), (1, "transform: scale(1)")],
	})
}
```

A template that uses it, a built-in, and an `animate:` function of its own:

```html
<script lang="roc">
import html.Anim
import Pop exposing [pop]

## A FLIP that moves the full x distance and half the y distance.
glide : {} -> Anim
glide = |{}| Anim.move({ duration: 200, css: |_t, u, d| "transform: translate(calc(${d.dx} * ${Anim.num(u)}), calc(${d.dy} * ${Anim.num(u)} * 0.5))" })
</script>

{#if saved}
	<p in:pop out:fade>Saved</p>
	<p in:Pop.pop={{ overshoot: 1.25 }}>Saved again</p>
{/if}
<ul>
	{#each items as it (it.id)}
		<li animate:glide>{it.title}</li>
	{/each}
</ul>
```

| Directive | Lowering | Source |
|---|---|---|
| `in:pop` | `Anim.intro(pop({}))` | `(import Pop)` |
| `out:fade` | `Anim.outro(Anim.fade({}))` | `(html.Anim)` |
| `in:Pop.pop={{ overshoot: 1.25 }}` | `Anim.intro(Pop.pop({ overshoot: 1.25 }))` | `(qualified)` |
| `animate:glide` | `Anim.animate(glide({}))` | `(<script>)` |

The same view in L3:

```roc
el("p", [Html.intro(Pop.pop({})), Html.outro(Anim.fade({}))], [text("Saved")])
el("li", [Html.animate(glide({}))], [text(it.title)])
```

`pop` is exact: 3 frames, the easing on the whole play. `glide` is sampled: 26 frames with `calc()` on the delta. The host binds `--boink-dx` and `--boink-dy` for each moved item. Tested forms of the same calls: `tests/boink/anim_user` (`spin`, `Spin.spin`, `twirl`, `wobble`) and `tests/parity/engines/engines_web.roc` (`swish`, `glide`).

## 11. One model for every platform (2026-12-19)

This section joins the keyframe timeline (row KT1 of `docs/BOINK_CONSOLIDATE.md`) and the mobile engine (`docs/MOBILE_ANIMATION_DESIGN.md`) with what is built. It is the design for 0.0.6. Where it differs from sections 2 to 10, this section is the newer one.

### 11.1 The model

An animation has a holder and a trigger. There are two holders and three triggers, and five of the six cells have one form each.

| Trigger | Held by the host: no Roc call for a frame; only how the element is drawn | Held by the model: one Roc call for a frame; any value |
|---|---|---|
| The tree changes: a block comes, goes or moves | `in:`, `out:`, `transition:`, `animate:` | none: a leaving block is frozen (4.2) |
| A value changes | html: a class or style hole with a CSS transition. Mobile: the attribute `pose` | `Motion.tween`, `Motion.spring` |
| The element is there: keyframes on a time line | html: a CSS animation. Mobile: `play:` | `Timeline` |

| Rule | Reason |
|---|---|
| Use the host column when the host can draw the change | No Roc call for a frame; it also plays when Roc is busy |
| Use the model column when a hole or the logic must read the value (a text, an SVG path, a canvas), or when the code must seek | Only Roc can format or use the value |
| One form for each cell and each frontend | No two ways to do one thing |
| On the web the CSS way stays the main path: Tailwind classes with the phase attributes (3.2), `transition-*` for a state, `animate-*` and `@keyframes` for a time line | Section 0. The directives are the second path there. `play:` and `pose` are refused: CSS does all of both |

### 11.2 Names

| Name | Where | Meaning | State |
|---|---|---|---|
| `Motion` | core | A value in the model that moves: `tween`, `spring`; `to`, `set`, `step`, `moving`, `value` | built |
| `Timeline` | core | A play head in the model, with `repeat` and `alternate`: `play`, `reverse`, `seek`, `stop`, and the `step`, `moving` and `value` of `Motion`. Its keys are in the view. Not a kind of `Motion`: each app with a tween would pay 1.9 KB | KT1, row K4, after 0.0.6 |
| `in:`, `out:`, `transition:`, `animate:` | every engine | Plays at a change of the tree | built |
| `play:` | mobile | A `keyframes` spec that begins when its element mounts and ends with it. `repeat` (a count, or forever) and `alternate`. DVUI (`dvui.Tween`) and macOS (`MacAnim`) have it too. The web and Blitz refuse it | KT1, rows K2, K3, K5 and K6 |
| `pose` | mobile | The drawn state of an element (opacity, offset, scale, rotation) with a timing. The host plays each change | 0.0.6 |

The word "motion" always means the model-held value. That is why the mobile attribute is `pose`. DVUI has an older attribute `motion` (`Style.Motion`: the kind of a dvui transition); it keeps its meaning.

`repeat` and `alternate` are one vocabulary: the same two words in `Timeline`, on a `MobileAnim` for `play:` (`.repeat(n)`, `.forever()`, `.alternate()`) and on the wire (`repeat=N`, `repeat=forever`, `alternate=1`, fields of a `keyframes` spec in the attribute `data-boink-play`). A pass counts one: `repeat=2` with `alternate` plays forward, then back. CSS, SwiftUI and Compose count the same way.

### 11.3 Features by platform

"Built" is the state of 0.0.5. "0.0.6" names the row. "K1" to "K6" are the rows of KT1 (`docs/KEYFRAMES_DESIGN.md` 4). "Refused" gives the text of the boink error.

| Feature | Web | Blitz | DVUI | macOS | Android | iOS |
|---|---|---|---|---|---|---|
| `in:`, `out:`, `transition:` | built (`html.Anim`, WAAPI) | built (Stylo keyframes) | built (`dvui.Tween`) | built (`MacAnim`, Core Animation) | 0.0.6: AN5 to AN7. In 0.0.5 only a linear fade at LEAVE | 0.0.6: the replay app in a simulator (AN9, AN10). A live app: later |
| `animate:flip` | built | built | built | built | 0.0.6 | started in the replay app; a live app: later |
| Spring timing in a spec | later (a CSS `linear()` easing can carry it) | later | later | built (MAA4b) | 0.0.6 | 0.0.6, replay app |
| A state: host-held | CSS transition, the main path. `pose` is refused (REFUSED ATTRIBUTE, `<tag pose>`: ...): "the html targets a state with CSS. Put the values in `class` or `style` and add a transition." | as the web | later. `pose` is refused: "the dvui target has no state animation. Hold a `Motion.tween` in the model." | later. `pose` is refused: "the macOS target has no state animation. Use `in:` and `out:` on an `{#if}`." | 0.0.6: `pose` | 0.0.6, replay app |
| `play:` | refused (K1): "the html targets play keyframes with CSS. Use `animate-*` in `class`, or `@keyframes` in your stylesheet." | as the web | built (K6) | built (K5) | built (K2) | built (K3), in the Swift core and the replay app |
| `Motion.tween`, `Motion.spring` with a frame subscription | built | built | later: no `frame` subscription | later | later. `<boink:frame>` is refused: "the mobile targets have no frame subscription. Use `pose` for a state." | as Android |
| `Timeline` | K4 | K4 | later, with the subscription | later | later | later |
| Kinds of one platform | `css`, `blur`, `draw`, `crossfade`, `slide` | as the web | `slide` by size | `row_fade`, `row_slide`, `row_gap`, `swap`, `disclose` | `per_os`; extension attributes | `per_os`; extension attributes |
| Reduced motion | the app's CSS; built-ins instant unless `always` | as the web | no play unless `always` | no play, or a fade for a slide, unless `always` | animator scale 0: no play unless `always` | Reduce Motion: no play unless `always` |
| Overlap of plays | the CSS engine | the CSS engine | reverse from the drawn value (`turn`; defect D3, AN13) | as DVUI (AN13) | plays blend, as SwiftUI (`MOBILE_ANIMATION_DESIGN.md` 6.1) | SwiftUI blends (measured, `MOBILE_ANIMATION_DESIGN.md` 3.3) |

A kind of another platform is refused with the texts that the schemas already have (`packages/*/boink.zon`, `.refused`). New in 0.0.6 on mobile: `slide` ("`slide` changes the layout on the web. The mobile hosts do not animate a size. Use `fly` or `scale`.").

### 11.4 What the engines share

| Part | Shared by | Where |
|---|---|---|
| Wire grammar `kind (name=value)* [always] [global]` | every engine | `core.AnimSpec` |
| Ops INTRO, LEAVE, REVIVE, FLIP and `left` | every host | section 4 |
| Spec parser, Bezier, spring | Android, iOS, the macOS test host | `hostlib/anim/` |
| Player | web and Blitz: the CSS engine. Each other host: its own, on its toolkit | 5, 10.1 |

Each engine keeps its own type (`Anim`, `Tween`, `MacAnim`, `MobileAnim`), as `docs/ANIMATION_ENGINES.md` 2.2 decided. `play:` adds one attach function and three calls (`repeat`, `forever`, `alternate`) to `MobileAnim` only. `pose` adds one type and one typed attribute to `MobileAnim` only.

### 11.5 The design of KT1

The first design file of KT1 is lost. The new design is `docs/KEYFRAMES_DESIGN.md` (2026-12-20). Its section 6 lists each point where it differs from the first text of this section, and its section 5 has the questions. The user decided them on 2026-12-20 as recommended (Q1 to Q4), so the tables above are decided. The rows K1 to K6 are built: `play:` is refused on the web and Blitz with the texts of 11.3 (`refused_directives` of the schema). DVUI, macOS, Android and iOS play it.

| Item of the row KT1 | Now |
|---|---|
| `play:` on every engine | on DVUI, macOS, Android and iOS; the web and Blitz refuse it and name the way to use |
| `Motion.keys` (pure in keys and time; `play`, `reverse`, `seek`, `stop`) | the same calls on `core.Timeline`, after 0.0.6 |
| `Html.motion` | dropped |
| Reduced motion: the end state, or no play for forever, unless `always` | `play:` shows the own state unless `always`. A `Timeline` is the app's choice, as `Motion.tween` |
| macOS: `CAKeyframeAnimation` and `CAAnimationGroup` | later (K5); one `CAKeyframeAnimation` for each key path, as the player has, with no group |

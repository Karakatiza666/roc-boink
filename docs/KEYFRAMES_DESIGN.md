# Keyframes on a time line: design (row KT1)

> Note (0.0.8): `<script module>` in this document is `<script public>` now, and the names that boink reads (`init!` and others) can stand in `<script>`. See [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md).

Status: accepted by the user on 2026-12-20 (Q1 to Q4 as recommended). In 0.0.6: native `<progress>` on mobile, then K1 (built: the refusals) and K2 (built: `play:` on Android). K3 to K6 (`core.Timeline` is K4) are built too. Designed against 6e5dc8d5. The general model is `docs/ANIMATION_DESIGN.md` 11. The first design file of KT1 is lost, so this is a new design; section 6 lists what was decided anew.

Labels: [measured] built or run in a prototype for this design. [source] read in this repository. [docs] read in vendor pages for `docs/MOBILE_ANIMATION_DESIGN.md`. [inferred] not checked.

## 0. Answer

| Part | Is it worth its cost? |
|---|---|
| `play:` on the web and Blitz | No. CSS does all of it: start, end, repeat, alternate, reduced motion, server render. In `runtime.js` it costs every app 641 B raw and 115 B Brotli [measured]. It is refused, with a text that names the CSS way |
| `play:` on Android and iOS | Yes, small. There is no CSS, no repeated animation and no `progress` element there. The wire and the parser are built |
| `play:` on macOS and DVUI | Not in 0.0.6 (refused then, with a text). Built later (K5, K6) |
| A time line in the model (`core.Timeline`) | A little. Only a view that reads, seeks or reverses the time needs it. It is cheap: pure Roc, no host code, 0 B for other apps, 2.0 KB of wasm in an app that uses it [measured] |
| `Html.motion` | No. It saves part of one line. It is dropped |

What `play:` adds to `in:` is only the repeat, the alternate, and the play at the first mount of the app. Keyframes that play once when an element comes are `in:` with `keyframes`, and they are built.

## 1. What the author writes

### 1.1 Which word

| The wish | Web, Blitz | Android, iOS |
|---|---|---|
| A loop while an element is there (pulse, skeleton, spinner) | CSS: `animate-*`, `@keyframes` | `play:` |
| Keyframes once when an element comes | `in:` with `keyframes`, or CSS | `in:` with `keyframes` (built) |
| Keyframes once at each event (a shake) | `{#key n}` around it, with CSS or `in:` | `{#key n}` with `in:` (built) |
| A change between two states | a CSS transition | `pose` (built) |
| A text, an SVG path or a canvas that follows a time line; seek, reverse, stop | `Timeline` | later: the mobile targets have no frame subscription |

### 1.2 `play:`

| Form | Meaning |
|---|---|
| `play:K`, `play:K={{ ... }}` | K is a kind of `MobileAnim` or your own function, as for `in:`. Plays when the element is made, and ends with it |
| `\|forever` | passes until the element goes |
| `\|alternate` | each second pass plays back |
| `\|always` | also plays under reduced motion |
| `.repeat(n)`, `.forever()`, `.alternate()` on a `MobileAnim` | the same in your own function. `n` is at least 1. A pass counts one, also a pass back |

These are calls on the value, as `.stagger(ms)` is, not new options of `keyframes`: then they work on every kind and on both parts of a `per_os`. Wire: `keyframes duration=800 delay=0 easing=linear repeat=forever alternate=1 frames=...` in the static attribute `data-boink-play`. No new word for the parser.

### 1.3 `Timeline`

`Timeline` is a play head in the model. The tracks are not in the model: they are constants of the view, read at the play head.

| Call | Meaning |
|---|---|
| `Timeline.new({ duration, repeat, alternate })` | `duration` ms of a pass (400), `repeat` `Times(n)` or `Forever` (`Times(1)`), `alternate` (false). It stands at 0 |
| `t.play()`, `t.reverse()` | goes on from the play head, forward or back. `play` at the end starts at 0; `reverse` at 0 starts at the end. `reverse` at 0 of a `Forever` does nothing |
| `t.seek(ms)` | sets the play head; when it moves, it goes on from there |
| `t.stop()`, `t.finish()` | stays here; goes to the end and settles (0 for `Forever`) |
| `t.step(now)`, `t.moving()` | as `Motion` |
| `t.head()`, `t.value()` | ms from the start of the first pass; the place in the pass, 0 to 1 |
| `t.keys([(0, 0.0), (0.5, 8.0)])` | the number of a track: (place, value), linear between two keys, constant before the first and after the last |
| `t.eased(CubicOut, [...])` | the same, with the easing on each segment |

### 1.4 Uses

All examples below were emitted by boink and passed `roc check`; the `play:` one with a prototype of the words, 1.4.3 and 1.4.4 with a prototype of `Timeline`, and those two also as release wasm builds [measured]. Where `init!` is not shown, it gives the first values and nothing else.

1.4.1 Loading text on the web. Right tool: CSS alone. `pulse` is Tailwind's.

```html
<script lang="roc">
Model : { busy : Bool }
</script>

{#if busy}
	<p out:fade><span class="animate-pulse motion-reduce:animate-none">Loading</span></p>
{:else}
	<p in:fade>Ready</p>
{/if}
```

1.4.2 Recording mark, spinner and skeleton on a phone. Right tool: `play:`.

```html
<script lang="roc">
Model : { recording : Bool, sending : Bool }

pulse : {} -> MobileAnim
pulse = |{}| MobileAnim.between({ duration: 800, timing: Curve(EaseInOut), closed: {}, open: { opacity: 0.4 } }).forever().alternate()

turn : {} -> MobileAnim
turn = |{}| MobileAnim.keyframes({ duration: 900, frames: [(0, {}), (1, { rotate: 360 })] }).forever()
</script>

<column spacing={8}>
	<button onclick={|_| recording = !recording}>Record</button>
	{#if recording}
		<row out:fade><text play:pulse aria-label="Recording">●</text><text>0:12</text></row>
	{/if}
	{#if sending}<image asset="spinner" play:turn|always aria-label="Sending" />{/if}
	<text play:fade|forever|alternate={{ duration: 800 }}>Loading</text>
</column>
```

| What a phone can do without `play:` | Why it is not enough |
|---|---|
| `<boink:every ms="800" on={\|_\| dim = !dim} />` and `pose={at(dim)}`. It compiles today [measured] | A Roc call every 800 ms. Under reduced motion the `pose` jumps, so the text blinks, and the mobile targets have no media feature to ask for reduced motion |
| A native busy indicator (`CircularProgressIndicator`, `ProgressView`) | It is the better spinner: native look and accessibility. Boink has it on mobile as `<progress indeterminate />` ([GUIDE](GUIDE.md#busy-and-progress-progress-on-a-phone)). It does not give a pulse or a skeleton. See Q4 |

1.4.3 A chart that draws itself, with a scrubber. Right tool: `Timeline`. CSS can draw the path, but not count the text or follow the slider.

```html
<script lang="roc">
import core.Ctx
import core.Timeline

Model : { show : Timeline }

whole : F64 -> Str
whole = |v| (F64.round_to_i64_try(v) ?? 0).to_str()

line : Timeline -> Str
line = |t| whole(t.eased(CubicOut, [(0, 300.0), (0.6, 0.0)]))

dot : Timeline -> Str
dot = |t| whole(t.keys([(0.5, 0.0), (0.7, 8.0), (1, 5.0)]))

total : Timeline -> Str
total = |t| whole(t.eased(QuadOut, [(0.2, 0.0), (1, 1280.0)]))
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { show: Timeline.new({ duration: 3000 }).play() }
</script>

<section>
	{#if show.moving()}<boink:frame on={|t| show = show.step(t)} />{/if}
	<svg viewBox="0 0 300 100">
		<path d="M0 90 L100 40 L200 60 L300 10" fill="none" stroke="currentColor" stroke-dasharray="300" stroke-dashoffset={line(show)} />
		<circle cx="300" cy="10" r={dot(show)} />
	</svg>
	<p>{total(show)} visitors</p>
	<input type="range" min="0" max="3000" value={whole(show.head())} oninput={|e| show = show.stop().seek(F64.from_str(e) ?? 0.0)} />
	<button onclick={|_| show = show.play()}>Play</button>
	<button onclick={|_| show = show.reverse()}>Back</button>
	<button onclick={|_| show = show.stop()}>Stop</button>
</section>
```

1.4.4 A breathing guide. Right tool: `Timeline`, because the word follows the time. The scripts are as in 1.4.3, with `breath: Timeline.new({ duration: 12000, repeat: Times(5) })`.

```html
<section>
	<boink:media feature="prefers-reduced-motion" on={|v| calm = v == "reduce"} />
	{#if breath.moving()}<boink:frame on={|t| breath = breath.step(t)} />{/if}
	{#if !calm}<div class="disc" style={size(breath)}></div>{/if}
	<p aria-live="polite">{word(breath)}</p>
	<button onclick={|_| breath = if breath.moving() breath.stop() else breath.play()}>{if breath.moving() "Pause" else "Start"}</button>
</section>
```

Here `size` is `"scale: ${t.eased(SineInOut, [(0, 1.0), (0.33, 1.5), (0.5, 1.5), (1, 1.0)]).to_str()}"`, and `word` compares `t.value()` with 0.33 and 0.5.

1.4.5 A shake for a wrong code. Right tool: neither. `in:` with `keyframes` does it today, on every target.

```html
<script lang="roc">
Model : { tries : U64 }

shake : {} -> MobileAnim
shake = |{}| MobileAnim.keyframes({ duration: 300, frames: [(0.2, { dx: -6 }), (0.4, { dx: 6 }), (0.6, { dx: -6 }), (0.8, { dx: 6 })] })
</script>

{#key tries}
	{#if tries > 0}<text in:shake|global color={Error}>Wrong code</text>{/if}
{/key}
```

## 2. Semantics

| Case | `play:` (mobile) | CSS (web, Blitz) | `Timeline` (web, Blitz) |
|---|---|---|---|
| Start | The first frame after the batch that made the element. Also at the first mount of the app, in a lazy row and in an await part, where `in:` does not play | The first style of the element | The first frame after `play`, `reverse` or `seek` |
| Delay | Once, before the first pass. In it the element has its own state. `.stagger(ms)` counts as for `in:` | `animation-delay`, the same | None: start the track later |
| Count | `.repeat(n)`: n passes; a pass back counts one. `repeat=2 alternate=1` ends where it began | `animation-iteration-count`, the same | `Times(n)`, the same |
| End | The own state of the element (no fill) | The same, with no `animation-fill-mode` | The value of the last pass stays; `moving()` is false |
| Duration 0 | Does not play, one log line. Else a forever loop has no end in one frame | No play | 1 ms is the least |
| Spring | Plays only with no `repeat` and no `alternate`. Else it does not play, one log line | - | - |
| Reduced motion | No play: the own state. With `always` it plays | The class `motion-reduce:animate-none` | The app decides, as for `Motion.tween`: the media feature, then `finish()` in place of `play()` |
| Reduced motion changes while it plays | On: the plays without `always` stop. Off: a forever play starts at pass 1; a finite one does not come back | The media query | As above |
| The element leaves while it plays | It goes on until the element is removed. An exit never waits for it. It ends with REMOVE | An infinite animation does not hold an exit. A finite one does, for at most 10 s [source: `settle`, `blitzview.rs`] | A leaving block is frozen: its holes keep their values |
| REVIVE | The play does not start again | The same | - |
| With `in:`, `out:`, `pose` | A layer of its own. Opacities and scales multiply, offsets and angles add. No play stops another, so the blend of the plays that overlap on one layer (Q4 of the mobile design) does not touch it | Web: a play of `in:` covers a CSS animation of the same property. Blitz: `in:` writes the inline `animation`, so the loop of the class stops and starts again [source: `write_anim`]. Put the loop on an inner element, as in 1.4.1 | - |
| A `play:` value that changes | It cannot: the value is a constant, and boink refuses one that reads the model (DIRECTIVE) [measured]. Make the element again with `{#if}` or `{#key}`, or use `pose` | A class hole: CSS starts and stops it | The model |
| Made in the background, or under reduced motion | A forever play starts when the app is in front, or when the setting goes off. A finite one does not play | - | - |
| Duration scale that changes while it plays | It holds from the next frame on, with no jump | - | - |
| Hidden tab, background | At `onStop` and `.background` all plays stop. Back in front, a forever play starts at pass 1; a finite one does not come back | The browser's: time goes on, nothing is drawn | No frames come. At the next frame the head is where the clock says, so a finite one is at its end |
| Rotation of the phone | Goes on: the state is of the session | - | - |
| Server render, hydration | None on mobile | Starts with the HTML, before any script. Hydration keeps the nodes, so it does not start again | `init!` can call `play()`: the server draws the play head at 0, and it starts at the first frame after hydration [inferred] |
| Idle | While an element with a running `play:` is mounted, each frame is drawn. With none, no frame is asked for | The browser's. Blitz redraws while an animation runs | The subscription is mounted only while `moving()` |
| Plays in one batch | Each counts in the 256 of the mobile design. One over the limit does not play | - | - |

A `Forever` time line costs one Roc call for each frame as long as it is mounted. Use CSS or `play:` for a loop that nobody reads.

## 3. Engines

| Engine | `play:` | Refused with | `Timeline` | Cost |
|---|---|---|---|---|
| Web | refused | "the html targets play keyframes with CSS. Use `animate-*` in `class`, or `@keyframes` in your stylesheet." | built-in way: `<boink:frame>` | JS 0 B. With `play:` it would be 95,773 to 96,414 B raw (budget 96,512) and 24,752 to 24,867 B Brotli (budget 24,960), for every app [measured] |
| Blitz | refused | as the web | as the web | 0. Stylo plays infinite and alternating keyframes; `anim_mix.scm` has an infinite one [source] |
| DVUI | built (K6): a second list beside the plays of the player (`Loop` in `tween.zig`), started at the node's clone and ended at its free. `.repeat(n)`, `.forever()`, `.alternate()` on a `dvui.Tween` | a duration 0: one check line; DVUI has no spring | built (DV7): `<boink:frame>`, `Dvui.on_frame` | A forever play redraws the window at each frame; a finished or parked one asks for none. No stop in the background |
| macOS | additive layer animations of their own keys, `repeatCount` and `autoreverses` [built, K5] | a spring with `repeat`, a duration 0, a row, swap or disclose kind: one log line; `play:row_*`, `swap`, `disclose`, `flip`: a boink error | later, as DVUI | In `Anim.swift` and `anim_eval.zig`. The render server draws it, so the app has no frame work. Trap: with `autoreverses`, a `repeatCount` of Core Animation is a pass and its pass back, so it is n / 2 |
| Android | Compose: a fourth layer `play` in `Player.kt`. Its own clock on the frame clock of the player, and no `repeatable` of Compose: there the delay of a `tween` comes back in each pass, and a new duration scale does not reach a play that runs. One job steps all loops [built] | a spring with `repeat`, a duration 0: one log line | later; `<boink:frame>` is refused with the text that is there | About 160 lines of Kotlin. The `.so` does not change. Frame cost: in a release build on the emulator 1 loop takes 0.4 to 0.6 ms of the UI thread for a frame and 100 loops 1.4 to 1.6 ms; in a debug build 1.3 and 13 to 15 ms [measured, `cost` of `play.py`] |
| iOS | SwiftUI: a layer `play` with its own clock, as Android: a `TimelineView(.animation(paused:))`, the passes of the Core (`AnimSpec.pass`), eased with `UnitCurve` or `Spring`. No `repeatCount` or `repeatForever`: there `.delay` can come back in each pass, and a forever animation has no call that ends it [built] | as Android | later | About 170 lines of Swift in the core and the replay app |

"0 bytes for an app that does not use it" holds on the web and on Blitz for both parts, and in the Roc part of a mobile app. It does not hold for the Kotlin of the Android host: each app has the whole host.

| Size of `Timeline`, release wasm [measured] | Bytes |
|---|---|
| An app with one `Motion.tween`, before | 130,160 |
| The same, with `core.Timeline` in the package and not used | 130,160 |
| The same, with keys as a third kind inside `Motion` | 132,052 (+1,892) |
| The app of 1.4.3, with `Timeline` | 119,694 |
| The same, with empty `step`, `value` and tracks | 117,661 (`Timeline` is 2,033) |

So keys are a type of their own and not a third kind of `Motion`: each app with a tween or a spring would pay for them. A type inside `Motion` is no way out: its `step`, `value` and `moving` hide those of `Motion`, and the compiler reports "duplicate definition" [measured].

## 4. Rows

Each row needs the `fmt` gate. Size: S is below 150 lines with tests, M below 500. The old names KT1a to KT1h are not used, because their text is lost.

| Row | Content | Files | Gates | Mutants | Agent, size | Lost if it is cut |
|---|---|---|---|---|---|---|
| K1 | The word `play:` is refused with the texts of section 3 on html, Blitz, DVUI and macOS. A schema list `refused_directives`. Guide: "A loop on the web is CSS" (1.1, 1.4.1, 1.4.5, the rules of section 2 for exits and Blitz) | `zig/boink/src/{schema,gen}.zig`, `packages/{html,dvui,macos}/boink.zon`, `tests/boink/err_target_play`, `docs/GUIDE.md`, `docs/BOINK_SCHEMA.md`, `CHANGELOG.md` | `boink-test`, `boink-lsp-test-1` to `-3` | the refusal is not read; the html text for DVUI | Sonnet, S | An author who writes `play:` gets "there is no directive `play:`", with no hint. Nothing else |
| K2 (done) | `play:` on Android (with AN12): the calls and the directive of 1.2, the words in the wire header, an event for a new node with `data-boink-play`, the plan, the Compose layer, example, guide | `packages/mobile/{MobileAnim.roc,boink.zon,boink_mobile.h}`, `tests/mobile/{wire-v1.json,wire.lock}`, `host/core/.../{Anim,Mirror,Host}.kt`, `host/app/.../{Player,Views}.kt`, `tests/mobile/anim/play.cases`, `tests/android/{play.py,play_tpl}` (the device group `play`), `examples/android/motion`, `docs/GUIDE.md` | `mobile-check`, `mobile-mutants`, `mobile-parity`, `boink-test`, `android-batch-replay`, `android-apk`, `android-linux-test`, `android-device` on the emulator with the probe `idle` | an exit waits for a play; no stop at REMOVE; reduced motion ignored; a delay in each pass; a pass back not counted; a start again at REVIVE; no start after the background | Opus, M (the life of a play that never ends is new) | No loop on a phone other than the timer of 1.4.2. `repeat` and `alternate` stay parsed and not played |
| CUT LINE | This design recommends to stop here for 0.0.6 | | | | | |
| K3 (done) | `play:` in the Swift core and the replay app, with the same `play.cases` | `platforms/ios/host/{Core,App}`, `tests/ios/` | `ios-core-test`, the workflow `ios.yml` | as K2 | Opus, M, after AN10 is merged | Nothing that a user sees: there is no released iOS host. The text type-checks and the core writes one log line |
| K4 | `core.Timeline`, a recipe, one spec | `packages/core/{Timeline,main}.roc`, `tests/parity/timeline/`, `tests/parity/specs/timeline.scm`, `docs/RECIPES.md` | `test-roc`, `spec-web`, `spec-blitz-*`, `sizes` (no change) | `reverse` starts at the end and not at the head; `alternate` ignored; the last pass ends at 0; it moves on after the end | Sonnet, S (the prototype is about 120 lines of Roc) | Seek, reverse and repeat in the model. One pass forward works today: a linear `Motion.tween` and your own function of its value |
| K5 (done) | `play:` on macOS | `packages/macos/{MacAnim.roc,boink.zon}`, `platforms/macos/host/Anim.swift`, `engine/anim_eval.zig` | `macos-engine-test`, `macos-linux-spec`, the Mac CI | `repeatCount` not halved; reduced motion ignored | Opus, M | A pulse on macOS |
| K6 (done) | `play:` on DVUI | `packages/dvui/{Tween.roc,Dvui.roc,boink.zon}`, `platforms/dvui/host/{tween,tree}.zig`, `tests/dvui/{apps/play.roc,scripts/play.scm}` | `dvui-test-engine`, `spec-dvui-*` | an intro replaces the play; a window that stays awake after the end | Opus, M | A pulse or a busy mark on DVUI |

| Order | Reason |
|---|---|
| K1 before K2 | K1 is the smallest slice that stands alone. It names the decision, and no later row changes it on the web |
| K2 needs K1? | No. Without K1 the other targets say UNKNOWN DIRECTIVE, which is true |
| `play.cases` and not more lines in `registry.cases` | The Kotlin and the Swift core both run `registry.cases`. New lines there would make K3 a part of K2 |
| The two cores until K3 | The recording `tests/mobile/parity/motion` has a `play:`. Until K3 its `plays.jsonl` had no line of the layer `play`: the Kotlin check left these lines out, and the Swift check counted one log line. K3 took both exceptions away: the file has the line, and both cores give it |
| K3 to K6 | Each is alone. If there is time in 0.0.6, take K4 first: no host changes |

## 5. Questions for the user (decided 2026-12-20)

| # | Question | Recommendation | Decision |
|---|---|---|---|
| Q1 | May the web and Blitz refuse `play:` and point to CSS, as they do for `pose`? | Yes. It saves 641 B of JS in every app, and the CSS way also starts before the script and follows the browser's rules | Decided 2026-12-20: as recommended |
| Q2 | May keys in the model be a type of their own, `core.Timeline`, in place of `Motion.keys`, and come after 0.0.6? | Yes to both. As a kind of `Motion` they cost 1.9 KB in each app with a tween. No example in the repository needs them now | Decided 2026-12-20: as recommended |
| Q3 | Do macOS and DVUI get `play:` at all? | Not before an app asks. They refuse it with a text | Decided 2026-12-20: as recommended. Changed for 0.0.8: both have `play:` (K5, K6) |
| Q4 | Phones have no busy indicator. Is a native `<progress>` element wanted, and is it before K2? | Yes, as its own row. If only one of the two fits in 0.0.6, take `<progress>`: a busy state is the most frequent loop, and the native one is better than a turning image | Decided 2026-12-20: as recommended. Built in 0.0.6 |

## 6. What was decided anew, and dead ends

| Item | Section 11 before | Now |
|---|---|---|
| `play:` on the web and Blitz | the second path beside CSS, WAAPI | refused |
| `repeat`, `alternate` in Roc | options of `keyframes` | calls on the value, and modifiers of the directive |
| `Motion.keys` | a third kind of `Motion`, with the keys in the model | `core.Timeline`: a play head. The keys are in the view |
| `Html.motion` | mounts the frame subscription | dropped. `{#if t.moving()}<boink:frame ... />{/if}` is one line. The L3 form type-checks [measured] and can be a recipe |
| Reduced motion of keys in the model | the end state, or no play for forever, unless `always` | the app's choice with `finish()`: core does not know the setting, and `Motion.tween` has the same rule |

| Dead-end risk | Answer |
|---|---|
| `play:` is a loop and little more, because `in:` plays keyframes once. A later wish (a chain, a play at an event, a pause) does not fit in it | Do not let it grow. A value belongs to `pose`, an event to `{#key}`, seek to `Timeline` |
| Two native players more with the life of an endless play (background, reduced motion, removal) | One list of cases, `play.cases`, for both cores. K3 only when the iOS host is near |
| `Timeline` beside `Motion`: two types with the same `step` and `moving` | Accepted: the sizes in section 3. Both work in the same `{#if}` line |
| A `frame` subscription on mobile for `Timeline` | Not planned here. It would give a Roc call for each frame, against the rule of `docs/ANIMATION_DESIGN.md` 11.1 |

## 7. Not verified

| Item | Where |
|---|---|
| `play:` on a phone: the measurements are from the emulator | K2 |
| The frames of the own clock of iOS (`TimelineView`) | K3, in the simulator: the case `loop` of `tests/ios/cases.py` |
| `Timeline` in a browser and in Blitz: only the pure part ran (4 expects) and the builds passed | K4 |
| Blitz in a minimized window with a frame subscription | K4 |

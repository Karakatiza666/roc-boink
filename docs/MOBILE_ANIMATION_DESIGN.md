# The mobile animation engine: design

Status: design for 0.0.6, 2026-12-19, against 13ba617d (tag 0.0.5). Nothing here is built. Read first: `docs/ANIMATION_DESIGN.md` 4 and 10, `docs/ANIMATION_ENGINES.md` 2.

Labels: [source] read in the named file. [measured] run in a probe for this design. [docs] read in the linked vendor page. [inferred] reasoning, not checked.

## 0. Answer

Can one engine serve Android and iOS cleanly? Yes.

| Question | Answer |
|---|---|
| What is shared | The Roc API (`mobile.MobileAnim`), the `.boink` directives, the wire, and one Zig core (`hostlib/anim/`): parser, easing, springs, play state, interruption, stagger, reduced motion, completion |
| What each OS does | Four jobs: collect the marked nodes of a record, report old places, give a frame time, put 8 numbers on a view. Also layout, accessibility and focus of a node that leaves |
| The seam | The C header `boink_anim.h` (section 2). In: spec texts, marks, places, a time. Out: 8 floats for each animated node, and the blocks whose exit ended |
| Why it is clean | An animation here changes only opacity, translation, scale and rotation. Both toolkits have these as layer properties that cause no layout. A spring is the same equation on both. No OS animation object is in the contract |
| Recommended form | (a) A shared Zig core that samples values, with a thin driver for each OS |
| What it gives up | On iOS, native SwiftUI animations continue when the main thread is busy, and V1 plays do not. Section 2.4 has the way back. Compose has no such advantage to lose |
| What is not proven | No iOS host exists, so the iOS half is design only until row AN10 plays on a simulator |

What "Skip-based" means here: the design took the idea of one view source for two native toolkits from Skip. There is no Skip code or Skip library in the repository or in the APK [source: `platforms/android/UPSTREAM.md`, `PLAN.md` 2]. The Android host is our Kotlin on Compose. The iOS host will be our Swift on SwiftUI. So "Skip-based" puts no limit on the engine. Skip is a useful warning, though: it maps SwiftUI animations onto Compose ones, and [its documentation](https://skip.dev/docs/modules/skip-ui/) says that many SwiftUI springs become the `EaseInOutBack` easing, because a Compose spring takes no duration, no delay and no repeat [docs]. That is option (b) below.

## 1. Today

### 1.1 Android host

| Word or record | Type-checks | Plays | Evidence |
|---|---|---|---|
| `out:` / `transition:` at LEAVE | yes | Always a linear fade to 0 of the block's top nodes, for `duration + delay`. Frames, easing and the delay itself are ignored | `Views.kt` `common`, `Host.kt` `outro`, `Props.kt` `animMs` |
| `in:` / `transition:` at INTRO | yes | Nothing. `Applied.intros` has no reader | `Mirror.kt`, `Host.kt` `after` |
| REVIVE | - | Opacity jumps to 1 | `Host.kt` `after` |
| `animate:flip` at FLIP | yes | Nothing. `Applied.flips` has no reader | same |
| `\|always`, `\|global` | yes | Ignored. The time of an exit is the longest spec in the whole subtree, also when that spec is not global | `Host.kt` `after` |
| Reduced motion | - | Never: no product code sets `Host.reducedMotion` | search of `platforms/android/host` |

Defects found while reading. Rows in section 8 fix them.

| # | Defect | Effect | Row |
|---|---|---|---|
| D1 | `MainActivity` calls `withFrameMillis` in an endless loop | A frame callback and a main-thread post on each frame of an idle app [source; battery cost not measured] | AN5 |
| D2 | Only the top nodes of a leaving block are marked `leaving` | A button inside a leaving column still looks enabled, shows its ripple and is clickable for TalkBack. The engine drops its event | AN5 |
| D3 | Reversal at `p0 = 1 - p` is continuous only for a symmetric easing. `OutCubic` reversed at 25 % jumps from opacity 0.58 to 0.02 | [measured] with `anim_eval.zig`, the model of the macOS player. The DVUI player has the same rule [source]. The new core does not copy it (4.1). Fix of the old players: outside this milestone | AN2 |
| D4 | The schema text says that a lazy list "moves its rows itself". The host does not call [`Modifier.animateItem`](https://developer.android.com/develop/ui/compose/lists#item-animations), so rows jump | Wrong text | AN3 |

### 1.2 The other players

| Host | Player | Spec parser | Timing |
|---|---|---|---|
| macOS | `host/Anim.swift`, 891 lines, Core Animation | Swift | `CAKeyframeAnimation`, `CASpringAnimation` |
| macOS test host | `engine/anim_eval.zig`, 512 lines | Zig, a twin of the Swift one | Bezier and closed-form spring in Zig; the Mac run compares it with Core Animation |
| DVUI | `host/tween.zig` | Zig | samples for each frame |
| Web, Blitz | `runtime.js`, `motion.rs` | JS, Rust | the CSS engine |

Two facts from this table decide the design. `anim_eval.zig` already has the exact wire of `MobileAnim` and tested springs. And macOS shows the price of twins: each new kind (row, swap, disclose, spring) was written two times.

## 2. The engine

### 2.1 Options compared

| Criterion | (a) Zig core samples, thin drivers | (b) Shared spec, native animations | (c) Kotlin and Swift twins |
|---|---|---|---|
| Same motion on both | Yes, same code | No. [Compose `spring`](https://developer.android.com/develop/ui/compose/animation/customize) takes a damping ratio and a stiffness; SwiftUI and Core Animation take other forms. Interruption rules differ | Only where a vector looks |
| Cost for each frame | One native call. Desktop JVM: 0.01 us empty, 1.8 us for 20 plays, 8.7 us (Bezier) and 9.6 us (spring) for 100 plays [measured, x86-64, not ART]. A 120 Hz frame is 8333 us | None across JNI on Android; Compose computes in Kotlin | As (b) |
| Main thread busy, Android | Frames stop | Frames stop too: the Compose frame clock resumes coroutines from a [`Choreographer` callback](https://android.googlesource.com/platform/frameworks/support/+/refs/heads/androidx-main/compose/ui/ui/src/androidMain/kotlin/androidx/compose/ui/platform/AndroidUiFrameClock.android.kt) on the UI thread | As (b) |
| Main thread busy, iOS | Frames stop in V1 | Continue: ["SwiftUI animations run on a background thread in your app's process"](https://developer.apple.com/documentation/swiftui/unifying-your-app-s-animations); Core Animation plays in the [render server, a separate process](https://developer.apple.com/documentation/xcode/understanding-hitches-in-your-app) | As (b) |
| Exact end of an exit | Core clock, one rule | A completion callback for each API | Two rules |
| Code size | At most 44 KB more in the arm64 `.so` [measured: parser and sampler, ReleaseSmall, stripped; the `.so` is 1090 KB today] | Parser and mapper in each language | Largest source |
| Test without a device | All of it, on Linux | Only the mapping | Maths only |
| Work for a new kind | Zig once | Two mappings | Two players |

Decision: (a). Native springs would give no better curve: `CASpringAnimation` is the damped oscillator that `springAt` computes, and the Mac run compares the two. What a native spring gives is continuous velocity after a new target. The core does that too (4.1).

### 2.2 The seam

| Part | Core (Zig, shared) | Host (Kotlin, Swift) |
|---|---|---|
| Spec text | Parses, caches by text, says why a spec does not play | Passes each `data-boink-*` text and `motion` value once, keeps the id |
| INTRO, LEAVE, REVIVE | Own or global, `always`, reduced motion, which play starts, whether the exit is empty | Walks the range, gives each marked node with its spec ids and its block |
| FLIP | Keeps the old place, gives the multiplier `mx`, `my` | Records the drawn places before the batch; adds `mx * (old - new)` after layout |
| `motion` | Goes to the new state from the present value and velocity | Passes the new value |
| Clock | Owns begin, delay, end. A play begins at the first frame after its batch | Gives the frame time of the OS, asks for frames only while a play runs |
| Values | Composes state, enter or exit, and FLIP into 8 floats | Puts them on the layer; converts logical units to pixels |
| End | Lists blocks to give back; takes a block off the list if it revives | Calls `boink_engine_left` as its own turn |
| Never in the core | Views, layout, threads, accessibility, focus, the Boink engine | - |

The host walk is a plain tree walk with no decisions. The mirror already exists in each host, so the core keeps no second tree.

### 2.3 The C interface

`hostlib/anim/boink_anim.h`. Main thread only, except `boink_anim_at`. Android reaches it through `jni.zig`; Swift imports it.

| Entry | Meaning |
|---|---|
| `config(flags, time_scale)` | Reduced motion on or off; the time multiplier (Android's animator scale, 1 on iOS) |
| `spec(text, len) -> u32` | Id of a spec text; 0 when it does not play (one log line for each text) |
| `marks(kind, block, marks, n)` | One INTRO, LEAVE or REVIVE. A mark is node, in id, out id, node's block |
| `flip(node, spec, x, y)` | The node was drawn at x, y before the batch |
| `state(node, spec)` | A new `motion` value |
| `drop(node)` | The node went. Called for each removed handle, before that handle can be used again |
| `frame(now_ns, &count) -> values` | Moves the clock; gives node, flags and 8 floats for each animated node |
| `due(&count) -> blocks`, `take_left(block) -> bool` | Exits that ended; the host asks again just before `left`, and a revived block answers no |
| `active() -> bool` | Whether the host needs more frames |
| `finish()` | Every play goes to its end now (background) |
| `at(node, t_ns, &value)` | The value at any later time. Does not change state |
| `dump(buf)` | The plays as JSON, for tests |

The 8 floats are the fields of `MobileAnim.Frame`: opacity, dx, dy, mx, my, sx, sy, rotate. The drivers apply scale, then rotation, about the middle of the view, then translation. Both use physical x (no mirroring in right-to-left layouts).

### 2.4 The drivers

| Job | Android (Compose) | iOS (SwiftUI) |
|---|---|---|
| Frame time | `withFrameNanos`, in a loop that runs only while `active()` | `CADisplayLink`, paused while not `active()` |
| 120 Hz | Follows the display | Needs [`CADisableMinimumFrameDurationOnPhone`](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays) in `Info.plist` and `preferredFrameRateRange`; the system may still choose less [docs] |
| Put values on the view | The [`graphicsLayer` lambda](https://developer.android.com/develop/ui/compose/graphics/draw/modifiers): draw phase only, no new measure | `opacity`, `scaleEffect`, `rotationEffect`, `offset` |
| New place for FLIP | [`PlacementScope.coordinates`](https://developer.android.com/reference/kotlin/androidx/compose/ui/layout/Placeable.PlacementScope) in a layout modifier, then `placeWithLayer`, so the first frame is already correct [inferred, risk R1] | [`visualEffect`](https://developer.apple.com/documentation/swiftui/view/visualeffect(_:)), iOS 17: the closure gets the geometry and gives an offset. The closure is `@Sendable`, so it takes a copy of the values |
| Reduced motion | [`ValueAnimator.areAnimatorsEnabled()`](https://developer.android.com/reference/android/animation/ValueAnimator#areAnimatorsEnabled()) (API 26), read again in `onStart`; [scale and listener](https://developer.android.com/reference/android/animation/ValueAnimator#registerDurationScaleChangeListener(android.animation.ValueAnimator.DurationScaleChangeListener)) from API 33. Battery Saver also turns it off [docs] | [`UIAccessibility.isReduceMotionEnabled`](https://developer.apple.com/documentation/uikit/uiaccessibility/isreducemotionenabled) and its change notification |

Off the main thread on iOS, later: SwiftUI's [`CustomAnimation`](https://developer.apple.com/documentation/swiftui/customanimation) (iOS 17) asks a type for the value at a time. `boink_anim_at` is that function. A UIKit driver could sample it ahead into a `CAKeyframeAnimation`. Either one changes only the iOS driver, not the core, the wire or the views. That is why `at` is in the interface from the start.

## 3. What the author writes

### 3.1 V1 and later

| Feature | Form | When | Reason |
|---|---|---|---|
| Enter, exit, both | `in:`, `out:`, `transition:` with `fade`, `fly`, `scale`, or your own function | V1 | The ops exist; only the player is missing |
| Keyframes and samples | `keyframes`, `between`, `custom` | V1 | `custom` is 26 samples, as `MacAnim.custom` |
| Springs | `timing: Spring({ mass, stiffness, damping })` on `fly`, `scale`, `between`, `motion` | V1 | The maths exists in Zig |
| Moves in a keyed each | `animate:flip` in a `<column>`, `<row>` or `<form>` | V1 | The FLIP op exists |
| State-driven value | `motion={{ ... }}`, a new attribute | V1 | Today a mobile view has no way to animate a change of state: there is no CSS, and the mobile schema has no frame subscription for `core.Motion` |
| Stagger | `.stagger(ms)` | V1 | The directive value cannot read the item index, so only the engine can do it. Small |
| A different animation for each OS | `MobileAnim.per_os({ android, ios })` | V1 | Keeps one view (section 5) |
| Screen change in the app | `{#match screen}` with `in:` and `out:` | V1 | Works with exits out of the flow (4.2) |
| Enter and exit of rows in `<list>`, lazy or not | `in:`, `out:` on the row | V1 | Engine rules MC4 and MC4b already stop plays caused by scrolling |
| Moves of rows in `<list>` | - | later | A row outside the view has no old place, and an exiting row sits inside its neighbour's item (`Lazy.kt`). Boink refuses it today; keep that, with correct text (D4) |
| Router transitions, forward and back | - | later | The Android host has no `boink.nav` handling and no Back hook [source]. Direction needs the router |
| Gesture velocity | - | later | The vocabulary has no drag event. The core's springs already take a start velocity |
| Size and color | - | later | Size needs layout on each frame; color needs the palette in the core |
| Shared elements, predictive back, sheets | - | later | No such elements yet |

### 3.2 Examples

```html
<script lang="roc">
Model : { open : Bool, items : List(Item), screen : [Home, Detail] }

## Your own animation: plain Roc that gives a MobileAnim.
pop : {} -> MobileAnim
pop = |{}| MobileAnim.between({ timing: Spring({ stiffness: 300, damping: 20 }), closed: { sx: 0.8, sy: 0.8, opacity: 0 } })
</script>

{#if open}
	<text in:pop out:fade={{ duration: 150 }}>Saved</text>
{/if}

<column>
	{#each items as it (it.id)}
		<row animate:flip={{ duration: 250 }} transition:fly={{ x: -40 }}><text>{it.title}</text></row>
	{/each}
</column>

<column motion={{ dy: if open 0 else 320, timing: Spring({}) }}><text>Sheet</text></column>

{#match screen}
	{:case Home}<column height={Fill} out:fly={{ x: -80 }} in:fade><text>Home</text></column>
	{:case Detail}<column height={Fill} transition:fly={{ x: 360 }}><text>Detail</text></column>
{/match}
```

The new Roc calls (`Spring`, `fly`, `per_os`, `stagger`, `State`) were written in a scratch copy of `MobileAnim.roc` and evaluated with `roc test` [measured]. The template was not compiled.

```roc
## The same calls without a template (L3), and a stagger.
row_anim = MobileAnim.fly({ y: 20 }).stagger(40)
Mobile.text([Mobile.Prop.one(MobileAnim.intro(row_anim))], [View.text("Row")])

## New in MobileAnim.roc; names and defaults as in MacAnim.roc.
Spring := { mass : Dec ?? 1, stiffness : Dec ?? 100, damping : Dec ?? 10 }
Timing : [Curve(Easing), Spring(Spring)]
State := { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0, duration : U64 ?? 300, timing : Timing ?? Spring({}) }
```

| Rule of `motion` | Reason |
|---|---|
| Presentation only: the layout does not change | Same cost and same result on both OSes |
| The first value applies with no play | As for `in:` at the first mount |
| It composes with `in:`, `out:` and `animate:`: opacities and scales multiply, offsets and angles add | Each can run without knowledge of the others |
| It reads the model like any attribute; one ATTR op for each change, no Roc call for each frame | Cost |

`slide` stays out of V1 and gets a refusal text. On macOS it only squeezes the layer; on the web it changes the layout. A mobile author would expect the second.

## 4. Semantics

### 4.1 Plays

| Case | Rule (the same on both OSes, in the core unless a host job is named) |
|---|---|
| Exit during an enter, or the reverse, same spec | The play goes from the present position to the other end, on the spec's full easing, with the time multiplied by the distance left. No delay. For a linear easing this is the rule of the other hosts; for other easings it has no jump (D3) |
| The same, with different `in:` and `out:` specs | The new play runs in full; the difference at the start fades out along its easing |
| A spring is interrupted | Each field keeps its value and its velocity |
| `motion` changes during its play | Curve: as "different specs". Spring: value and velocity kept |
| FLIP during a FLIP | The old place is where the item is drawn now |
| Revival during an exit | REVIVE reverses the plays of that block. A nested block that was leaving before continues to leave. With no `in:` spec, the node goes to its own state at once |
| Revival after the end, before `left` | `take_left` says no; no `left` goes to the engine |
| Parent removed during a child's exit | Parent has no exit: its REMOVE drops the child's plays, and a late `left` is a no-op in the engine (it gives 0). Parent has an exit: the child's plays continue inside it |
| An exit with nothing to play | `left` directly after the batch |
| End of an exit | When its last own or global play ends. The last values hold until REMOVE |
| Very long exit | Duration plus delay of an exit is at most 10 s (the guard time of the web host); a spring is at most 10 s |
| Reduced motion | No play, the end state at once, unless `always`. `motion` jumps. Same rule on both OSes |
| Android animator scale other than 0 and 1 | Delay, duration and spring time are multiplied, as [Compose does](https://developer.android.com/reference/kotlin/androidx/compose/ui/MotionDurationScale) |

### 4.2 Host behavior

| Case | Android | iOS |
|---|---|---|
| Rotation, configuration change | The Activity is new, the session and the core live on. Enter, exit and `motion` continue; FLIPs end, because the old places are not valid | The view is not created again. FLIPs end when the container's size changes |
| App in the background | `onStop`: `finish()`, then `left` for each exit. No frames after that | The same at scene phase `.background` |
| Layout during an exit | The node keeps its place until REMOVE, except in the next two rows | Same |
| Exit in a list with `animate:` | The node leaves the flow at its old place and size, and the neighbours move at once (as Svelte and the web host) | Same |
| Exit in a switch (`{#match}`, `{#if}` with `{:else}`, `{#key}`) while another branch enters | Also out of the flow, so the two screens overlap and do not stack. Taken from the SLOT kind `BOINK_SLOT_SWITCH`; AN6 checks which kinds `{:else}` and `{#key}` give | Same |
| Draw order out of the flow | Under the live nodes | Same |
| Touch during an exit | None, for the whole subtree; the touch goes to what is below (D2) | `allowsHitTesting(false)` |
| Touch during an enter, FLIP or `motion` | Allowed, where the node is drawn [inferred for both, device check] | Same |
| Accessibility during an exit | The subtree is hidden: [`hideFromAccessibility`](https://developer.android.com/reference/kotlin/androidx/compose/ui/semantics/package-summary) (ui 1.8) keeps it visible to tests | `accessibilityHidden(true)` |
| Focus during an exit | A focused field in the subtree loses focus at LEAVE and the keyboard closes. Revival does not give it back | Same, through `@FocusState` |
| Fade of a node whose child draws outside it | Compose clips to the bounds when opacity is below 1 [docs, `graphicsLayer` page] | No clip expected [inferred]. A known difference |

## 5. Animations of one OS

| Way | For | In a shared view |
|---|---|---|
| `per_os` | A different choice from the shared kinds | Compiles for both. Each host plays its own part. This is the normal way |
| Extension attribute, as `compose-ripple-color` today | A native effect that the shared fields cannot express | Boink error REFUSED ATTRIBUTE on the other OS, with the portable alternative. It goes in a shell of that OS |

```roc
## Android: a short rise with fade. iOS: a push from the right with a spring.
enter : {} -> MobileAnim
enter = |{}| MobileAnim.per_os({
	android: MobileAnim.fly({ y: 24, duration: 200 }),
	ios: MobileAnim.fly({ x: 390, opacity: 1, timing: Spring({ stiffness: 300, damping: 30 }) }),
})
```

| OS | Extension | Native API | The other OS | When |
|---|---|---|---|---|
| Android | `<button compose-ripple-color="primary">` | Material ripple | refused: use the native button feedback | built |
| Android | `<list compose-animate-items={True}>` | [`Modifier.animateItem`](https://developer.android.com/develop/ui/compose/lists#item-animations) | refused on iOS, until iOS rows move too; then it becomes a portable word | later |
| iOS | `<image ios-symbol="heart.fill" ios-symbol-effect={Bounce(likes)}>` | [`symbolEffect(_:options:value:)`](https://developer.apple.com/documentation/swiftui/view/symboleffect(_:options:value:)), iOS 17 | refused on Android: use `motion` on the image | with I2 |
| iOS | `ios-zoom` screen transition | SwiftUI navigation zoom transition (not verified) | refused | with the router |

Schema change: `mobileHost(name, refuse)` takes one `RefusedAttr`. It must take a list, and a list of refused directive arguments (`Refused` already has `prefix` and `arg`), so that each OS can lose more than one word. V1 needs only `per_os`, so this change waits for the first extension of the "later" rows.

## 6. The wire

Grammar: `AnimSpec` as it is. The wire version stays 1; refresh the lock in place.

| Addition | Wire | Notes |
|---|---|---|
| Spring | `keyframes delay=0 easing=spring(1,100,10) frames=...` | Byte-equal to `MacAnim`. No `duration=`. Frames 0 % and 100 % only |
| `fly`, `scale`, `custom` | `keyframes ...` | No new words; hosts have no code for them |
| Stagger | `stagger=40`, after `easing=`, only when not 0 | Delay plus 40 ms for each earlier mark of the same spec in the same batch; at most 20 steps |
| `per_os` | `os android=SPEC ios=SPEC`, each encoded with `AnimSpec.encode` | The core takes its own OS; `always` and `global` may follow. No nesting |
| Attribute `motion` on every element | `state duration=300 delay=0 easing=E frames=100%25{...}`; with a spring, no `duration=` | ATTR, or a static ATTRDEF. Empty is the own state |
| `boink_mobile.h` | `BOINK_MOBILE_ATTR_MOTION`, limits below, the words `stagger`, `os`, `state`; "MacAnim spec text" becomes "MobileAnim" | Vectors in `wire-v1.json` |

| Limit | Value | Over it |
|---|---|---|
| Duration, delay | u32 ms | the spec does not play |
| Exit time | 10 s | cut |
| Frames in a spec | 64 | does not play |
| A number in a spec | finite, at most 1e9 in size; mass and stiffness at least 1e-9 | does not play |
| The x values of a Bezier | 0 to 1, as in CSS | does not play |
| A spec text | 64 KB | does not play |
| Plays that one batch starts | 256 | the rest go to their end at once |

| Unknown | Core does | Reason |
|---|---|---|
| `name=value` field | ignores it | as `anim_eval.zig` and `Anim.swift` |
| Kind, easing, property or transform function | no play, one log line for each text; LEAVE is still given back | an exit never stops an app |
| A spec for an OS that is not in `os` | no play, no log | the author's choice |

A wrong spec never halts the session. This differs from a wrong color or length, which gives `WireError` today.

No change: `boink_engine.h`, the record layout, the op codes, the L1 engine. An app with no animation has the same bytes.

## 7. iOS in 0.0.6

### 7.1 What can be true without an iOS host

| Item | Without a host | Evidence |
|---|---|---|
| Core compiles for iOS | yes, from Linux | [measured] `anim_eval.zig` with a C interface builds for `aarch64-ios` and `aarch64-ios-simulator` with the pinned Zig 0.17.0, no SDK. Not linked and not run |
| Core gives the same numbers on iOS | yes, on a runner: link the vector program with the simulator SDK, run it with `xcrun simctl spawn` | Runner image `macos-15` has Xcode 26.3 and simulator runtimes 18.5 to 26.2 ([list](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md)) [docs]; the spawn is not tried |
| Shared views compile for iOS | yes | target `ios` exists in the schema |
| Swift mirror and marks | yes, on Linux too: Swift 6.3.3 is on this machine | The design had this as a SwiftPM package |
| A play is visible on iOS | no | needs views: 7.2 |
| A live Roc app on iOS | no | the pinned `roc build --help` has no iOS target, only `arm64mac`. Whether an `arm64mac` archive can link for iOS is not verified |
| Frame rate, touch feel on an iPhone | no | no iPhone |

### 7.2 The smallest slice that plays

A replay app: the recorded op batches of `tests/mobile/parity/*/turns.bin` drive a Swift mirror, SwiftUI views and the shared core. There is no Roc and no engine in it, so the missing Roc target does not block it.

| Row | Files | Size [estimate] |
|---|---|---|
| AN9 mirror | `platforms/ios/host/Replay/{Package.swift, Sources/{Batch,Node,Mirror,Props,Marks}.swift, Tests/}` | about 600 lines and tests |
| AN10 app | `platforms/ios/host/App/{ReplayApp,Views,AnimDriver}.swift`, `Info.plist`, `scripts/ios.sh`, a job in `ios.yml` | about 450 lines |

| Full I1 and I2 also need | Rows |
|---|---|
| A probe of the Roc archive for iOS | 1, and it may fail |
| `platforms/ios/{main,Host,Worker}.roc`, glue, `engine/root.zig`, Darwin fiber and guard on iOS, build steps | 2 |
| `Host.swift`: turns, timers, lifecycle, storage, network | 2 |
| All controls, keyboard, focus, lazy lists, device and simulator tests | 3 |

Recommendation: the replay slice belongs in 0.0.6, after the Android rows, as the last rows. It is the only thing that proves the seam on the second OS while the seam is still cheap to change. The other 8 rows do not belong in 0.0.6. If the slice is late, release Android with AN8 (the core runs on iOS) and say that iOS has no host.

## 8. Plan

All rows need the standard `fmt` gate. Sonnet rows have a complete contract above. Opus rows have a design risk left.

| Row | Content | Files | Gate | After | Agent |
|---|---|---|---|---|---|
| AN2 | The core and its vectors. `anim_eval.zig` takes parser, Bezier and spring from it and keeps only `row`, `swap`, `disclose` | `hostlib/anim/{root,spec,curve,play}.zig`, `boink_anim.h`, `platforms/macos/engine/anim_eval.zig`, `tests/mobile/anim/vectors.json`, `build.zig` | new `anim-test`; `macos-engine-test`; the macOS steps and specs on Linux | - | Opus |
| AN3 | Roc API, schema, wire | `packages/mobile/{MobileAnim.roc,boink.zon,boink_mobile.h}`, `tests/mobile/{wire-v1.json,wire.lock,mutants.py}`, `tests/boink/target_mobile*` and a new `target_mobile_anim` | `mobile-check`, `mobile-mutants`, `mobile-parity`, `boink-test` | AN2 for the words | Sonnet |
| AN4 | JNI and the Kotlin session: marks, frame, due. Remove `Play`, `outro`, `animMs` | `platforms/android/engine/{jni,jni_test}.zig`, `host/core/.../{Anim,BoinkEngine,Host,Mirror,Props,Wire}.kt`, `AnimTest.kt`, `DisposalTest.kt`, `build.zig` | `android-batch-replay`, `android-engine-test`, `android-apk` (new size limits) | AN2, AN3 | Sonnet |
| AN5 | Android driver: layer values, frames only while active, reduced motion, no input, no accessibility, focus | `host/app/.../{Views,MainActivity}.kt` | `android-batch-replay` (compile), `android-apk`; then AN7 on a device | AN4 | Sonnet |
| AN6 | FLIP places and exits out of the flow in Compose | `host/app/.../{Views,Motion}.kt`, `host/core/.../Anim.kt` | as AN5 | AN5 | Opus |
| AN7 | Example, corpus, device checks | `examples/android/motion_tpl/`, `tests/android/{motion.steps,motion.out,device.py}`, `tests/mobile/parity/motion/`, `build.zig` | `android-linux-test`, `mobile-parity`, `android-device` on the emulator | AN6 | Sonnet |
| AN8 | The core on an iOS simulator | `.github/workflows/ios.yml`, `scripts/ios-anim.sh`, `hostlib/anim/vectors_main.zig`, `build.zig` | the workflow run; `zig build anim-ios` on Linux compiles | AN2 | Sonnet |
| AN9 | Swift mirror and marks | section 7.2 | `swift test` on Linux; the runner | AN4, AN7 | Sonnet |
| AN10 | SwiftUI views and driver, replay app | section 7.2 | simulator run in `ios.yml` | AN8, AN9 | Opus |
| AN11 | User docs, refusal texts, CHANGELOG | `docs/ANIMATION_DESIGN.md` 10, `docs/BOINK_SCHEMA.md`, `CHANGELOG.md`, `PLAN.md` | docs checks | AN7, AN10 | Sonnet |

AN2 and AN3 can run together when the words of section 6 are fixed. AN8 can run beside AN4.

### 8.1 Risks

| # | Risk | Answer |
|---|---|---|
| R1 | Compose draws one frame at the new place before the FLIP offset applies | AN6 begins with a probe on the emulator: frame-by-frame capture of one move. If the placement block fails, place the items in a Boink `Layout` that knows both places |
| R2 | Wrapping a container to take a node out of the flow makes its children lose state | Wrap each container that can hold such a node from its first composition. Edit state already lives outside composition. Check: type in a field, then remove a sibling |
| R3 | Roc turns on the main thread make a frame late | Same for all Compose motion. Plays use time, not frame counts, so they end on time |
| R4 | SwiftUI publishes values too slowly for many nodes | Measure in AN10 with 100 plays; the way out is 2.4 |

## 9. Tests

| Layer | Test | Runs on | Mutants that it must kill |
|---|---|---|---|
| Vectors | `vectors.json`: spec, time, side, 8 values, or the reason for no play | Zig on Linux; simulator (AN8) | swap `x1` and `y1` of the Bezier; spring damping times 2; own state missing at 100 %; `always` read as `global` |
| Play state | Scripted marks and times, compared with `dump` | Zig on Linux | reversal with `1 - p` (D3) on `OutCubic`; delay kept after an interruption; velocity dropped for a spring; stagger index not reset for a new batch |
| Completion | Last of two plays gives one `left`; empty exit; revival after the end; `drop`, then a new node with the same handle | Zig, JVM | `left` at the first end; `take_left` always yes; `drop` does nothing |
| Own and global | A nested spec without `global` does not make the exit longer | Zig, JVM | own test removed |
| JVM session | `AnimTest.kt` with the real core through JNI: the `motion` corpus, fixed frame times, the `dump` of each frame against `plays.jsonl` | `android-batch-replay` | LEAVE marks not sent; FLIP places not sent; `finish()` not called in `stop` |
| Parity | The Swift mirror on the same corpus gives the same `plays.jsonl` bytes. The places come from a fixture file, because there is no layout | Linux, runner | one host skips nested marks |
| Roc and boink | Expects for each word; goldens for both targets; `per_os`; refusals | `mobile-check`, `boink-test` | default of a spring field; `stagger=0` written |
| Device | Items below | emulator, then Pixel 8 Pro | driver ignores `dy`; frame loop does not stop; reduced motion not read |

| Device item | Check |
|---|---|
| enter, exit | A probe line has the layer values at two times; they are in the range that the core gives |
| flip | The first frame after the batch draws the item at its old place (R1) |
| reverse | Tap two times within the play: no step larger than the speed allows |
| idle | No frame callback in 2 s after the last play (D1) |
| inert | A tap on a button in a leaving column sends nothing; `uiautomator dump` does not show it as clickable |
| reduced motion | `settings put global animator_duration_scale 0`: the exit ends at once; `always` plays |
| rotation, background | During an exit: one `left`, no node stays |

Not covered by a test: how the motion looks, 120 Hz on an iPhone, VoiceOver on a device.

## 10. Questions for the user

| # | Question | Recommendation |
|---|---|---|
| Q1 | Does the iOS replay slice (AN9, AN10: an app that plays recorded screens in a simulator, not a live app) go into 0.0.6? | Yes, last in the order, and not a release blocker. A live iOS app (about 8 more rows, with a possible Roc blocker) is a later milestone |
| Q2 | May the iOS minimum be iOS 17, and not iOS 16 as in `DESIGN-mobile-vocabulary.md`? | Yes. `visualEffect` (FLIP), `CustomAnimation` (the off-main way back) and symbol effects all need 17. iOS 16 needs a second FLIP method |
| Q3 | Does the new attribute `motion` (state-driven animation) go into V1? | Yes. Without it, a view can animate only what comes, goes or moves |

## 11. Not verified

| Item | Where it is checked |
|---|---|
| JNI and sampling cost on ART on the phone (measured only on a desktop JVM) | AN7 |
| `PlacementScope.coordinates` with `placeWithLayer` gives a correct first frame | AN6, R1 |
| Hit testing follows the layer transform on both OSes | AN7, AN10 |
| `simctl spawn` of a plain Zig program on the runner | AN8 |
| Clip of a fade on SwiftUI; the SwiftUI zoom transition; the name of the Reduce Motion change notification | AN10 |
| A Roc `arm64mac` archive in an iOS link | the I1 probe |
| Battery cost of D1 | not planned; the fix does not depend on it |

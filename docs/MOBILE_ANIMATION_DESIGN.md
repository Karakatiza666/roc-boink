# The mobile animation engine: design

Status: design for 0.0.6, revised 2026-12-19, against 13ba617d (tag 0.0.5). The parser, the curves and the C entry (`boink_anim_parse`, `boink_anim_reason`) are built (rows AN2 and AN3). The SwiftUI player and the replay app are built and measured in the simulator (row AN10); one shared rule does not hold there: see Q4 in section 12. The general model for all platforms is `docs/ANIMATION_DESIGN.md` 11. Read first: `docs/ANIMATION_DESIGN.md` 4 and 11, `docs/ANIMATION_ENGINES.md` 2.

Labels: [source] read in the named file. [measured] run in a probe for this design, or in row AN2. [AN10] measured in the simulator, iOS 18.5 and 26.2 (section 11.2). [docs] read in the linked vendor page on 2026-12-19. [inferred] reasoning, not checked.

## 0. Answer

Is it one engine for Android and iOS? For the author: yes, fully. For the playback code: no. Each OS has its own small player on the animation API of its toolkit. This follows from the decision that iOS plays with SwiftUI.

| Part | Shared | How |
|---|---|---|
| Author API | yes | `mobile.MobileAnim`, the `.boink` directives, the attribute `pose` |
| Wire | yes | one spec text, one grammar, one lock file |
| Parser | yes, one code | Zig, `hostlib/anim/spec.zig`, called by both hosts through one C function |
| Semantics | yes, one table | which play starts, delay, stagger, the rule for plays that overlap, the end of an exit, reduced motion (section 6) |
| Playback | no | Android: Compose `Animatable` with `tween` and `spring`. iOS: SwiftUI `withAnimation` with `timingCurve` and `interpolatingSpring` |
| Test oracle | yes | `tests/mobile/anim/vectors.py` and `hostlib/anim/curve.zig`: the expected value of each play at each time. Each OS is compared with it |

Is this still "shared cleanly"? Yes, with these limits.

| Item | Android and iOS | Size of the difference |
|---|---|---|
| Which plays start, their order, delay and stagger | identical | none: both hosts write the same play log, compared byte by byte |
| End state of each play, and state under reduced motion | identical | none |
| Curve of a play that nothing overlaps | same formula (cubic Bezier, or damped spring) in two solvers | expected below 0.01 of the travel [inferred]; the test limit is 0.02 |
| Curve when plays overlap (revival, a new `pose`) | the rule of section 6.1: the plays blend, as SwiftUI does [AN10, section 3.3]; Q4 is closed with "blend" | as the row above. With "add" on Android the two would differ by up to 0.07 of the travel for the recorded fade and 0.16 for springs; with neither rule by up to 0.58 [measured] |
| Values between keyframes | identical: linear between frames, in host code that has shared test vectors | none |
| Start of a play | the first frame after its batch | up to 2 frames |
| End of a curve exit | delay plus duration | the test limit is 250 ms late, never early |
| End of a spring exit | Android: the settle time of the parser (4.1). iOS: the same settle time, as a logical end (R5) | between the time when the distance is below 0.01 and the time when it is below 0.001, plus 250 ms (0.9 s to 1.5 s for the default spring [measured]) |
| Main thread busy | iOS: two-state plays continue. Android: all plays stop | not a difference of values |
| A moved item (`animate:flip`) | iOS also animates a change of the item's size | section 3.3 |
| Android "animator duration scale" other than 0 and 1 | Android only: times are multiplied | as each native app of that OS |

Decisions that changed since the first version of this design:

| Topic | First version | Now | Reason |
|---|---|---|---|
| iOS playback | A Zig core samples each frame, driven by `CADisplayLink` | SwiftUI animations | User decision: iOS uses the native animation API |
| Android playback | The same Zig sampler through JNI | Compose animations | With iOS native, a sampler on Android shares nothing with iOS and costs a JNI call for each frame (section 4) |
| Zig core | Parser, curves, play state, clock | Parser (both hosts) and curves (oracle, macOS test host). No play state, no clock | Section 4.2 |
| Overlap | Reverse on the same curve, time scaled by the distance | Plays blend | The docs of SwiftUI read "add". The simulator shows "blend" [AN10], and SwiftUI cannot be changed; Compose does the same (Q4, closed) |
| State attribute | `motion` | `pose` | `Motion` is the model-held value in core, and DVUI has an attribute `motion` (section 5.1) |
| iOS minimum | 16 | 17 | User decision. The completion of `withAnimation` needs 17 [docs] |

"Skip-based": the repository has no Skip code or library [source: `platforms/android/UPSTREAM.md`]. The hosts are our Kotlin on Compose and our Swift on SwiftUI.

## 1. Today

### 1.1 Android host

As it was in 0.0.5. AN5 and AN6 replaced it: enter, exit, revival, `pose`, `always`, `global` and reduced motion play as section 6 says. AN8 added the moves (FLIP).

| Word or record | Type-checks | Plays | Evidence |
|---|---|---|---|
| `out:` / `transition:` at LEAVE | yes | Always a linear fade to 0 of the block's top nodes. Frames, easing and the delay are ignored | `Views.kt` `common`, `Host.kt` `outro`, `Props.kt` `animMs` |
| `in:` / `transition:` at INTRO | yes | Nothing. `Applied.intros` has no reader | `Mirror.kt`, `Host.kt` |
| REVIVE | - | Opacity jumps to 1 | `Host.kt` |
| `animate:flip` at FLIP | yes | Nothing. `Applied.flips` has no reader | same |
| `\|always`, `\|global` | yes | Ignored | `Host.kt` |
| Reduced motion | - | Never: no product code sets `Host.reducedMotion` | search of `platforms/android/host` |

Defects of the first version. Each has a row in section 11.

| # | Defect | Effect | Row |
|---|---|---|---|
| D1 | `MainActivity` calls `withFrameMillis` in an endless loop | A frame callback and a main-thread post on each frame of an idle app [source] | AN6 (done): 0 frame callbacks of the process in 2 s [measured] |
| D2 | Only the top nodes of a leaving block are marked `leaving` | A button inside a leaving column looks enabled and is clickable for TalkBack | AN6 (done, 6.4) |
| D3 | The macOS and DVUI players reversed at `p0 = 1 - p`. This is continuous only for a symmetric easing: `OutCubic` reversed at 25 % jumped from opacity 0.58 to 0.02 [measured] | A visible jump at a revival | AN13 (done): both players go on from the drawn value, the first progress `p0` where the new easing gives `1 - e` of the old one (`1 - p` for a symmetric easing). The old play stops at the turn. The mobile players blend the plays and keep the old one below (6.1) |
| D4 | The schema text says that a lazy list "moves its rows itself". The host does not call [`Modifier.animateItem`](https://developer.android.com/develop/ui/compose/lists#item-animations) | Wrong text. The message of `animate:flip` on the row of a `<list>` now says that a `<list>` does not animate the moves of its rows | AN4 (done) |

### 1.2 The other players

| Host | Player | Spec parser | Timing |
|---|---|---|---|
| macOS | `host/Anim.swift`, Core Animation | Swift | `CAKeyframeAnimation`, `CASpringAnimation` |
| macOS test host | `engine/anim_eval.zig` | Zig, shared with `hostlib/anim/` since AN2 | Bezier and closed-form spring |
| DVUI | `host/tween.zig` | Zig | samples for each frame |
| Web, Blitz | `runtime.js`, `motion.rs` | JS, Rust | the CSS engine |

## 2. What "one engine" means

| Layer | One for both OSes | Where it is | Who checks that it is one |
|---|---|---|---|
| 1. API | yes | `packages/mobile/MobileAnim.roc`, `packages/mobile/boink.zon` | `roc check`, `boink-test` goldens for both targets |
| 2. Wire | yes | spec text in `data-boink-in`, `-out`, `-t`, `-animate`, `pose` | `tests/mobile/wire-v1.json`, `wire.lock` |
| 3. Parse | yes | `boink_anim_parse` (section 7.3) | `anim-test` on Linux; the same vectors on each host |
| 4. Plan and registry: which play starts, which exit ended | same table, code in each host language (about 150 lines each) | `Plan.kt`, `Anim.kt`; `Plan.swift`, `Registry.swift` | Both write `plays.jsonl` for the same recorded sessions and the same scripted cases. The files must be byte-equal |
| 5. Playback | no | `Player.kt` (Compose), `Player.swift` (SwiftUI), about 300 lines each [estimate] | Each is compared with the oracle at fixed times (section 10) |

Layer 4 is not in the Zig core because it reads the host's own tree and holds the host's own play objects. A C interface for it needs more code than the table. The play log keeps the two copies equal.

A node has four layers. Each layer is animated alone. The host composes them when it draws.

| Layer | Driven by | Value |
|---|---|---|
| enter | INTRO | progress 0 to 1 along the frames of the `in:` spec (or `transition:`) |
| exit | LEAVE, REVIVE | progress 1 to 0 along the frames of the `out:` spec; a REVIVE sends it back to 1 |
| pose | a new value of `pose` | 6 numbers: opacity, dx, dy, sx, sy, rotate |
| move | FLIP | an offset from the old place to the new place |

Composition: opacities and scales multiply, offsets and angles add. The host applies scale, then rotation, about the middle of the node, then the offset. Physical x: no mirror in right-to-left layouts. No layer changes the layout. An enter or exit layer that is open and at rest is the own state, also when the frame at 100 % is not (as on the web, where an ended play is taken away): the frames hold only while a play runs, and in the closed state.

## 3. iOS: SwiftUI

### 3.1 Mechanisms compared

| Mechanism | Since | Fits | Evidence | Verdict |
|---|---|---|---|---|
| `withAnimation(_:completionCriteria:_:completion:)` with [`Animation.timingCurve`](https://developer.apple.com/documentation/swiftui/animation/timingcurve(_:_:_:_:duration:)), `.delay`, on built-in modifiers (`opacity`, `scaleEffect`, `rotationEffect`, `offset`) | iOS 17 for the completion; the curve since 13 | Two-state plays. The curve has the CSS control points. "The completion callback will always be fired exactly one time. If no animations are created by the changes in body, then the callback will be called immediately after body" | [docs: withAnimation](https://developer.apple.com/documentation/swiftui/withanimation(_:completioncriteria:_:completion:)) | Used: enter, exit, `pose` |
| [`interpolatingSpring(mass:stiffness:damping:initialVelocity:)`](https://developer.apple.com/documentation/swiftui/animation) | iOS 13 | The wire has mass, stiffness and damping. "Preserves velocity across overlapping animations by adding the effects of each animation" | [docs: Animation] | Used: spring timing. One spring is the closed form within 0.01 of the travel [AN10]. Springs that overlap blend, as curves do; the sentence of the page does not describe the path (3.3) |
| An `Animatable` modifier whose `animatableData` is the progress | iOS 13 | Any number of frames, also a frame that returns to its start. SwiftUI animates the progress with the same curve and the same completion | [docs: Animatable](https://developer.apple.com/documentation/swiftui/animatable) | Used: specs with more than two frames |
| [`keyframeAnimator`](https://developer.apple.com/documentation/swiftui/view/keyframeanimator(initialvalue:trigger:content:keyframes:)), `phaseAnimator` | iOS 17 | Fixed timelines that repeat. No completion in the API [docs]. A curve for each segment, not for the whole play. "keyframe animations can't gracefully retarget the way that springs can" ([WWDC23 10157](https://developer.apple.com/videos/play/wwdc2023/10157/)). Its content closure also runs on every frame [docs] | [docs] | Not used. An exit needs a sure end and a revival |
| [`Transition`](https://developer.apple.com/documentation/swiftui/transition) | iOS 17 (protocol) | SwiftUI plays it when a view leaves the tree. The engine keeps a leaving node until `left`, and a revival must give the same node back with its state. The page names no completion and no revival | [docs] | Not used. The node stays in the SwiftUI tree until REMOVE; only its layers change |
| [`matchedGeometryEffect`](https://developer.apple.com/documentation/swiftui/view/matchedgeometryeffect(id:in:properties:anchor:issource:)) | iOS 14 | Links two views, one removed and one inserted in one transaction. A FLIP item is one view that stays | [docs] | Not used now. Later: shared elements |
| [`visualEffect`](https://developer.apple.com/documentation/swiftui/view/visualeffect(_:)) | iOS 17 | Reads the geometry and gives an offset. A FLIP by hand would need the old place and one more update | [docs] | Not used. The layout animation of SwiftUI does the move (3.3) |
| [`CustomAnimation`](https://developer.apple.com/documentation/swiftui/customanimation) | iOS 17 | A native animation with our curve: `animate(value:time:context:)` scales the change of each value. One function of time for all values, so a frame that returns to its start (change 0) cannot play. It could call the shared Zig curve | [docs] | Not used. The built-in curves are the same formulas. It stays the way to add a curve that SwiftUI does not have |

### 3.2 What plays each kind

| Kind | SwiftUI | Thread of the frames |
|---|---|---|
| Enter, exit with two frames (`fade`, `fly`, `scale`, `between`) | One number for each layer, 1 (open) or 0 (closed). The modifiers get the frame of the number. `withAnimation(curve.delay(d), completionCriteria: .removed) { value = ... } completion: { ... }` | Off the main thread: "For built-in animatable attributes like scaleEffect, SwiftUI is very efficient. It's able to do this work off the main thread and without calling into any of your view code" ([WWDC23 10156](https://developer.apple.com/videos/play/wwdc2023/10156/)) |
| The same with a spring | The same, with `interpolatingSpring(...).logicallyComplete(after: settle time)` and the criteria `.logicallyComplete` (R5) | as above |
| More than two frames (`keyframes`, `custom`) | The same flag and transaction. An `Animatable` modifier gets the progress and reads the frames table | Main thread: "a custom Animatable conformance can be much more expensive [...] because it'll run body for every frame" (same talk) |
| `pose` | `withAnimation(timing) { pose = new }`, built-in modifiers | Off the main thread |
| Move | 3.3 | Off the main thread [inferred: a layout animation] |
| `play:` (row K3, built) | Its own clock, as on Android: a `TimelineView(.animation(paused:))` in the layer, the passes of the Core (`AnimSpec.pass`), eased with `UnitCurve` or `Spring`. Not `.repeatCount` or `.repeatForever`: there `.delay` can come back in each pass, and a forever animation has no call that ends it | Main thread, each frame while it runs |

Rules of the player that the simulator showed [AN10]:

| Rule | Reason |
|---|---|
| The view has the layer values in its own `@State`. The node model has a copy for a view that goes and comes again | With one `@Observable` value that several modifiers read, a modifier missed the change in 3 of 4 runs when three plays of one batch followed each other. A `@State` value changes in the transaction of its `withAnimation` |
| The host first applies the batch to the models, then sets the first state of each play (an enter at 0, a jump, the epoch of a move), then calls `withAnimation` for each play | A second `withAnimation` makes SwiftUI take the changes before it: a view that came without its first state would show the open state |
| An enter starts in `onAppear` of its node, one time for the node token. Its frame 0 is drawn before | `onAppear` comes again when a page comes back |
| The layers that a node has come from its template, so no modifier comes or goes | Another modifier chain is another view: it loses its state |
| An enter or exit layer that is open with no play on it draws the own state (section 2). The player writes it outside `withAnimation`, before the first play and after the last end | The frame at 100 % can have other values. The layer stays in the view, so the view keeps its identity |
| The body of a probe must use the number that it gets | SwiftUI does not ask for the body of a modifier that gives its content as it is |
| A play that other plays overlap ends with the last of them. Its guard timer then ends it, with no log line | SwiftUI calls the completions of one value together |

### 3.3 Overlap, revival, end

| Case | What SwiftUI does | Evidence |
|---|---|---|
| A new play on a value that is in a play, curve or spring | It blends: `drawn = old(t) + (target - old(t)) * f(t)`. `old(t)` is the value of the older plays, which go on; `f` is the progress of the new play. It does not add: `old(t) + (target - old target) * f(t)` | [AN10]: error of all frames below 0.009 of the travel with "blend" (11.2); with "add" 0.07 for the recorded fade and up to 0.16 for springs. The [docs](https://developer.apple.com/documentation/swiftui/customanimation/shouldmerge(previous:value:time:context:)) say only that "both animations run together and the system combines their results" |
| LEAVE during an enter | The exit layer starts. The enter layer continues. They are two values, so nothing merges | section 2 |
| REVIVE during an exit | `withAnimation(out timing, no delay) { exit = 1 }`. The two plays on the exit layer blend | as row 1 |
| End of an exit | The completion of the LEAVE transaction. A curve: `.removed`, "The entire animation is finished and will now be removed" (8 to 50 ms after the expected end [AN10]). A spring: `.logicallyComplete` at the settle time that the parser gives; the bare criteria "may still be in its long tail" (R5) | [docs: AnimationCompletionCriteria](https://developer.apple.com/documentation/swiftui/animationcompletioncriteria) |
| The completion of an exit that a REVIVE cancelled | It still fires one time. Each LEAVE has a token; a completion with an old token does nothing | [docs: exactly one time] |
| Nothing to animate (the frames are equal, or the view is not drawn) | The completion fires at once [docs], so `left` follows the batch | [docs] |
| The completion does not come | A guard timer at the expected end plus 1 s (at most 10 s) gives `left` and writes one log line. The simulator test needs 0 guard lines | this design |
| Move (FLIP) | Each marked item has `.animation(timing, value: epoch)`. A FLIP record adds 1 to the `epoch` of the items before its anchor, in the same update as the new order. SwiftUI animates the item from the old frame to the new frame | [AN10]: the pixels of the three items go from the old places to the new ones in the time of the play, on both runtimes |

Known limits of the move on iOS: the size of the item animates too, and any other animatable change inside the item in that batch takes the same timing.

Reduced motion: [`UIAccessibility.isReduceMotionEnabled`](https://developer.apple.com/documentation/uikit/uiaccessibility/isreducemotionenabled) and [`reduceMotionStatusDidChangeNotification`](https://developer.apple.com/documentation/uikit/uiaccessibility/reducemotionstatusdidchangenotification) [docs]. A play that is not `always` sets its flag with no animation.

## 4. Android: Compose

### 4.1 Compose animations or a shared sampler

| Criterion | Compose `Animatable`, `tween`, `spring` | Zig sampler through JNI |
|---|---|---|
| Code shared with iOS | Parser and oracle | Parser and oracle. The sampler itself has no second user now |
| Same structure as the iOS host | yes: plan, then native play objects | no: a clock and a value table that iOS does not have |
| Frames only while a play runs (D1) | by construction: a frame is asked only while a coroutine waits in `withFrameNanos` | a driver loop must do it |
| System animator scale | Compose reads [`MotionDurationScale`](https://developer.android.com/reference/kotlin/androidx/compose/ui/MotionDurationScale): "When the duration scaleFactor is 0, the motion will end in the next frame callback" [docs] | own code |
| End of an exit | `animateTo` returns when the play ended; an interruption throws `CancellationException` [docs: [Animatable](https://developer.android.com/reference/kotlin/androidx/compose/animation/core/Animatable)] | a clock rule in the core |
| Bezier | Not used, see below. [`CubicBezierEasing(a, b, c, d)`](https://developer.android.com/reference/kotlin/androidx/compose/animation/core/CubicBezierEasing): the CSS control points; the value can pass 1 [docs: [customize](https://developer.android.com/develop/ui/compose/animation/customize)] | own |
| Spring | `spring(dampingRatio, stiffness)`. Mass, stiffness and damping map exactly: `stiffness = k / m`, `dampingRatio = c / (2 * sqrt(k * m))` [inferred: one equation, two forms] | own |
| Cost for each frame | Kotlin only, no JNI | one JNI call |
| Test on Linux | Plan and registry on the JVM with a fake runner. Curve values only on the emulator | all on the JVM |
| Main thread busy | Frames stop | Frames stop: the Compose frame clock runs on the UI thread |
| Open design holes | The clock, the frame order, the thread of `at`, memory at LEAVE (holes 6, 14, 15 of section 6.3) do not exist | AN2 found 17 holes in the interface |

Decision: Compose. The sampler had one strong reason, the same code on both OSes. That reason is gone. What is left in its favor is one row, tests of curve values on Linux. The oracle and the emulator check cover that.

One thing is not the Compose default. `Animatable.animateTo` during a play starts "a new animation [...] from its current value" [docs]: a restart, not an addition. The rule of SwiftUI cannot be changed, because SwiftUI gives no access to the drawn value. The player blends as SwiftUI does (3.3, Q4):

| Part | Android |
|---|---|
| Track | The numbers of a layer (a progress, the 8 fields of `pose`, or the x and y of a move). It has a `base` (the value under the oldest part), a `target` (where it goes when nothing stops) and a list of running parts, the oldest first (`Track.kt`, core module: JVM tests) |
| Part | A target `to` for the fields of its `mask`, and its own `AnimationState` that goes from 0 to 1 with `tween(duration, delay, easing)` or the solver of `spring` (`FloatSpringSpec(dampingRatio, stiffness)`) |
| Drawn value | `v = base`, then for each part from the oldest to the newest `v = v + (to - v) * progress` on the fields of its mask. Read in the [`graphicsLayer` lambda](https://developer.android.com/develop/ui/compose/graphics/draw/modifiers): draw phase only |
| A new play | adds a part with its own target and mask. No running part stops. A `pose` is one part: its mask is the fields that it changes. A field that it does not change is not its field: the older plays of that field go on at their own pace |
| End | the job of a part ends when its `animateTo` returns, and the end is reported then. The track takes the part out: its target is the value of its fields whatever runs below, so `base` is its target, and the older parts lose these fields. An older part that has no field left leaves the drawing, but its job goes on to its end (an exit waits for it, and a short play over a long one costs no jump) |
| Move | the zero of the offsets is the place of the item, and it changes at each layout. At a layout with a new place, `base`, all targets and the targets of the parts move by `old place - new place` (nothing jumps on the screen), then a part goes to the offset 0 |
| Frame | One callback for each frame in which a play waits steps all parts (`BroadcastFrameClock`), then applies the snapshot, so the draw of the same frame has the new values. Without the apply the draw is one frame late [measured] |

Each part is a plain Compose animation, so timing, the spring solver and the duration scale are Compose's own. Two pieces are ours [AN6]:

| Piece | Reason |
|---|---|
| A spring spec that waits for its delay, then asks `FloatSpringSpec`, and ends at the settle time of the parser | A Compose spring has no delay. A coroutine `delay` is not on the frame clock and does not follow the duration scale. The settle time is the one number that both hosts have for the end; it is at most 10 s, also for a spring with damping 0, which never rests in Compose |
| The Bezier easing, by bisection, in `Anim.kt` | The solver of `CubicBezierEasing` (1.9.4) fails where x1 - x2 is near -1/3: for `cubic-bezier(0.000001,-2,0.33333334,-2)` it throws "has no solution at" and the app ends; near it, values are wrong by more than 1 [measured, 10 million values]. A grid of all x1 and x2 with two decimals is safe, but the wire takes any number. The vectors test ours on Linux |

### 4.2 The Zig code of row AN2: keep, change, drop

| Piece | State | Verdict | User |
|---|---|---|---|
| `spec.zig` `parse`, limits, reasons, the words `os`, `stagger`, `pose`, `repeat`, `alternate` | AN3 | Done in AN3: the word `state` is `pose`; `repeat` and `alternate` are read; the limits of 7.2 are built | Android host and iOS host through `boink_anim_parse`; `anim_eval.zig` (macOS test host) directly |
| `spec.zig` `sample`, `sampleAll` | c1557709 | Keep | Oracle; `anim_eval.zig`. The hosts have their own `sample` (15 lines), checked with the same vectors: a JNI call for each frame is not wanted |
| `spec.zig` `valuesAt`, `ease` | c1557709 | Keep | Oracle; `anim_eval.zig`. Not in the mobile `.so` |
| `curve.zig` `bezier`, `springAt`, `settle` | c1557709 | Keep | Oracle; `anim_eval.zig`. `settle` also gives the parse result its spring time (guard timer) |
| `anim_test.zig`, `tests/mobile/anim/vectors.{py,json}`, step `anim-test` | c1557709 | Keep. AN3 adds track cases to `vectors.py` (values from Python, not from the Zig code) | Zig, Kotlin and Swift tests |
| `c.zig`, `boink_anim.h` (the C entry; the library for both Android ABIs, `aarch64-ios` and `aarch64-ios-simulator`) | AN3 | Done; `cross.zig` is dropped | Android host, iOS host |
| `play.zig`, `root.zig`, `boink_anim.h`, `play_test.zig`, 2 functions in `curve.zig` | WIP commit 28e9d177 | Drop the commit | Nothing |

Cost: parser and sampler are 45.4 KB (ReleaseSmall) or 54.7 KB (ReleaseSafe) in a stripped arm64 `.so` [measured, AN2]. The hosts link only `parse` and `settle`. AN3 recorded the real size: a stripped arm64 Android `.so` that links the library for `parse` gains 53.3 KB (ReleaseSafe) or 43.4 KB (ReleaseSmall); AN5 sets the APK limits. A library root for iOS needs `pub const panic = std.debug.no_panic` [measured, AN2: the pinned Zig does not compile its panic handler for iOS in safe mode].

### 4.3 What plays each kind

| Kind | Compose |
|---|---|
| Enter, exit, any number of frames | One track for the progress of the layer. The lambda reads the frames at the drawn progress (linear between frames) |
| Spring | The same, with `spring` |
| `pose` | One track for each field that changed |
| Move | One track with the x and the y offset, in a layer of its own, outside the other layers of the item. At the FLIP record the player keeps the place of each marked item: the batch is applied and not laid out, so it is the old one. The placement block of the item reads its new place in the layout of that batch. A changed place moves the numbers of the track by `old place - new place` and adds a part to the offset 0 there (6.1), and `placeWithLayer` gets a new lambda, so the layer of the same frame has the offset (R1) [measured, AN8]. The time 0 is the frame of that layout, as for the enters of the batch: the part is an `AnimationState` that gets its start time |
| Why not [`onPlaced`](https://developer.android.com/reference/kotlin/androidx/compose/ui/layout/package-summary), or the coordinates at each placement | After a read of the coordinates in a placement, Compose lays the item out again for each change of its layer. With 100 moved items this takes 2 to 3.5 ms more for a frame in a debug build [measured, AN8]. So they are read for a FLIP and for a new view only |
| `play:` (row K2) | Its own clock on the same frame clock, not `repeatable`: `docs/KEYFRAMES_DESIGN.md` 3. One job steps all loops, and a `play:` is a layer on top of the others |
| Scope | One `CoroutineScope(AndroidUiDispatcher.Main)` for the session: [`Main`](https://developer.android.com/reference/kotlin/androidx/compose/ui/platform/AndroidUiDispatcher) has the frame clock of the main thread [docs]. It lives through a rotation. The host adds its own `MotionDurationScale` from [`ValueAnimator.areAnimatorsEnabled()`](https://developer.android.com/reference/android/animation/ValueAnimator#areAnimatorsEnabled()) and the setting `animator_duration_scale`, read at the start, when the app comes back (`onStart`) and, from API 33, at each change. The scale of a play is the one at its start. Done in AN6: `CoroutineScope(AndroidUiDispatcher.Main)` works for `Animatable` outside a composition |
| Reduced motion | Scale 0 is reduced motion (Android has no other setting). A play with `always` runs with scale 1 |

## 5. What the author writes

### 5.1 Names

| Name | Is | New |
|---|---|---|
| `in:`, `out:`, `transition:`, `animate:` | a play at a change of the tree | no |
| `fade`, `flip`, `between`, `keyframes` | kinds of `MobileAnim` | no |
| `fly`, `scale`, `custom` | kinds, as in `MacAnim` | yes |
| `Spring`, `Timing : [Curve(Easing), Spring(Spring)]` | timing, as in `MacAnim` | yes |
| `.stagger(ms)` | later marks of one record start later | yes |
| `MobileAnim.per_os({ android, ios })` | one spec for each OS | yes |
| `pose={{ ... }}` | the drawn state of an element; the host plays each change | yes |
| `play:` | keyframes that begin with the element, with `repeat` and `alternate` | row K2 (was AN12; `docs/KEYFRAMES_DESIGN.md`) |

Why `pose` and not `motion`: `core.Motion` is a value in the model that Roc steps on each frame; `Html.motion` was dropped (`docs/KEYFRAMES_DESIGN.md` 6); DVUI has an attribute `motion` (`Style.Motion`). A fourth meaning in the same word is a trap. A pose is held by the host and costs no Roc call.

### 5.2 In 0.0.6 and later

| Feature | Form | When |
|---|---|---|
| Enter, exit | `in:`, `out:`, `transition:` with `fade`, `fly`, `scale` or your own function | 0.0.6 |
| Keyframes and samples | `keyframes`, `between`, `custom` (26 samples) | 0.0.6 |
| Springs | `timing: Spring({ mass, stiffness, damping })` on `fly`, `scale`, `between`, `pose` | 0.0.6 |
| State | `pose` | 0.0.6 |
| Stagger, `per_os` | section 5.1 | 0.0.6 |
| Moves in a keyed each | `animate:flip` in a `<column>`, `<row>` or `<form>`. Only the timing is yours, and it is a curve: the item goes the full way from its old place | 0.0.6, Android |
| Enter and exit of rows in `<list>` | `in:`, `out:` on the row | 0.0.6 |
| Exit out of the flow (a moved item, screens that replace each other in a `{#match}` or an `{:else}`) | no new word: section 6.5 | 0.0.6, Android |
| Repeating keyframes | `play:` | 0.0.6, Android (row K2); K3 (iOS) |
| iOS in a live app | - | later: no iOS host. 0.0.6 has the replay app (section 9) |
| Moves of rows in `<list>`, router transitions, gesture velocity, size, color, shared elements | - | later |
| `core.Motion` with a frame subscription | - | later: the mobile schema has no `frame` subscription |

`slide` is refused: "`slide` changes the layout on the web. The mobile hosts do not animate a size. Use `fly` or `scale`."

### 5.3 The same view for both OSes

```html
<script lang="roc">
Model : { open : Bool, items : List(Item) }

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

<column pose={{ dy: if open 0 else 320, timing: Spring({}) }}><text>Sheet</text></column>
```

```roc
## The same calls without a template (L3), and a stagger.
row_anim = MobileAnim.fly({ y: 20 }).stagger(40)
Mobile.text([Mobile.Prop.one(MobileAnim.intro(row_anim))], [View.text("Row")])

## New in MobileAnim.roc. Spring and Timing: names and defaults as in MacAnim.roc.
Spring := { mass : Dec ?? 1, stiffness : Dec ?? 100, damping : Dec ?? 10 }
Timing : [Curve(Easing), Spring(Spring)]
Pose := { opacity : Dec ?? 1, dx : Dec ?? 0, dy : Dec ?? 0, sx : Dec ?? 1, sy : Dec ?? 1, rotate : Dec ?? 0, duration : U64 ?? 300, delay : U64 ?? 0, timing : Timing ?? Curve(OutCubic) }
```

| Rule of `pose` | Reason |
|---|---|
| Drawing only: the layout does not change | Same cost and same result on both OSes |
| The first value applies with no play. A node with no `pose` has the own state from its creation | As `in:` at the first mount |
| A field plays only when its number changes. A new text with the same numbers (another timing) starts nothing | No restart from a refresh |
| A pose that is taken away (the empty text) has no timing: the node jumps to the own state | Write the own state with a timing if it must play |
| It reads the model like any attribute: one ATTR op for each change, no Roc call for each frame | Cost |
| A named state is a Roc value: `sheet_open : MobileAnim.Pose` | No second concept |

The examples of the first version were type-checked with `roc test` in a scratch copy [measured, before the rename to `Pose`]. The template was not compiled.

### 5.4 One animation for one OS

| Way | For | In a shared view |
|---|---|---|
| `per_os` | A different choice from the shared kinds | Compiles for both. Each host plays its part. This is the normal way |
| Extension attribute | A native effect that the shared fields cannot express | Boink error REFUSED ATTRIBUTE on the other OS, with the portable alternative |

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
| Android | `<button compose-ripple-color="primary">` | Material ripple | refused: "Material ripple color requires Compose. Use the native button feedback." | built |
| Android | `<list compose-animate-items={True}>` | [`Modifier.animateItem`](https://developer.android.com/develop/ui/compose/lists#item-animations) | refused on iOS | later |
| iOS | `<image ios-symbol="heart.fill" ios-symbol-effect={Bounce(likes)}>` | [`symbolEffect(_:options:value:)`](https://developer.apple.com/documentation/swiftui/view/symboleffect(_:options:value:)), iOS 17 | refused on Android: use `pose` on the image | with the live iOS host |

A second extension for one OS needs `mobileHost(name, refuse)` in `zig/boink/src/schema.zig` to take a list. 0.0.6 needs only `per_os`.

## 6. Semantics

### 6.1 Plays

The rule for all overlap: a play never stops another play. The drawn value of a track is blended [AN10, 3.3; Q4 of section 12]: from the oldest play to the newest, `v = v + (target_i - v) * f_i(t - begin_i - delay_i)`, where `f` goes from 0 to 1 on the easing, or is the step response of the spring. It is the rule of SwiftUI, and both OSes use it. A new play starts where the drawn value is, with no jump. When the newest play is at f = 1 the value is its target, whatever runs below. A play that changes some fields of a pose has only these fields: the others go on with the older plays.

| Case | Rule, the same on both OSes |
|---|---|
| INTRO | For each marked node of the block's own clone, and each `global` one in the range: the enter progress is 0 before the first frame and plays to 1. The record has no block handle: the block is the block of the node at `d`, the base handle of the block, which each mirror node keeps from its CLONE [source: `adapter.zig` `intro` writes `E.blk(i).base` in `d`; AN5]. The block of the first node is not the rule: `firstNode` of a block that starts with a slot goes into the first part, whose nodes belong to the part's block. No wire word is needed |
| LEAVE | The exit progress plays from 1 to 0 on the `out:` spec, with its own delay. An enter that still runs continues during that delay, so the node does not stand still. The easing runs forward in time on the way out, as in the other hosts |
| REVIVE | The exit progress plays back to 1 with the timing of the `out:` spec, no delay, no stagger |
| A new `pose` | Each changed field plays from its drawn value to the new value with the timing of the new pose |
| FLIP | Each marked item before the anchor of the record, in the tree after the batch, plays from its old place to its new one, with the delay of its spec and no stagger. An item that the batch made has no old place: it only plays its enter. The new place is that of the layout of this batch. A place that changes later, or for another reason (a sibling that grows, a new screen), starts no move, and a move that runs goes on from the new place |
| FLIP during a move | The new move blends with the one that runs, on the screen: the old move goes on to the old new place, and the new move goes to the new one. No velocity is needed, because no play stops. A move takes a curve, not a spring |
| Stagger | The delay grows by `stagger` for each earlier mark with the same spec text in the same record; at most 20 steps. Each INTRO and each LEAVE record counts from 0, so the enters of a `transition:` text never count its exits |
| Reduced motion | No play, the end state at once, unless `always`. `pose` jumps. For an exit the end state is the closed state, also when the block stays for another node with `always` |
| Spec that does not parse | No play, one log line for each text. A LEAVE is still given back. The session never halts |
| More than 256 plays in one batch | The count starts at 0 when the host starts to apply a batch (one call of the engine that gives records). A play over the limit goes to its end state at once, as under reduced motion. A move counts only when the place changed |
| Long exit | An exit is cut 10 s after its LEAVE, in real time, after the Android duration scale |

### 6.2 The end of an exit

A lost `left` keeps a block for ever. A second `left` can free a block that came back. The registry of each host has these rules, and the same scripted cases test both (section 10).

| Case | Rule |
|---|---|
| Identity | A LEAVE of a block that is not leaving gives the block a new token (a counter). A play has an id; it is never found by its node handle |
| Wait list | The exit of a block waits for each play that its LEAVE started (own and global marks) and for each exit play that already runs on a node in its range |
| End | When the wait list is empty the host queues one turn with (block, token). A LEAVE with nothing to wait for queues it after the batch |
| The queued turn | It calls `left` only if the block is still leaving and has the same token. If not, it does nothing |
| REVIVE | It takes the token away and reverses only the plays that this block's LEAVE started. A node that left already with an inner block continues to leave, and the inner block keeps its own token and `left` |
| REVIVE after the end, before the turn | The turn finds no token: no `left` |
| REVIVE, then LEAVE again | A new token. The turn of the old token does nothing; the new exit gives one `left` |
| LEAVE of a block that is leaving | Ignored: no new plays, the same token, one `left` |
| A node is removed (REMOVE of a parent) | Its plays end now and leave each wait list. If the handle comes back in another block, no old exit waits for it, because lists hold play ids |
| A late `left` | The engine gives 0; the host does nothing |
| Background | Each play goes to its end, each exit queues its turn. A batch that comes in the background plays nothing |

### 6.3 The holes that AN2 found in the first version

| # | Hole | Answer now |
|---|---|---|
| 1 | No batch boundary for stagger and the 256 limit | 6.1: stagger counts in one record; the limit counts from the start of one applied batch |
| 2 | A cache of spec texts grows with `pose` texts | 8: directive texts are cached, at most 256 entries, then the cache is emptied. A `pose` text is parsed at each change and not cached |
| 3 | No log outlet; a text can have bytes that are not UTF-8 | 7.3: the parser gives a reason code with a fixed ASCII text. The host logs it with the first 80 bytes of the spec, each byte outside printable ASCII as `?`. One line for each text, from a set of at most 64 texts |
| 4 | FLIP places, a finish for moves only, rows that do not move | The host has the places itself (Compose `onPlaced`, SwiftUI layout). Only a changed place starts a play. A place that changes with no FLIP starts no move and ends none (6.1) |
| 5 | A FLIP over a FLIP cannot keep a spring's velocity | 6.1: plays blend; a move takes no spring |
| 6 | `at` on another thread | Dropped. `boink_anim_parse` is pure; all other state is on the main thread |
| 7 | INTRO has no block handle | 6.1, row INTRO |
| 8 | A global node that leaves already with an inner block | 6.2: wait list and REVIVE rows |
| 9 | `drop`, then the handle in another block | 6.2: play ids, row "A node is removed" |
| 10 | Revive between the end and `left`; LEAVE two times | 6.2: token rows |
| 11 | The end state of a cut or reduced exit | 6.1: the closed state |
| 12 | `pose`: an empty first value, the same target with a new text, the empty text | 5.3 |
| 13 | Scale 0 against `always`; a scale change during a play; the 10 s cut | Scale 0 is reduced motion and `always` plays at scale 1 (4.3). The cut is in real time (6.1). A change of the scale during a play: the toolkit decides, not specified [not verified]. A `play:` takes the new scale from the next frame on [measured, K2] |
| 14 | A clock that goes back | No own clock. The guard timers use the monotonic clock of the OS |
| 15 | No memory at LEAVE | The parser uses no heap. The host languages stop the process when memory ends, as for every other record |
| 16 | Delay with different `in:` and `out:` specs; a spring over a play | 6.1: LEAVE keeps its delay while the enter continues; REVIVE has none |
| 17 | Stagger of one `transition:` text counts enters and exits together | 6.1: each record counts from 0 |

### 6.4 Host behavior

| Case | Android | iOS |
|---|---|---|
| Rotation | The Activity is new; the session, the tracks and the scope live on (`onStop` with `isChangingConfigurations` is not the background). Moves end | The view is not created again |
| App in the background | `onStop`: 6.2, last row | The same at scene phase `.background` |
| Layout during an exit | The node keeps its place. What section 6.5 names leaves the flow | The node keeps its place until REMOVE |
| Touch during an exit | None, for the whole subtree (D2): the top node takes each pointer event before its children, and the host drops an event of a node in a leaving subtree. The look does not change: a button does not turn grey | `allowsHitTesting(false)` |
| Accessibility during an exit | The subtree is not in the accessibility tree (`clearAndSetSemantics`). `hideFromAccessibility` hides one node, not its children. Tests read the mirror | `accessibilityHidden(true)` |
| Focus during an exit | A focused field in the subtree loses focus at LEAVE, and the keyboard closes | Same |
| Touch during an enter, a move or a pose play | Allowed [inferred: where the node is drawn; device check] | Same |
| Animator duration scale not 0 or 1 | Times are multiplied | no such setting |

### 6.5 Exits out of the flow

A node that leaves the flow gives its room in the column or row up at LEAVE, and plays its exit at the place and with the size that it had. The others take their new places in the same layout (with `animate:`, they move there). REMOVE then moves nothing.

| Exit | Out of the flow | Reason |
|---|---|---|
| An item with `animate:` | yes | The FLIP comes with the LEAVE. With the item in the flow nothing would move then, and all would jump at REMOVE. The web and Blitz hosts do the same (`docs/ANIMATION_DESIGN.md` 8.6) |
| A block that the same batch replaces: the branch of a `{#match}` or an `{:else}`, a new `{#key}` | yes | Two screens must overlap, not stand one under the other |
| An `{#if}` that only closes | no | As in 0.0.5, and as on the web: what is below does not slide under a text that fades |
| A row of a `<list>` | no | The lazy column places its rows itself |

| Rule | Text |
|---|---|
| "Replaced" | The nearest sibling on either side that does not leave is new in the batch, or came back in it. The anchor of each slot is a sibling too, so a node of the next `{#if}` does not count. The host finds it in the tree after the batch (`Mirror.outOfFlow`); the wire has no new word |
| REVIVE | The node is in the flow again. An item with `animate:` moves from where it was drawn |
| A screen that turns during the exit | The node keeps its old place from the top left of its parent |
| How (Compose) | The child stays the same child of the same `Column` or `Row`. A modifier measures it with its old size, reports size 0 and places it at its old place. The space between the children becomes spacers while a child is out, because the arrangement gives space to a child of size 0 too. Its content is never composed at another place, so it keeps `remember`, scroll and text (R2) |
| iOS | Not in 0.0.6: the replay app keeps the place until REMOVE. SwiftUI can do the same with its [`Layout`](https://developer.apple.com/documentation/swiftui/layout) protocol [inferred] |

## 7. The wire

Grammar: `AnimSpec` as it is. The wire version stays 1. The lock is refreshed in place.

### 7.1 Additions

| Addition | Wire | Notes |
|---|---|---|
| Spring | `keyframes delay=0 easing=spring(1,100,10) frames=...` | Byte-equal to `MacAnim`. No `duration=`. Frames 0 % and 100 % only |
| `fly`, `scale`, `custom` | `keyframes ...` | No new word |
| Stagger | `stagger=40` after `easing=`, only when not 0 | |
| `per_os` | `os android=SPEC ios=SPEC`, each part encoded with `AnimSpec.encode` | The parser takes the part of its OS. `always` and `global` may follow. No nesting |
| Attribute `pose` on every element | `pose duration=300 delay=0 easing=E frames=100%25{...}`; with a spring, no `duration=` | ATTR, or a static ATTRDEF. Empty is the own state |
| `play:` (row K2) | attribute `data-boink-play`; `repeat=N` or `repeat=forever`, `alternate=1` on a `keyframes` spec | `name=value` fields, so the grammar does not change. Other hosts ignore them |
| `boink_mobile.h` | `BOINK_MOBILE_ATTR_POSE`, the limits, the words `stagger`, `os`, `pose`; "MacAnim spec text" becomes "MobileAnim" | Vectors in `wire-v1.json` |
| Built in AN4 | `per_os` with `.stagger(ms)` puts the stagger on both parts. A `pose` is a hole value only: a literal `pose="..."` is the error TYPED ATTRIBUTE (the text is made by `MobileAnim.pose_word`). The refusal texts of `pose` on the other targets have no `pose:` lead: the error already names `<tag pose>`. The header has the group `SPEC` (`keyframes`, `pose`, `os`, `stagger`, `always`, `global`) | `tests/boink/target_mobile_anim`, `err_target_pose`, `err_target_mobile_anim` |

### 7.2 Limits and wrong input

| Limit | Value | Over it |
|---|---|---|
| Text | 64 KiB | does not play |
| Frames in a spec | 64 | does not play |
| Duration, delay, stagger | 600 000 ms each | does not play |
| `repeat=N` | 1 to 1 000 000, or `forever` | does not play |
| A number | finite, size at most 1e9 | does not play |
| Bezier x1, x2 | 0 to 1 | does not play. Inside the limit Compose can still throw (4.1) |
| Spring | mass and stiffness at least 1e-9, damping 0 or more; settle time cut at 10 s | does not play |
| Plays that one batch starts | 256 | 6.1 |

All limits above except the 256 plays are built [AN2, AN3]. macOS keeps no limits.

| Input | Parser | Host |
|---|---|---|
| Unknown `name=value` field | ignores it | - |
| Unknown kind, easing, property or transform function | no play; a reason code | one log line for each text; a LEAVE is given back |
| `os` with no part for this OS | no play, no log | the author's choice |
| `repeat`, `alternate` on `in:`, `out:`, `animate:`, `pose` | parsed | ignored, one log line |
| A `shift(mx,my)` (the fields `mx`, `my` of a frame) in `in:`, `out:`, `transition:` or `pose` | parsed | the other fields play; no host draws a shift outside `animate:flip`; one log line "a shift (mx, my) is only for animate:flip and is not played here" [built in AN7, `registry.cases`] |
| Text that is not UTF-8 (also after the `%XX` are undone), a `%` with no two hex digits, a frame with no `}` | no play; reasons "text that is not UTF-8", "a % without two hex digits" | as "unknown" |
| `repeat` that is 0, over the limit or not a number; `alternate` that is not 0 or 1 | no play; reason "a bad repeat" | as "unknown" |

A wrong spec never halts the session. A wrong color or length still gives `WireError`, as today. No change: `boink_engine.h`, the record layout, the op codes, the L1 engine. An app with no animation has the same bytes.

### 7.3 The parse entry

`hostlib/anim/boink_anim.h`. Pure, no state, no heap, any thread.

`int32_t boink_anim_parse(const uint8_t *text, size_t len, uint32_t os, float *out, uint32_t cap);`
`const char *boink_anim_reason(int32_t code);`

| Result | Meaning |
|---|---|
| above 0 | the count of floats in `out` |
| 0 | the spec has no part for this OS: the author's choice, no log |
| below 0 | does not play; the result is -(1 + the reason number); `boink_anim_reason(result)` gives a fixed ASCII text for the log (a code that is not in the list: "an unknown reason"; 0: "") |

`os` is 0 (Android) or 1 (iOS); another value gives the reason "an unknown OS". `out` is not written when the result is not above 0. A `cap` that is too small gives the reason "the output list is too small", and nothing is written. The header `boink_anim.h` lists every index and every reason code; a test checks that the list is the one of the code.

| Index in `out` | Value |
|---|---|
| 0 | flags: 1 `always`, 2 `global`, 4 spring, 8 `pose`, 16 `alternate` |
| 1, 2, 3 | duration (a spring: its settle time), delay, stagger, in ms |
| 4 | repeat count; 0 is forever; 1 when there is no `repeat` |
| 5 to 8 | x1, y1, x2, y2 (linear is 0, 0, 1, 1), or mass, stiffness, damping, 0 |
| 9 | frame count n, 2 to 66. The frames at 0 and 1 are always there |
| 10 and up | n times 9: t, opacity, dx, dy, mx, my, sx, sy, rotate; a missing field is the own state |

Android calls it from `jni.zig` and gets a `FloatArray` or null. Swift imports the header. `cap` of 604 (10 + 9 * 66) holds every spec. The first draft said 64 frames and `cap` 586: a text with 64 frames, none at 0 and none at 1, gets two own-state frames, so n is at most 66 [AN3 correction]. The parse needs 160 KiB of the caller's stack for a 64 KiB text (two decoded copies and the frames; tested with the largest shapes).

## 8. Host contract

| Job | Android | iOS |
|---|---|---|
| Parse | `BoinkEngine.animParse(text)`. Directive texts cached (hole 2) | `boink_anim_parse`, the same cache rule |
| Plan (6.1) | `Plan.kt` in `host/core`, no Compose | `Plan.swift` in `Core`, no SwiftUI |
| Registry (6.2) | `Anim.kt` in `host/core` | `Registry.swift` in `Core` |
| Play log for tests | `plays.jsonl`: turn, node, layer, spec text, direction, delay, and each `left` with its block | the same bytes |
| Player | `Player.kt` in `host/app`: tracks and parts (4.1) | `Player.swift` in `App`: flags, `withAnimation`, completion (3.2) |
| Frames at 3 or more | `sample` in Kotlin | `sample` in Swift, in the `Animatable` modifier |
| A play ended | its `animateTo` returned, or its node was removed | the completion, or the guard timer, or its node was removed |
| `left` | its own turn (6.2): `engine.left(block)`, then apply its batch | the same (the replay app: apply the recorded turn) |
| Reduced motion | duration scale 0 | `isReduceMotionEnabled` |
| Leaving subtree | no input, hidden from accessibility, focus dropped | the same |
| Log of a spec that does not play | hole 3 | the same |
| Idle | no frame callback when no part runs | SwiftUI's own |
| Never | a Roc call for a frame; a layout change from a layer | the same |

## 9. iOS in 0.0.6: the replay app

Facts: the repository has no iOS host. The pinned `roc build` has no iOS target. The simulator is Apple's own, on a GitHub runner: image `macos-15` has Xcode 16.4 as default (and 26.x), with iOS simulator runtimes 18.5 to 26.2 [docs: [runner image](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md)]. `macos.yml` already builds Swift with `swiftc` and has the pinned Zig on that image [source]. The parser compiles for `aarch64-ios-simulator` as a `.a` file; nothing was linked or run [measured, AN2].

The app plays the real Boink op stream from a recording. An existing example gives the views and the recording: `examples/android/fade`, recorded in `tests/mobile/parity/fade/` (`turns.bin`, `intents.txt`, `state.jsonl`; its manifest names the targets `android` and `ios`) [source]. It has an INTRO, a LEAVE, a REVIVE, a late `left`, a FLIP and a user kind with keyframes. The second recording is `motion` from AN7 (`examples/android/motion`: `per_os`, spring, `custom` with `always`, stagger, revival, `pose` with a spring and with a curve, `animate:flip`); its `plays.jsonl` is in `tests/mobile/parity/motion/`.

| Part | Content | Size [estimate] |
|---|---|---|
| `platforms/ios/host/Core/` (AN9) | Batch decoder, mirror, props, plan, registry, `sample`. No SwiftUI; builds and tests on Linux with Swift 6.3.3 | 600 lines and tests |
| `platforms/ios/host/App/` (AN10) | `ReplayApp.swift`, `Views.swift` (only `column`, `row`, `text`, `button`), `Player.swift`, `Probe.swift`, `Info.plist` | 450 lines |
| `scripts/ios.sh`, `.github/workflows/ios.yml` | Zig builds `libboink_anim.a` for `aarch64-ios-simulator`; `swiftc` builds the app for the simulator SDK; `simctl` boots, installs and launches it with the console | 150 lines |

How a recording plays in real time:

| Line of `intents.txt` | The app |
|---|---|
| `dispatch` | applies the next recorded batch after a gap from `tests/ios/<case>.gaps` (600 ms; 80 ms where the test wants an overlap) |
| `left B` | waits until its own registry gives the turn of block B, then applies the recorded batch. Another block, or no end in 3 s, is a failure |
| `left late` | applies nothing; the registry must give no turn for the revived block |

| It proves | It does not prove |
|---|---|
| The recorded op stream of a real Boink app builds SwiftUI views through a Swift mirror, with the same state dumps as the Android host | A live Roc app on iOS: there is no engine and no Roc in the app |
| The shared parser links and runs in an iOS simulator process | The engine on iOS, turns, timers, storage, network |
| SwiftUI plays enter, exit, revival, keyframes, spring and `pose` with its own animations, and the progress at fixed times is inside the limits of section 10 | The path of a move (only that it started) |
| The end of an exit comes from the SwiftUI completion, one time, in the window; a revived block gives none | Touch, VoiceOver, the keyboard |
| Reduced motion: no play, `left` at once, `always` plays (set by a launch argument) | That the app reads the system setting; frame rate and the off-main claim on a device |
| Pixels change: one screenshot in the middle of a 2 s fade has a middle value | How the motion looks to a person |

If the Zig library does not link for the simulator, AN10 stops and reports. It does not write a second parser.

## 10. Tests

| Layer | Test | Runs on | Mutants that it must kill |
|---|---|---|---|
| Parser | `vectors.json`: text, OS, the float list or the reason. Hostile texts (7.2). 15 mutants are killed today [AN2] | `anim-test`, Zig on Linux | AN2's list, and: `pose` read as `keyframes`; the limit of 64 frames removed |
| Oracle | Track cases in `vectors.py`: a list of plays, and the value at fixed times; `curve.zig` must give the same | `anim-test` | spring damping times 2; the blend drops the older play or adds in place of blending; delay not counted |
| `sample` twins | The frame cases of `vectors.json` | JVM, Swift on Linux | interpolation uses the wrong neighbour |
| Plan | The recordings `fade` and `motion` give `plays.jsonl`, byte-equal to the file in the tree, on both hosts | `android-batch-replay`, `ios-core-test` | LEAVE marks not sent; a nested mark without `global` plays; stagger index not reset for a new record; enters count exits |
| Registry | Scripted cases with a fake runner, one for each row of 6.2, in one file that both hosts read (`tests/mobile/anim/registry.cases`) | the same | `left` at the first end; an old token accepted; REVIVE turns the inner block; a removed node stays in a wait list; a second LEAVE gives a second `left` |
| Roc and boink | Expects for each word; goldens for both targets; `per_os`; refusals | `mobile-check`, `boink-test` | default of a spring field; `stagger=0` written |
| Player, Android | Section 10.1 | emulator (`android-device`), then the phone if the brief allows | easing dropped (linear); restart in place of blend; "add" in place of blend; a play dropped too early (a short one over a long one); a target that ignores the mask; frame loop does not stop; duration scale not read |
| Player, iOS | Section 10.1 | simulator, `ios.yml` | easing dropped; completion without the token; spring damping times 2; guard timer always fires; a play replaces the one before (curve, spring); an open layer at rest keeps its frame; the enter starts at each `onAppear` |

### 10.1 Equal behavior on two native engines

The two players are not compared with each other. Each is compared with the oracle, with the same cases and the same limits.

| Item | Rule |
|---|---|
| What is read | Android: the six drawn numbers of the node, from the debug probe. iOS: the progress that SwiftUI gives to an `Animatable` probe in the same transaction, turned into the six numbers with `sample` |
| When | At 25 %, 50 % and 75 % of each play, and 100 ms after its expected end. Each sample has its own time stamp from the frame |
| Value limit | The value must be between the smallest and the largest oracle value in the window of 50 ms before to 50 ms after the stamp, widened by 0.02 for opacity and scale, and by 2 % of the travel (at least 1 unit or 1 degree) for offsets and angles |
| Exact curve | More than the window, Android: with each play from its own first frame, each number is within 0.01 of the travel. The window alone does not kill "restart in place of blend": at 50 % of the time an `OutCubic` has done 87 % of the way, and the two rules differ by 0.06 [measured, AN6] |
| End of a curve exit | `left` not before the expected end less 17 ms, and not later than 250 ms after it |
| End of a spring exit | `left` in the window of the table in section 0 |
| Cases | 1: `OutCubic` enter. 2: three frames, linear. 3: spring enter, with its overshoot. 4: exit at 50 % of an enter. 5: revival at 50 % of an exit; no `left`. 6: a second `pose` at 50 % of the first. 7: reduced motion: no value between the ends, `left` in 100 ms; with `always`, case 1 |

On iOS `tests/ios/check.py` reads the traces of the app, and the shift of the start is judged for each play: plays that overlap start 0 to 34 ms after their calls (two frames, section 0), each with its own delay. The checker judges the overlap with "blend", the one rule of both OSes.

iOS also has the exact curve limit of Android: each frame is within 0.01 of the travel, with each play from its own first frame. A sample carries the time when SwiftUI asks the probe, not the time of its frame, so a stamp may be 4 ms off. When SwiftUI leaves out a frame (a gap over 25 ms), the next stamp is late and is not judged. At such a gap, and when a second play starts, the clock of SwiftUI may move against the stamps by at most one frame; a play with no overlap may have one such move at any frame [measured once, with no gap]. With these tolerances a play that restarts is at 0.023 or more in case 6, and at 0.076 or more with springs, in each recorded trace [computed]; SwiftUI is below 0.01. Case 5 with a curve cannot tell the two (0.0095). The pixels of four cases (`Pixels` in `Probe.swift`) show that the built-in modifiers draw what the probe gets, within 0.05 of the opacity and 3 units. The case `still` gives the scale of the reading: it is 1.09 times the resting opacity, and 1 from 0.92 on [measured, both runtimes].

| Device item, Android | Check |
|---|---|
| idle | No frame callback in 2 s after the last play (D1) |
| inert | A tap on a button in a leaving column sends nothing; `uiautomator dump` does not show it as clickable (D2) |
| flip, flipenter, flipquiet, flipreduced, flipends | Each drawing of the window: the first one after the batch has the item at its old place, and the offset is the blend of the moves within 0.01 of the travel. Beside an enter; with a place that changes for another reason; reduced motion; background and rotation |
| blendshort, blendmask, blendmove | A short play ends over a long one (a `pose`, and a move after the duration scale fell): the value is its target from its end, with no jump, and the long play shows nothing. A `pose` that changes only the opacity does not touch the `dx` of the play below. Each frame within 0.01 of the travel of the blend |
| flipleave, switch | The exit of an item plays at its old place while the others move, also with a revival; nothing moves at REMOVE. A branch and the one that replaces it begin at the same place; state is kept (R2) |
| pixels | R1 on the screen: raw frames of `screenrecord` while two buttons change places 10 times. No frame shows a jump |
| rotation, background | During an exit: one `left`, no node stays |

The tool for Android is `tests/android/anim.py SERIAL APK [ITEM...]` with the app `tests/android/anim_tpl` (AN6). The probe `play` of `Probe.kt` runs a script of clicks inside the app at exact times and gives a trace: turns, the play log, and the six numbers of each node for each frame.

Not covered by a test: how the motion looks, 120 Hz, VoiceOver and TalkBack speech.

## 11. Plan

All rows need the `fmt` gate. A Sonnet row has a complete contract in this document. An Opus row has a design risk left.

| Row | Content | Files | Gate | After | Agent |
|---|---|---|---|---|---|
| AN2 (done, not merged) | Parser, curves, vectors; `anim_eval.zig` on the shared code. Merge commit c1557709 of `006-an2`; drop 28e9d177 | `hostlib/anim/{spec,curve,anim_test,cross}.zig`, `platforms/macos/engine/anim_eval.zig`, `tests/mobile/anim/vectors.{py,json}`, `build.zig` | passed: `anim-test`, `macos-engine-test`, the macOS and Android steps on Linux. Open: the Mac run | - | manager |
| AN3 (done) | `boink_anim_parse` and `boink_anim_reason` (7.3); `state` becomes `pose`; `repeat`, `alternate`; limits of 7.2 that are not built; track cases; the library for the Android ABIs and `aarch64-ios-simulator` (with `no_panic`); size record | `hostlib/anim/{c.zig,boink_anim.h}`, `tests/mobile/anim/vectors.{py,json}`, `build.zig` | `anim-test`, `macos-engine-test` | AN2 | Sonnet |
| AN4 | Roc API, schema, wire: section 5.1 less `play:`; attribute `pose`; refusals (`slide`, the text for `<boink:frame>`); the correct text for D4 | `packages/mobile/{MobileAnim.roc,boink.zon,boink_mobile.h}`, `zig/boink/src/schema.zig`, `tests/mobile/{wire-v1.json,wire.lock,mutants.py}`, `tests/boink/target_mobile_anim` | `mobile-check`, `mobile-mutants`, `mobile-parity`, `boink-test` | the words of section 7; beside AN3 | Sonnet |
| AN5 | Kotlin core: JNI parse, plan, registry, `sample`, play log, `registry.cases`. Remove `Play`, `outro`, `animMs`. Check the INTRO block rule (hole 7) | `platforms/android/engine/{jni,jni_test}.zig`, `host/core/.../{Anim,Plan,BoinkEngine,Host,Mirror,Props,Wire}.kt`, `AnimTest.kt`, `DisposalTest.kt`, `tests/mobile/anim/registry.cases` | `android-batch-replay`, `android-engine-test` | AN3, AN4 | Sonnet |
| AN6 (done) | Compose player: tracks, layers, session scope, duration scale, `always`; D1; D2 with focus | `host/app/.../{Player,Views,MainActivity,Probe}.kt` | `android-batch-replay` (compile), `android-apk` with new size limits | AN5 | Opus |
| AN7 (done) | Example `motion`, recording `motion`, the cases of 10.1 on the emulator | `examples/android/motion/`, `tests/android/{motion.steps,motion.out,device.py}`, `tests/mobile/parity/motion/`, `build.zig` | `android-linux-test`, `mobile-parity`, `android-device` on the emulator | AN6 | Sonnet |
| AN8 | (done) a: moves (FLIP) in Compose. b: exits out of the flow in lists and switches | `host/app/.../{Player,Views}.kt` | as AN7, with the flip item | AN7 | Opus |
| AN9 | Swift core on Linux (section 9), with the same `registry.cases` | `platforms/ios/host/Core/`, `build.zig` step `ios-core-test` | `ios-core-test` on Linux | AN3, AN4, and the cases file of AN5. The `fade` recording exists | Sonnet |
| AN10 (done; Q4 is open) | SwiftUI replay app, script, workflow | `platforms/ios/host/App/`, `scripts/ios.sh`, `.github/workflows/ios.yml`, `tests/ios/` | the workflow run | AN9 | Opus |
| AN11 | User docs, refusal texts, CHANGELOG | `docs/ANIMATION_DESIGN.md` 10, `docs/BOINK_SCHEMA.md`, `CHANGELOG.md` | docs checks | AN7; AN10 when it is done | Sonnet |
| AN12 | Taken in by row K2 of `docs/KEYFRAMES_DESIGN.md` 4 (Android; iOS is K3). Row K1 refuses `play:` on the other targets | `MobileAnim.roc`, `boink.zon`, `Plan.kt`, `Player.kt`, `Plan.swift`, `Player.swift` | as AN5 and AN7 | K1 (done), K2 (done) | Opus |
| AN13 (done) | D3: the macOS and DVUI players reverse from the drawn value | `platforms/macos/host/Anim.swift`, `engine/anim_eval.zig`, `platforms/dvui/host/tween.zig` | `macos-linux-spec`, the DVUI tests, the Mac run | AN2 | Sonnet |

| Group | Rows | Rule |
|---|---|---|
| Android ships | AN2 to AN7, AN11 | Needed for 0.0.6. No iOS row is before them |
| iOS proof | AN9, AN10 | In 0.0.6 by the user's decision. They run beside AN6 and AN7. If AN10 is late, the release note says that iOS has the Swift core and no simulator run |
| Wanted | AN8a (done) | Without it `animate:flip` type-checks and does not play, as in 0.0.5 |
| First to drop | AN12, AN13 | Each is alone; none blocks another row |

Later, not 0.0.6: the live iOS host (about 8 rows: a Roc archive for iOS, platform files, `Host.swift`, all controls, tests), moves of rows in `<list>`, router transitions, gestures, size and color, shared elements, `pose` on the desktop hosts, a `frame` subscription on mobile.

### 11.1 Risks

| # | Risk | Answer |
|---|---|---|
| R1 | Compose draws one frame at the new place before the move offset applies | Closed in AN8 [measured, emulator]: 540 raw frames of the screen (54 for each move of 1 s), the largest step is 1 px of 23 px; the trace gives the offset of each drawing exactly. With an offset that comes one frame late, the same check sees the jump of 23 px in each move. No Boink `Layout` is needed |
| R2 | A wrapper that takes a node out of the flow makes its children lose state | Closed in AN8 [measured, emulator]: there is no wrapper, see 6.5. A scrolled list in a branch that leaves and comes back keeps its scroll; a field beside the branch keeps focus, keyboard and text while the branch leaves and when it comes back (`switch` of `anim.py`) |
| R3 | Two `withAnimation` calls in one main-thread turn (a `pose` and an INTRO of one node) do not keep their own timing | They do [AN10]: an exit, a `pose` and an enter of one batch, in 5 processes on each runtime. The condition is the `@State` rule of 3.2. No fallback is used |
| R4 | An INTRO flag set before the first frame of a new view gives no play | It plays from `onAppear` of the node [AN10]; the first frame is the closed state; a view that goes and comes again starts nothing |
| R5 | The `.removed` completion of a SwiftUI spring is much later than the visible rest | Measured for the default spring: 1.48 s after the start, that is 0.21 s after the settle time (1.27 s), 3 to 20 ms inside the limit of 10.1. The fallback is used: `.logicallyComplete(after:)` with the settle time gives `left` at 1.29 to 1.32 s |
| R6 | The Zig library does not link into the simulator app | It links and runs [AN10]. The target has the version: `aarch64-ios.17.0-simulator` (without it the linker warns that the library is newer than the app) |
| R7 | The app does not build with `swiftc` alone, without an Xcode project | It builds in 36 s with `xcrun --sdk iphonesimulator swiftc`, an `Info.plist` and an ad hoc signature [AN10]. No project file |
| R8 | Many parts on Android cost too much in the draw phase | Closed in AN6 [measured, emulator, `cost` of `anim.py`]: 100 `pose` plays at the same time take 1.2 to 1.4 ms of the UI thread for a frame in a release build (one play: 0.5 ms), and 6 to 8 ms in a debug build (one play: 1.2 ms). The time is in the animation phase (parts and layer updates); traversal and draw take below 0.1 ms. 100 moved items take 5.6 ms in a debug build, less than 100 `pose` plays in the same run (8.6 ms) [AN8]. Not measured on a phone |
| R9 | The block of an INTRO is not the block of its first node (hole 7) | Closed in AN5: it is not, and the base handle in `d` gives the block (6.1). No wire change |
| R10 | "Plays add" is not the rule of SwiftUI | Closed (BLEND): found by AN10 (3.3); Q4 is decided for "blend", and the Android player blends (4.1). Nothing on iOS changes |

### 11.2 Measured in the simulator

One run of `ios.yml` ([50557334933](https://github.com/Karakatiza666/roc-boink/actions/runs/50557334933)): iPhone 16 with iOS 18.5 and iPhone 17 with iOS 26.2 (the oldest and the newest runtime of the runner image `macos-15`). "Exact" is the largest distance of a frame from the oracle, as a part of the travel (limit 0.01). "If plays add" is the same for the rule "add", which is not used any more, with no tolerance of the stamps. All samples of 10.1 are inside their window on both. No guard line.

| Case | Exact, 18.5 / 26.2 | If plays add | `left` after LEAVE, ms (window) |
|---|---|---|---|
| 1 `OutCubic`, 600 ms | 0.004 / 0.004 | same | 632 / 620 (583 to 850) |
| 2 three frames, 900 ms | 0.001 / 0.001 | same | 933 / 930 (883 to 1150) |
| 3 spring 1, 100, 10 | 0.001 / 0.003 | same | 1317 / 1315 (878 to 1520) |
| 4 exit in an enter | 0.001 / 0.006 | same: two layers | 650 / 665 (583 to 850) |
| 5 revival, curve | 0.001 / 0.002 | 0.010 / 0.009 | none, as wanted |
| 5 revival, spring | 0.002 / 0.005 | 0.147 / 0.111, over the limit of 10.1 | none at the revival |
| 6 second `pose`, curve | 0.004 / 0.008 | 0.017 / 0.012 | |
| 6 second `pose`, spring | 0.004 / 0.004 | 0.128 / 0.154, over the limit of 10.1 | |
| 7 reduced, launch argument | no value between the ends | | 1 / 1 (0 to 100) |
| 7 reduced, system setting | no value between the ends | | 1 / 1 (0 to 100) |
| 7 reduced, with `always` | 0.004 / 0.002 | same | 633 / 637 (583 to 850) |
| the recording `fade` | 0.005 / 0.005 | 0.072 / 0.032; on 18.5 over the limit of 10.1 | 232, 250 / 206, 212 (183 to 450) |

## 12. Questions for the user

| # | Question | Recommendation |
|---|---|---|
| Q1 | May the state attribute be named `pose`, not `motion`? | Yes. `Motion` is already the model-held value, KT1 adds `Html.motion`, and DVUI has an attribute `motion` |
| Q2 | (The premise was wrong: SwiftUI does not add, see Q4.) May the Android player overlap plays as SwiftUI does, in place of the Compose default (restart from the drawn value)? | Yes. It is the only way to the same path on both OSes. With the defaults, the two differ by up to 0.58 of the travel during one duration |
| Q3 | `play:` on mobile (AN12) is row K2 of `docs/KEYFRAMES_DESIGN.md`. Decided 2026-12-20: Android in 0.0.6 after K1; iOS (K3) later | Yes. It must not hold the Android release |
| Q4 | May the shared overlap rule change from "plays add" to "blend", `v = v + (target_i - v) * f_i` from the oldest play to the newest? It is what SwiftUI does, and SwiftUI cannot be changed | Decided: yes. The Android player, `tests/android/anim.py`, the track vectors and the checks of iOS use it (4.1, 6.1). The path has no jump, also for springs. Nothing on iOS changes |

## 13. Not verified

| Item | Where it is checked |
|---|---|
| What a real device does: 120 Hz, frames under load | a device |
| iOS 17: the minimum version has no runtime on the runner image (oldest: 18.5). The app is compiled for it | a device, or an image with that runtime |
| The exact mapping of mass, stiffness and damping to the Compose solver, in numbers (SwiftUI: done, 11.2) | AN7, case 3 |
| The background rule of section 6.4 on iOS: the app calls it, no case sends the app to the background | the live iOS host |
| An offset that starts in the placement block gives a correct first frame | Done in AN8 (R1): it does |
| `CoroutineScope(AndroidUiDispatcher.Main)` outside a composition for `Animatable`; what a change of the duration scale does to a running play | Done in AN6: it works; a running play keeps its scale |
| The block of an INTRO record | Done in AN5 (R9): the node at `d` |
| Hit testing follows the layer transform on both OSes | Android: done in AN7 (`anim-hit`: a `pose` moves a button; a tap where it is drawn clicks it, a tap where it was does not). iOS: later |
| That SwiftUI plays two-state layers off the main thread in this structure (the talk says it for built-in attributes) | not planned for 0.0.6: needs a device and a profiler |
| The Mac run of AN2 (the Swift player against the same specs) | the Mac CI |
| The design file of KT1 (`.tmp/design/kt1-keyframe-timeline.md`) is not on this machine | `docs/ANIMATION_DESIGN.md` 11.5 says what was reconstructed |

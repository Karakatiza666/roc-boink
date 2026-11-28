# Our Stylo patches

The rule of `../blitz/README.md` applies: we patch actual bugs and missing features only, and accept the library's own choices.

Blitz styles documents with Stylo (crates.io `stylo`, Servo's and Firefox's CSS engine; upstream
is <https://github.com/servo/stylo>), built in its `servo` mode. The desktop host builds it
**with these patches applied**, as the Blitz crates, anyrender_vello and accesskit_atspi_common
are (`../blitz/README.md`, `../anyrender/README.md`, `../accesskit/README.md`):
`scripts/desktop.sh blitz` (run by `host`) unpacks the crate named in `source` (from cargo's
registry cache, else from `https://static.crates.io`, checked against the SHA-256 in `source`,
which is crates.io's checksum of the crate), applies `series` with `git apply` in
`.tmp/desktop/stylo-src/stylo`, and stamps it; the host's `[patch.crates-io]` entry points
there. Besides `stylo`, only `stylo_atoms` is patched (`../stylo_atoms/README.md`: one atom
that 0002 names); `stylo_traits` and the other `stylo_*` crates stay as published.

**These patches are carried here, not sent upstream** (decided by the user on 2026-11-22). We
open no upstream issue or PR for them; this README documents each one so that it can be carried
through Stylo updates. Each patch is one self-contained commit (`git format-patch
--zero-commit`; the author line is a placeholder). **Upstream version they apply to:**
`stylo 0.24.0` (the version Blitz `6636442` uses). Checked there: `cargo test --lib` of the
crate (8 passed), Blitz's tests with the crate patched in (`../blitz/README.md`, 0033), and the
host's suites. 0002 and 0003 (desktop work queue Q8, 2026-11-23): `cargo test --lib` of the
crate with `stylo_atoms` patched in (8 passed, no new warnings), Blitz's tests (470 passed, the
same 2 failed; `../blitz/README.md`, 0035–0037) and the host's suites. 0004–0006 (desktop
work queue Q8a and Q8b, 2026-11-23): `cargo test --lib` of the crate (8 passed, no new
warnings), Blitz's tests with the crate patched in (`../blitz/README.md`, 0038) and the host's
suites. 0007 (desktop work queue Q8d, 2026-11-24): `cargo test --lib` of the crate,
Blitz's tests with the crate patched in, and the host's suites (results in the 0007 entry). 0008
(desktop work queue Q8e, 2026-11-24): Blitz's tests with the crate patched in
(`../blitz/README.md`, 0045) and the host's suites. 0009 (animation step D4, 2026-11-25): the
host's suites (`parity/builtin/builtin_reduce` fails without it). 0010 (animation engines step
E2, 2026-11-26): the host's suites (`parity/builtin/builtin_gen_back` fails without it).

## 0001 Enable accent-color for Servo

- **File:** `0001-Enable-accent-color-for-Servo.patch` (+1 −1, 1 file).
- **Milestone:** desktop work queue Q4 (`docs/gpu/blitz-design.md` 12).
- **What / why:** CSS UI 4 7.1 defines `accent-color` (`auto | <color>`, all elements,
  inherited, computed "the keyword auto or a computed color", animation "by computed value
  type"). Stylo built it for Gecko only (`properties/longhands.toml`: `engine = "gecko"`), so
  in Servo mode the property did not parse and Blitz could not read it (a missing feature).
  The patch drops the engine line, so both engines build it, with the type, computed value and
  animation Stylo already has for Gecko (`ColorOrAuto`, like `caret-color`), and gives it
  `servo_restyle_damage = "repaint"` (a change repaints, as `caret-color`; the default would
  rebuild the box).
- **Without it:** `accent-color` is dropped at parse time (its computed value reads ""), and
  Blitz patch 0033 does not compile (`InheritedUI` has no `accent_color`).
- **Touches:** `properties/longhands.toml` (`[accent-color]`).
- **Covered by:** `tests/desktop/queue/accent.txt` (its `expect css` lines read the computed
  `accent-color` of an input, an inherited one and Tailwind's `accent-primary`; its pixel
  golden needs Blitz 0033 too). **Measured** (2026-11-23): with an empty `series` (and 0033
  removed, which needs it) the `expect css` lines fail with "" and 2,892 pixels of the golden
  differ; with 0033 kept the host does not build. blitz-tests `accent_color` (Blitz 0033).
- **Rebase risk:** low (two lines of a table).
- **Drop when:** upstream builds `accent-color` for Servo.
- **Look for:** `[accent-color]` in `properties/longhands.toml` without `engine = "gecko"`.

## 0002 Add prefers-reduced-motion for Servo

- **File:** `0002-Add-prefers-reduced-motion-for-Servo.patch` (+46 −1, 2 files).
- **Milestone:** desktop work queue Q8 (step A1 of `docs/ANIMATION_DESIGN.md`).
- **What / why:** [Media Queries 5](https://drafts.csswg.org/mediaqueries-5/#prefers-reduced-motion)
  §12.1: `prefers-reduced-motion` "is used to detect if the user has requested the system
  minimize the amount of non-essential motion it uses", values `no-preference | reduce`;
  `no-preference` "Indicates that the user has made no preference known to the system. This
  keyword value evaluates as false in the boolean context." Servo's media feature list
  (`servo/media_features.rs`) did not have it, so `(prefers-reduced-motion: reduce)` and
  `(prefers-reduced-motion: no-preference)` both evaluated false and Tailwind's
  `motion-safe:` and `motion-reduce:` never applied (a missing feature). The patch adds a
  `prefers_reduced_motion: bool` to Servo's `MediaData` (the device's media-query state), a
  setter and a getter on `Device`, and the feature with Gecko's evaluator (the same enum
  and logic as `gecko/media_features.rs`).
- **Without it:** both queries are false (measured below); Blitz 0035 does not compile
  (`MediaData` has no such field).
- **Needs:** `stylo_atoms` 0001 (the feature's static atom; `atom!` does not compile
  without it).
- **Touches:** `device/servo.rs` (`MediaData`, `Device::set_prefers_reduced_motion`,
  `prefers_reduced_motion`), `servo/media_features.rs` (`PrefersReducedMotion`,
  `eval_prefers_reduced_motion`, the table: 15 to 16 entries).
- **Covered by:** `tests/parity/specs/anim_motion.scm` (plain `@media` rules and Tailwind's
  `motion-safe:`/`motion-reduce:` in both modes). **Measured** (2026-11-23): with the
  feature's table entry removed from the patched source, every line fails (`#rm` and the
  Tailwind paragraph stay black). blitz-tests `reduced_motion` (Blitz 0035).
- **Rebase risk:** low (the struct gains a field: a new upstream field or constructor of
  `MediaData` conflicts).
- **Drop when:** upstream Servo-mode Stylo lists `prefers-reduced-motion`.
- **Look for:** `prefers-reduced-motion` in `servo/media_features.rs`.

## 0003 Use the starting style for Servo's transitions

- **File:** `0003-Use-the-starting-style-for-Servo-s-transitions.patch` (+19 −9, 1 file).
- **Milestone:** desktop work queue Q8 (step A2).
- **What / why:** [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#defining-before-change-style)
  §3.3: "Define starting style for an element as the after-change style with
  @starting-style rules applied in addition." "If an element does not have a before-change
  style for a given style change event, the starting style is used instead of the
  before-change style to compare with the after-change style to start transitions", that is
  for "elements that were not rendered or part of the DOM during the previous style change
  event". Stylo resolved the starting style only for Gecko (`maybe_resolve_starting_style`
  was `cfg(feature = "gecko")`); Servo's `process_animations_for_style` compared with the old
  style alone and started nothing for a new element (a missing feature). The function is now
  built for both engines (its "display changed from none" check written inline, as the
  helper it used is Gecko-only), and the Servo path uses its result as the before-change
  style of the element: for `might_need_transitions_update` and
  `update_transitions_for_new_style`. The rule's parsing stays behind
  `layout.css.starting-style-at-rules.enabled` (Blitz 0036 sets it).
- **Without it:** a new element with a `@starting-style` shows its final value at once
  (measured below).
- **Touches:** `matching.rs` (`maybe_resolve_starting_style`, Gecko's `process_transitions`
  call, Servo's `process_animations_for_style`).
- **Covered by:** `tests/parity/specs/anim_starting.scm` (plain CSS and Tailwind v4's
  `starting:opacity-0`: 0, 0.5 at 500 ms, 1; and again after a re-show). **Measured**
  (2026-11-23): without 0003 in `series` every value is 1. blitz-tests `starting_style`
  (Blitz 0036).
- **Limits:** pseudo-elements get their starting style from 0006.
- **Rebase risk:** medium (`process_animations_for_style` is a busy function).
- **Drop when:** upstream uses the starting style in the Servo path.
- **Look for:** a call of `maybe_resolve_starting_style` in Servo's
  `process_animations_for_style`.

## 0004 Start no transition from CSS Animations' values in Servo

- **File:** `0004-Start-no-transition-from-CSS-Animations-values-in-Se.patch` (+104 −7, 2
  files).
- **Milestone:** desktop work queue Q8a.
- **What / why:** [CSS Transitions 1](https://drafts.csswg.org/css-transitions-1/#starting)
  §3: "define the before-change style as the computed values of all properties on the
  element as of the previous style change event, except with any styles derived from
  declarative animations such as CSS Transitions, CSS Animations ([CSS3-ANIMATIONS]), and SMIL
  Animations ([SMIL-ANIMATION], [SVG11]) updated to the current time. Likewise, define the
  after-change style as the computed values of all properties on the element based on the
  information known at the start of that style change event, but using the computed values
  of the animation-* properties from the before-change style, excluding any styles from CSS
  Transitions in the computation, and inheriting from the after-change style of the parent.
  Note that this means the after-change style does not differ from the before-change style
  due to newly created or canceled CSS Animations." And: "Note that above rules mean that
  transitions do not start when the computed value of a property changes as a result of
  declarative animation (as opposed to scripted animation)." Servo's
  `process_animations_for_style` broke this twice (a bug):
  - it updated the CSS Animations (`update_animations_for_new_style`) before the
    transitions, so a new animation's first value went into the before-change style
    (`apply_active_animations`) but not into the after-change style (cascaded before the
    animation existed): `transition: opacity` plus a new opacity animation started a
    transition (a `transitionrun`, canceled at the next resolve); `transform` and Tailwind's
    `animate-bounce` the same;
  - an animation that ended without a forwards fill gives no value at the current time, so
    `apply_active_animations` left its last value (from the previous resolve) in the
    before-change style, and a transition ran from it to the base value (in the harness,
    from 0.5 to 1 over the 300 ms transition, after a 1 s fade).

  Gecko does neither: its animation-only restyles start no transitions (`process_animations`
  returns early `for_animation_only`), and it creates CSS Animations in a sequential task after
  the traversal, so its transitions see the animations as they were. The patch updates the
  transitions first (the after-change style was cascaded with those animations), and gives the
  before-change style, for the properties of the element's CSS Animations that have no value
  at the current time (`ElementAnimationSet::properties_without_animated_value_at`, new),
  their values from the old style cascaded without animation rules
  (`without_stale_animation_values`, new; one extra cascade, only in the style change where
  an animation stops giving a value).
- **Without it:** `parity/anim/anim_mix` fails (measured below).
- **Touches:** `matching.rs` (`process_animations_for_style`, new
  `without_stale_animation_values`), `servo/animation.rs` (new
  `properties_without_animated_value_at`).
- **Covered by:** `tests/parity/specs/anim_mix.scm` (`#m1`: `transition: opacity 300ms` and
  a 1 s fade added by a class; `#m2`: Tailwind's `transition` and `animate-bounce`; a
  `transitionrun` handler on their parent). **Measured** (2026-11-23): with 0004 reversed in
  the patched source, `anim_mix` fails on 5 lines: two `transitionrun` ("mix run") when the
  animations start, `#m1` at 0.5 (not 1) 10 ms after its fade ended, with a running
  `transition opacity`, a third `transitionrun` then, and `expect animating` still true.
- **Limits:** the stale-value part is for elements, not pseudo-elements (their part of the
  path has no primary style to cascade with); 0007 gives pseudo-elements both parts. The old style
  is cascaded with the current parent, so an inherited animated property whose animation
  ended and whose parent changed in the same style change takes the new inherited value.
- **Rebase risk:** medium (`process_animations_for_style`, also edited by 0003 and 0006).
- **Drop when:** upstream's Servo path updates transitions before animations and keeps no
  stale animated value in the before-change style.
- **Look for:** `properties_without_animated_value_at` or an equivalent in
  `servo/animation.rs`.

## 0005 Cascade again without a CSS animation that was canceled in Servo

- **File:** `0005-Cascade-again-without-a-CSS-animation-that-was-cance.patch` (+6, 1 file).
- **Milestone:** desktop work queue Q8a (found by its test).
- **What / why:** [CSS Animations 1](https://drafts.csswg.org/css-animations-1/#animations)
  §3: "An animation does not affect the computed value before the application of the
  animation (that is, when the animation-name property is set on an element) or after it is
  removed." When `animation-name` stopped naming a running animation,
  `update_animations_for_new_style` marked it canceled but not the set dirty, so
  `process_animations` did not cascade the style again; the style had been cascaded with
  the animation's value at the current time, and kept it. Once the set was empty Blitz
  stopped restyling the element, so the value stayed (a bug). The patch marks the set dirty
  when an animation becomes canceled.
- **Without it:** removing Tailwind's `animate-bounce` left the element at its last bounce
  offset (`translateY(-5px)` here) until something else restyled it.
- **Touches:** `servo/animation.rs` (`update_animations_for_new_style`).
- **Covered by:** `tests/parity/specs/anim_mix.scm` (`#m2` after its class is removed:
  `transform: none`). **Measured** (2026-11-23): with 0005 reversed, `anim_mix` fails on one line: `#m2`'s
  transform stays `matrix(1, 0, 0, 1, 0, -4.998977)`.
- **Rebase risk:** low.
- **Drop when:** upstream recascades after canceling an animation.
- **Look for:** `self.dirty = true` in the cancel loop of `update_animations_for_new_style`.

## 0006 Use the starting style for Servo's pseudo-element transitions

- **File:** `0006-Use-the-starting-style-for-Servo-s-pseudo-element-tr.patch` (+41 −9, 1 file).
- **Milestone:** desktop work queue Q8b.
- **What / why:** [CSS Transitions 2](https://drafts.csswg.org/css-transitions-2/#defining-before-change-style)
  §3.3 (as for 0003): "If an element does not have a before-change style for a given style
  change event, the starting style is used instead of the before-change style to compare
  with the after-change style to start transitions", and §3: "The owning element of a
  transition refers to the element or pseudo-element to which the transition-property
  property was applied that generated the animation." 0003 resolved the starting style for
  the element only: Servo's `process_animations_for_pseudo` passed pseudo-elements
  (`::before`, `::after`) none, so a new `::before` with a `@starting-style` rule showed its
  final value at once (a missing feature; Gecko styles pseudo-elements as elements and
  resolves theirs). `maybe_resolve_starting_style` takes the pseudo-element and the
  element's primary style and cascades the pseudo-element's rules with its
  `@starting-style` rules included (`RuleCascadeFlags::STARTING_STYLE`) as a pseudo-element of
  the element (`cascade_style_and_visited_for_pseudo_with_default_parents`, the way
  `process_animations_for_pseudo` cascades its animations).
- **Without it:** no transition on a new pseudo-element (measured below).
- **Touches:** `matching.rs` (`maybe_resolve_starting_style`, `process_animations`,
  `process_animations_for_pseudo`, `process_animations_for_style`).
- **Covered by:** `tests/parity/specs/anim_starting.scm` (`#s3::before`: `opacity` from 0
  with a 1 s transition; `expect animations #s3 1`, its `transitionrun` at each show).
  **Measured** (2026-11-23): with 0006 reversed, `anim_starting` fails on its two new lines:
  `#s3` has no animation and its log no `s3 run`.
- **Rebase risk:** medium (the same functions as 0003 and 0004).
- **Drop when:** upstream resolves the starting style of pseudo-elements in the Servo path.
- **Look for:** a `PseudoElement` argument of `maybe_resolve_starting_style`.

## 0007 Give Servo's pseudo-elements the CSS Animations rules of transitions

- **File:** `0007-Give-Servo-s-pseudo-elements-the-CSS-Animations-rule.patch` (+93 −11, 1 file).
- **Milestone:** desktop work queue Q8d.
- **What / why:** [CSS Transitions 1](https://drafts.csswg.org/css-transitions-1/#starting)
  §3, as for 0004: the before-change style has "any styles derived from declarative
  animations such as CSS Transitions, CSS Animations ... updated to the current time", the
  after-change style excludes only "any styles from CSS Transitions in the computation", and
  "transitions do not start when the computed value of a property changes as a result of
  declarative animation (as opposed to scripted animation)"; and "The owning element of a
  transition refers to the element or pseudo-element to which the transition-property
  property was applied" (CSS Transitions 2 §3). Servo's pseudo-elements broke both halves (a
  bug):
  - a pseudo-element's matched rules do not include its CSS Animations
    (`process_animations_for_pseudo` adds them after the update), so its after-change style
    had none, while the before-change style had them updated to the current time: every
    restyle of an animating `::before` with a `transition` on the animated property started
    a transition (in the harness, one `transitionrun` during the fade);
  - 0004's stale-value part was for elements only, so when the fade ended without a forwards
    fill a transition ran from its last value back to the base value.

  The patch cascades a pseudo-element's after-change style with its animations at the current
  time (`pseudo_style_with_animations`, new; one extra cascade of an animating
  pseudo-element per style change) before the transitions are updated, and lets
  `without_stale_animation_values` cascade the old style as a pseudo-element of the element
  (`cascade_style_and_visited_for_pseudo_with_default_parents`, as 0006 does for the
  starting style).
- **Without it:** `parity/anim/anim_mix` fails (measured below).
- **Touches:** `matching.rs` (`process_animations_for_pseudo`,
  `without_stale_animation_values`, `process_animations_for_style`, new
  `pseudo_style_with_animations`).
- **Covered by:** `tests/parity/specs/anim_mix.scm` (`#m3::before`: `transition: opacity
  300ms` and the 1 s fade added by a class on `#m3`; the `transitionrun` handler of its
  parent). **Measured** (2026-11-24, each half reversed in the patched source, the host
  rebuilt): without 0007, `anim_mix` fails on 4 lines: `#m3` has a running `transition
  opacity` beside its fade, two "mix run" in the log (one during the fade, one after its
  end). Without the after-change half alone: the same 4 lines. Without the stale-value half
  alone: 4 other lines: a "mix run" and a running `transition opacity` on `#m3` after the
  fade ended, and `expect animating false` fails.
- **Limits:** the old style of a pseudo-element is cascaded with the element's current
  primary style (the same limit as 0004's for an inherited property).
- **Rebase risk:** medium (the same functions as 0004 and 0006).
- **Drop when:** upstream's Servo path gives pseudo-elements their animations in the
  after-change style and no stale animated value in the before-change style.
- **Look for:** `pseudo_style_with_animations`, or animation rules in the matched rules of a
  pseudo-element.

## 0008 Keep Servo's finished CSS animations that fill forwards

- **File:** `0008-Keep-Servo-s-finished-CSS-animations-that-fill-forwa.patch` (+12 −3, 2 files).
- **Milestone:** desktop work queue Q8e (`docs/gpu/blitz-design.md` 12). **Patch rule:** a
  bug against the spec.
- **What / why:** [CSS Animations 1](https://drafts.csswg.org/css-animations-1/#animation-fill-mode)
  `animation-fill-mode: forwards`: "After the animation ends (as determined by its
  animation-iteration-count), the animation will apply the property values for the time the
  animation ended." Servo dropped every finished animation from the element's set at the
  end of the restyle that saw it finish (`process_animations_for_style`), so the next
  restyle of the element (any class change) cascaded without the fill, and the value went
  back to the base value. [Web Animations 1](https://drafts.csswg.org/web-animations-1/#relevant-animation)
  4.6.7 also counts such an animation relevant ("in effect"), which Blitz 0045's
  `get_animations` reports. A finished animation that fills forwards (or both) now stays in
  the set (`Animation::fills_forwards`); a finished one without such a fill and a completed
  transition still go.
- **Without it:** blitz-tests `a_forwards_fill_survives_a_later_restyle` (opacity 0.3, the
  base value, after a class change; 1 with the patch) and
  `get_animations_keeps_a_finished_animation_that_fills` fail (measured, 2026-11-24, before
  the patch was written); `parity/anim/anim_events` (`expect animations #boxes 1 subtree`).
- **Touches:** `matching.rs` (`process_animations_for_style`), `servo/animation.rs`
  (`Animation::fills_forwards`).
- **Covered by:** the blitz-tests above (`../blitz/README.md`, 0045) and the parity scripts.
- **Rebase risk:** low (one `retain`). **Drop when:** upstream keeps finished animations that
  fill. **Look for:** `fills_forwards`, or a `retain` of finished animations in
  `process_animations_for_style`.

## 0009 Read Servo's animation and transition times at the time the style gave

- **File:** `0009-Read-Servo-s-animation-and-transition-times-at-the-t.patch` (+11 −4, 1 file).
- **Milestone:** animation step D4 (`docs/gpu/blitz-design.md` 12, "D4: built-in kinds").
  **Patch rule:** a bug against the spec.
- **What / why:** a transition or an animation ends at its start time plus its duration (CSS
  Transitions 1; [Web Animations 1](https://drafts.csswg.org/web-animations-1/#animation-effect-phases-and-states)
  4.5.4: the after phase starts at the end time). Stylo keeps a computed `<time>` as f32
  seconds, and Servo's animation code read it with `as f64`: `200ms` became 0.2000000029 s.
  At the end time the transition or animation was still running (`expect animating`, the
  leave end check, `transitionend`), and it ended at the next tick after it. The web host
  ends it at the end time, so the shared parity scripts differed at an exact end time.
  Durations and delays are now read through the f32's shortest decimal form (`seconds`:
  `200ms` is 0.2), the time the style gave.
- **Without it:** `parity/builtin/builtin_reduce`: `expect animating false` at 200 ms (the
  200 ms transition of `#css` still runs) and `expect count #box 0` (the leave waits for it).
- **Touches:** `servo/animation.rs` (`seconds`; `start_transition_if_applicable`,
  `maybe_start_animations`).
- **Covered by:** the parity scripts (`tests/parity/builtin`).
- **Rebase risk:** low (four reads). **Drop when:** upstream keeps times as f64 or reads
  them without the f32 error. **Look for:** `seconds() as f64` in `servo/animation.rs`.

## 0010 Composite Servo's CSS animations with the value without them

- File: `0010-Composite-Servo-s-CSS-animations-with-the-value-with.patch` (+38 −1, 1 file).
- Milestone: animation engines step E2 (`docs/gpu/blitz-design.md` 12, "E2: generic
  kinds"). Patch rule: a bug against the spec.
- What / why: an animation effect composites with the underlying value, the value
  without it ([Web Animations 1](https://drafts.csswg.org/web-animations-1/#the-effect-stack)
  5.4.4), and a missing 0% or 100% keyframe is the computed value without the animation (CSS
  Animations 1 3). Servo's `maybe_start_animations` builds the keyframes again each time the
  element's `animation` list changes (`update_from_other`), from the new style, and that style
  was cascaded with the element's running CSS Animations (their Animations level rule). So a
  running animation took its own current value as its underlying value: its implicit
  keyframes and an `add` composite held that value. Seen on the desktop when a `keyframes`
  FLIP (`translate(var(--boink-dx), var(--boink-dy))`, `animation-composition: add`) runs and
  a built-in starts on the same element (a REVIVE that moves): the FLIP stayed at 40 px (its
  20 px added to its own 20 px) and did not move. The underlying values now come from the
  base style cascaded again with the Animations level removed (`without_animations`, the same
  rule tree call as `resolve_style`); a style with no such rule is used as it is, so the first
  start of an animation costs nothing more.
- Without it: `parity/builtin/builtin_gen_back`: `#gb` transform `matrix(1, 0, 0, 1, 0, 40)`
  at 0 and 100 ms, not 20 and 10.
- Touches: `servo/animation.rs` (`ComputedKeyframe::generate_for_keyframes`,
  `IntermediateComputedKeyframe::without_animations`).
- Covered by: the parity scripts (`tests/parity/builtin/builtin_gen_back`).
- Limit: all the element's CSS Animations are removed, not only this one and the ones
  above it in the effect stack. Two animations of one property with `add` would composite on
  the value without both (not used by the host).
- Rebase risk: low (one function). Drop when: upstream builds the keyframes from a
  style without animations. Look for: `animation_values_from_style` read from
  `base_style` in `servo/animation.rs`.

## Updating the pin

The version is pinned by Blitz: `style = { version = "0.24.0", package = "stylo" }` in Blitz's
workspace `Cargo.toml`, and in our `source` (`name version sha256`). Move `source` when Blitz
moves to another Stylo (step 7 of `../blitz/README.md`, "Updating the pin": check
`git -C $D show NEW:Cargo.toml | grep stylo`). A `[patch.crates-io]` path entry only applies
while its version matches what Blitz asks for; a mismatch makes cargo warn that the patch was
not used, and Blitz 0033 then fails to compile. Run builds and tests memory-capped, one at a
time, as in that README.

1. **Find the new version's checksum**: the `cksum` of that version in
   `https://index.crates.io/st/yl/stylo`. It equals the SHA-256 of the `.crate` file.
2. **Rebase the patches** as in `../anyrender/README.md` step 2, in
   `.tmp/desktop/stylo-dev/repo`, with this directory's `series`. Drop a patch whose "Look
   for" is upstream. Move `../stylo_atoms` to the same version (0002 needs its atom).
3. **Write it back**: `git -C $R format-patch --zero-commit --no-signature -o
   "$ROOT/platforms/desktop/patches/stylo" new..ours`, replacing the old file; keep `series`.
4. **Move the pin**: write the new `name version sha256` into `source`.
5. **Apply and test**: `scripts/desktop.sh blitz`, `scripts/desktop.sh test` (`ui
   queue/accent`), and Blitz's tests with the patched crate (`../blitz/README.md`, 0033).
6. **Update this README**: the "Upstream version" sentence, the patch's Size and Touches.

When `series` is empty, delete the host's `[patch.crates-io]` entry for `stylo`.

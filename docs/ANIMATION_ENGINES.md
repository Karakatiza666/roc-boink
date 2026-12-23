# Animation engines: user functions, built-ins in Roc, one engine per platform

> Note (0.0.8): `<script module>` in this document is `<script public>` now, and the names that boink reads (`init!` and others) can stand in `<script>`. See [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md).

Read this first. This file is the design and the step log. For the API (the engines, the built-ins, the generic calls, your own animation function and a worked example), read `docs/ANIMATION_DESIGN.md` section 10. For the schema fields (`engine`, `fold`, `lowering`, the entries per frontend), read `docs/BOINK_SCHEMA.md` 19.0.

| Step | State | Where |
|---|---|---|
| E1, E2 | done: hosts play the generic `keyframes` kind (web, desktop) | 12, 12.4 |
| E3 | done: `packages/html/Anim.roc`, `packages/core/AnimSpec.roc`, the built-ins on `between`, `keyframes`, `move`, `move_between`, `measured` | 13 |
| E4 web | done: no per-kind code in `runtime.js` | 17 |
| E4 desktop | done: no per-kind code in `motion.rs` and `blitzview.rs`; a spec with no frames that is not `css` gives a check line | 18 |
| E5 | done: boink entries in `packages/html/boink.zon`, `engine`, R1 search order, `fold` templates | 14 |
| E6 | done: every app on `html.Anim`; `packages/core/Anim.roc` deleted | 15, 16 |
| E7 | done: user docs | `docs/ANIMATION_DESIGN.md` 10, `docs/BOINK_SCHEMA.md` 19.0 |
| E8 | open: a DVUI engine from its own module (6.3; design `.tmp/design/e8-dvui-tween.md`, plan rows E8a to E8e in `docs/BOINK_CONSOLIDATE.md`); T18 macOS (6.4). E8b done: `packages/dvui/Tween.roc` (22 expects), 3 typing cases. E8d partial: `packages/dvui/boink.zon` has `.engine = "dvui.Tween"`, the 4 directive entries and the arg sets `anim` and `animate`; golden `tests/boink/target_dvui_anim`; `examples/dvui/fade` builds, its script `fade.txt` is pending E8c (the verbs `expect tween`, `expect leaving`) | 9 |

Status: design, 2026-11-26, against master 58b6f33. Step E1 (web) is built: section 12. Step E3 (the modules, web gate) is built: section 13. Step E5 (boink) is built: section 14. Labels: [source] read in the named file, [measured] run, [inferred] reasoning, not checked.

## 0. Summary

| # | Decision |
|---|---|
| 1 | An engine is a Roc module with its own nominal animation type. `Anim` (the CSS engine, the default) moves to `packages/html/Anim.roc`. DVUI gets `packages/dvui/Tween.roc` later, macOS `packages/macos/MacAnim.roc` (T18). The frontend schema names the engine module of its directives. No phantom parameter is needed |
| 2 | The CSS engine has 3 wire kinds: `css` (phase attributes, as now), `keyframes` (exact keyframes, may name host variables), and the same `keyframes` on `data-boink-animate` (the host binds the FLIP delta variables). `fade`, `fly`, `slide`, `scale`, `blur`, `flip` become 3 to 6 lines of Roc each on top of `Anim.between`, `Anim.keyframes` and `Anim.move`. All of them are affine in `t`, so 2 exact keyframes replace the 26 samples |
| 3 | A user `animate:` function is ordinary Roc, called once when the view is built, with a symbolic delta (`d.dx` is the CSS text `var(--boink-dx)`). The host binds the variables per element and plays. No Roc call at run time; decision 8.1 holds for the CSS engine |
| 4 | `in:spin` resolves: a `<script>` name, then a name of an import (or `in:Spin.spin`), then the engine module of the target schema (`Anim.spin`). A kind is always a function of an options record. dev level 2 folds only the built-ins, from fold templates in the schema; markup.zig loses its `Anim` tables |
| 5 | The engine check is a `roc check` type error at the `.boink` line (A+): `in:spin` with `spin : {} -> Anim` on a DVUI target lowers to `Tween.intro(spin({}))`, a type mismatch. A target with no engine has no animation directives: a boink error |
| 6 | Hosts keep only generic machinery (phases, end detection, reduced motion, revival at the current progress, the FLIP record and the fix of leaving items, variable binding). Per-kind code leaves `runtime.js` and the Rust host |
| 7 | It works out. Plan in section 9: 8 steps, about 2 to 3 days of this session plus one desktop step |

## 1. Today: where per-kind code lives

| Place | Per-kind code | Ref |
|---|---|---|
| `packages/core/Anim.roc` | each kind writes its own spec text (`fade duration=.. delay=.. easing=..`, then its own fields) | [source] Anim.roc:31-89 |
| `runtime.js` `KINDS` | the closed state of each kind, the `custom` frames parser | [source] runtime.js:380-397 |
| `runtime.js` `SLIDE`, `motion` | the 7 longhands of `slide`, the measure of the open state | [source] runtime.js:406, 455-494 |
| `runtime.js` `flipSpec` | `data-boink-animate` plays as `flip`, any kind | [source] runtime.js:503-514, 545-567 |
| `motion.rs` `Kind`, `parse`, `closed`, `open` | a kind enum, default easings per kind, closed states, `SLIDE_X/Y`, `SLIDE_VARS` | [source] motion.rs:14, 50-51, 102-176 |
| `motion.rs` `FlipSpec` | FLIP fields; the play is an inline transform plus a transition | [source] motion.rs:214-245; blitzview.rs:902 |
| `blitzview.rs` | `slide` measure before the play | [source] blitzview.rs:860-866 |
| `markup.zig` `anim_attrs`, `anim_kinds`, `foldStatic` | Anim.roc's spec text again, in Zig, for dev level 2 | [source] markup.zig:261-283, 308-333 |
| `packages/core/boink.zon` | the 4 directives point at `core.Anim`; arg sets list the 7 kinds | [source] boink.zon:11-86 |
| `hostlib/engine` | none: INTRO, LEAVE, REVIVE, FLIP are generic hooks; `animBits` reads only the attribute name and a last `global` | [source] engine.zig:98-105, compile.zig:124-134 |

The engine needs no change for this design [inferred from the row above].

## 2. The model (answer 1)

### 2.1 What an engine is

| Part | CSS engine | DVUI engine (later) | macOS engine (T18) |
|---|---|---|---|
| Roc module, type | `html.Anim`, `Anim` | `dvui.Tween`, `Tween` | `macos.MacAnim`, `MacAnim` |
| Property vocabulary in frames | CSS declarations | DVUI numbers: `alpha`, `dx`, `dy`, `scale` | layer key paths: `opacity`, `transform.translation.y` |
| Easing | CSS easing text | none on the wire: Roc samples it (`Motion.ease`) | `c1x,c1y,c2x,c2y` (CAMediaTimingFunction) |
| Host player | WAAPI (web), `@keyframes` rules (desktop) | linear interpolation per frame in Zig | `CAKeyframeAnimation` |
| Wire grammar | `kind (name=value)* [always] [global]`, values encoded (8.5.7). Shared by all engines | same | same |

One animation is a value of one engine's type, so it belongs to one engine. It is reusable on every platform whose frontend schema names that engine (web and desktop share `html`, so both get `Anim`).

### 2.2 Distinct types, not `Anim(engine)`

| Option | For | Against |
|---|---|---|
| A. A nominal type per engine module (`Anim`, `Tween`) | simple types and messages ("expected Tween, found Anim"); each module is self-contained | `.global()` and `.always()` are 2 lines in each engine module |
| B. `Anim(e)` in core, `Anim(Css)` | one set of modifiers | a core module that every engine change touches (core is held by the desktop session); phantom parameters work in this Roc: the probe passes `Css.intro(Css.fade({}).global())` and rejects `Tween.intro(Css.fade({}))` with "has the type `Anim(Css)`, needs `Anim(Tween)`" at the argument [measured] `experiments/anim-engines/`; precedent `Prop(s, w)` [source] packages/dvui/Prop.roc:18 |

Choice: A, because B puts the engine-neutral type in core, which every engine change then touches. Both check equally well; B is a valid fallback if the user prefers the `Anim(Css)` spelling. The shared Roc is Str-level helpers (encode, timing, sampling) in a small core module `AnimSpec.roc`, which engines import. Probe B: section 11.

### 2.3 How a platform declares its engine

Both places, from one fact (the frontend):

| Where | What |
|---|---|
| Roc API (L3) | the vocabulary package aliases its engine: `Html.intro : Anim -> Attr(s)` (html), `Dvui.intro : Tween -> Attr(s)` (dvui). An L3 app cannot pass an `Anim` to DVUI's alias |
| Frontend schema (boink) | the four directive entries move from `packages/core/boink.zon` to the frontend's `.zon`, with `call`, `arg` and `module` of its engine. `html`: `Anim.intro`, `Anim.{arg}`, `html.Anim`. A frontend without entries has no animation directives |

The platform line selects the schema (TEMPLATE_TARGETS D6), so web and desktop both get `html`, and a DVUI app gets `dvui`.

## 3. The CSS engine's primitives (answer 2)

### 3.1 Wire kinds

| Kind | Attribute | Host does | Replaces |
|---|---|---|---|
| `css` | t, in, out | phase attributes (8.3), unchanged | - |
| `keyframes` | t, in, out | intro plays `frames`, outro plays them mirrored (`P%` to `100-P%`), `fill: both`. Variables `--boink-m-<prop>` in a frame: the host reads the computed `<prop>` of the element before the play and binds it | `fade`, `fly`, `slide`, `scale`, `blur`, `custom` |
| `keyframes` | animate | the FLIP record; for each moved element it binds `--boink-dx`, `--boink-dy` (px), `--boink-sx`, `--boink-sy` (old size / new size), plays `frames` once, `composite: add` on the web | `flip` |

Grammar: `keyframes duration=D delay=D easing=E frames=F [always] [global]`. `F` is a `@keyframes` body, encoded. A missing `0%` or `100%` is the element's own style (implicit keyframe; the two hosts already do this for the built-ins [source] runtime.js:483, motion.rs:193).

E1 change (the rules the design left open; built so on the web, section 12):

| Rule | As built |
|---|---|
| Bound values | `--boink-dx`, `--boink-dy`: a length with `px` (`-60px`), so `calc(var(--boink-dx) * 0.5)` is valid. `--boink-sx`, `--boink-sy`: a number with no unit (`1`). `--boink-m-PROP`: the computed value of PROP (`getPropertyValue`, the hyphen form: `--boink-m-padding-top`). Another `var(--boink-NAME)` stays as it is |
| When `m-` is measured | at the play, after the element's running motion is cancelled: a revival measures the element's own style, not the animated one |
| FLIP skip | a `keyframes` FLIP plays when the element moved (`dx` or `dy` not 0) or changed its size (`sx` or `sy` not 1). The old `flip` kind plays only on a move |
| FLIP fill | `fill: backwards` (for the delay), `composite: add`, as the old `flip`. t, in and out: `fill: both`, an intro that ended is cancelled (as the built-ins) |
| The counter | a `keyframes` spec on `data-boink-animate` is parsed when its template arrives and counts in `expect keyframes` (one per distinct spec text, shared with t, in and out). The old `flip` kind does not count |

### 3.2 Exact or sampled

Svelte's built-ins are affine in `t` (fade `opacity: t*o`, fly `translate(u*x, u*y)`, scale `scale(1 - sd*u)`, blur `blur(u*a)`, slide `height: t*h` and its paddings, flip `translate(u*dx, u*dy)`) [inferred from svelte/transition and svelte/animate as remembered; check at step E1]. Interpolating two keyframes with the effect easing then gives Svelte's values exactly. Today's hosts already play 2 keyframes for them [source] runtime.js:479-483. So:

| Constructor | Wire | Use |
|---|---|---|
| `Anim.between({ duration, delay, easing, closed : Str, open : Str ?? "" })` | 1 or 2 frames, exact | the built-ins, most user transitions |
| `Anim.keyframes({ ..., frames : List((Dec, Str)) })` | the frames as given, exact | multi-step CSS (`0%`, `60%`, `100%`) |
| `Anim.custom({ ..., css : (Dec, Dec -> Str) })` | 26 samples (as now) | Svelte's `css(t, u)` when it is not affine |
| `Anim.move({ ..., css : (Dec, Dec, Delta -> Str) })` | 2 frames when `css` is affine, else 26 | `animate:` (section 4) |
| `Anim.measured("height")` | `var(--boink-m-height)` | the open state of a size (slide) |

Roc cannot see from a function whether it is affine, so the rule is by constructor: `between` and `keyframes` are exact, `custom` and `move` always sample 26 frames. `Anim.move_between({ closed })` is the exact form for `animate:`; the built-in `flip` uses it.

### 3.3 Sizes

| Spec | Today (B) | New (B) [inferred, counted by hand] |
|---|---|---|
| `fade({})` | 38 | 67: `keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}` |
| `fly({ y: 20 })` | 79 | about 110 |
| `slide({})` | 74 | about 330 (closed 7 longhands at `0px`, open 7 `var(--boink-m-...)`) |
| `flip({})` | 50 | about 115 |

Each spec text sits once in a template's HTML. A template app with fade and flip grows by about 100 B; `slide` is the large one. Accepted under "size matters a little"; the alternative (a host table) is exactly the per-kind code that R3 removes.

### 3.4 The built-ins in Roc (R3)

```roc
fade = |o| between({ duration: o.duration, delay: o.delay, easing: o.easing, closed: "opacity: 0" })
fly = |o| between({ .., closed: "transform: translate(${num(o.x)}px, ${num(o.y)}px); opacity: ${num(o.opacity)}" })
slide = |o| {
	ps = match o.axis { X => ["width", "padding-left", ...], Y => ["height", "padding-top", ...] }
	between({ .., closed: ps.map(|p| "${p}: 0px").join_with("; ").concat("; overflow: hidden"),
		open: ps.map(|p| "${p}: ${measured(p)}").join_with("; ").concat("; overflow: hidden") })
}
flip = |o| move_between({ .., closed: "transform: translate(${dx}, ${dy})" })   # dx = "var(--boink-dx)"
```

A user's own transition uses the same calls. Nothing in a host knows `fade`.

### 3.5 What stays in hosts, and why

| Machinery | Why it cannot be Roc |
|---|---|
| Phases of `css` (Headless UI attributes, the style flush between them) | needs a style pass between two attribute writes, in one host turn |
| Playing frames (WAAPI, `@keyframes` rules registered once per spec) | per frame work; decision 8.1 |
| Binding variables: `--boink-m-*` (computed style before the play), `--boink-dx/dy/sx/sy` (rects) | layout values exist only in the host, after the ops |
| FLIP record before the ops, the fix of a leaving item (`position: absolute` at its old rect), unfix at REVIVE | rects before and after one batch's layout |
| End detection (no running animation under the range; 10 s guard), then `boink_left` | the host's animation sets |
| Revival at the current progress (`delay = -(1 - p) * duration`) | needs the running animation's progress |
| Reduced motion (`always` opt-out) | the OS or `matchMedia` setting at play time |
| Inert leaving nodes, the render law | host events and checks |

## 4. A user `animate:` function under CSS (answer 3)

Svelte: `fn(node, { from, to }, params) => { delay, duration, easing, css(t, u) }`, called by JS at each FLIP with real rects.

| Option | How | Cost | Verdict |
|---|---|---|---|
| a. Host calls Roc per FLIP batch with the rects; Roc returns frames | a new export that calls a function held by the template and returns text | a template holds only `Static` text today, so a function slot is a new `Attr` variant and op; a reentrant call between the ops and `phases`; Roc builds N frame lists per batch (10 items: about 10 KB of text, under 1 ms; 1,000 items: about 1 MB, a few ms) [inferred]; both hosts and the ABI change | no, for v1 |
| b. Symbolic delta (chosen) | `css(t, u, d)` with `d.dx = "var(--boink-dx)"` etc. is called when the view is built; the result has `calc()` and `var()`; the host binds the variables per element | 0 Roc calls at run time; one host rule (bind 4 variables); the wire grows by the `calc()` text | yes |
| c. Roc samples a grid of (dx, dy, t) | one frames list per grid point | size times the grid; values between grid points are wrong | no |

Option b is a restriction of Svelte, not a new form: the user writes the same `css` function, but `dx` is CSS text, so arithmetic is `calc()`:

```roc
wobble : {} -> Anim
wobble = |{}| Anim.move({ duration: 300, css: |t, u, d|
	"transform: translate(calc(${d.dx} * ${num(u)}), calc(${d.dy} * ${num(u)})) rotate(${num(u * 10)}deg)" })
```

| Svelte gives | Here |
|---|---|
| `from`, `to` rects | `dx`, `dy`, `sx`, `sy` as CSS variables (the four that `svelte/animate` flip uses) |
| arbitrary JS on numbers (`if dx > 100`) | no: the delta is not a Roc number. Only `calc()`, `min()`, `max()`, `clamp()` |
| `duration` as a function of distance (`sqrt(d) * 120`) | no in v1 (open question 4) |
| `tick(t, u)` | no (Svelte also discourages it); use `Motion` for values |
| `css(t, u)` with easing | yes, the same contract |

Hosts: the web substitutes the variables into the parsed frames text before `el.animate` (no reliance on `var()` in WAAPI) [inferred]. The desktop sets inline custom properties and uses the rule registered once per spec; Stylo already resolves `var()` in a registered `@keyframes` rule from inline custom properties: `slide` does so today, and its parity scripts pass on the desktop [source] motion.rs:51, 172; blitzview.rs:860-866; scripts/blitz.sh:298-299. The desktop FLIP then moves from "inline transform plus transition" (blitzview.rs:902) to a keyframes play; its stop and exact end rules (8.6.6) must be kept, so this is the riskiest host change (gate E3).

## 5. R1: how boink resolves `in:spin` (answer 4)

### 5.1 Search order

| # | Where | `.boink` | Lowering |
|---|---|---|---|
| 1 | a top-level name of a `<script>` (`ScriptInfo.names` [source] parse.zig:569) | `in:spin` | `Anim.intro(spin({}))` |
| 2 | an `import X exposing [spin]` line of a `<script>` (`ScriptInfo.imports` [source] parse.zig:567) | `in:spin` | `Anim.intro(spin({}))` |
| 3 | a qualified arg (the parser already keeps `.` in the arg [source] parse.zig:290) | `in:Spin.spin` | `Anim.intro(Spin.spin({}))` |
| 4 | the schema entry's `arg` pattern | `in:fade` | `Anim.intro(Anim.fade({}))` |

A script name shadows a built-in of the same name (as a JS import does in Svelte). `boink explain` shows which one: `static in:fade = Anim.intro(fade({})) (script)`. The rest of the lowering (value or `{}`, modifiers, the map entry at the arg) is the code of `staticCall` with one branch for the arg [source] gen.zig:1136-1156. gen still names no animation.

### 5.2 Value and arg forms

| Form | Rule |
|---|---|
| `in:spin`, `in:spin={{ turns: 2 }}` | a kind is a function of an options record, as the built-ins. `spin : {} -> Anim` for no options; defaults need a nominal record (`Spin := { turns : Dec ?? 1 }`, the 8.5.7.1 rule) |
| `in:custom={spin}` | still valid: `custom` is a built-in whose options are `Anim.Custom` |
| D3 value rule | unchanged: the value reads no template name [source] gen.zig:1115-1130. A script function is a constant |
| Modifiers | unchanged: `.global()`, `.always()` are methods of the engine type, so a user function's result takes them |

### 5.3 dev level 2 (`markup.zig` `foldStatic`)

Under R3 the built-in spec texts change, so the Zig copy must change too. Options:

| Option | Result |
|---|---|
| i. Keep `anim_kinds` in Zig, new texts | per-kind code stays, in boink |
| ii. Fold templates as schema data (chosen) | each arg-set entry gets `fold`, a spec text with typed holes: `keyframes duration={duration:int=400} delay={delay:int=0} easing={easing:css=linear} frames=0%{opacity:0}`. Each directive entry gets `attr` (`data-boink-in`). markup.zig expands a template; it names no kind. The test "foldStatic: Anim.roc's own expects" stays and reads the templates. `slide` with `axis: X` and every user name give null: level 1 with its reason, as a `<script>` name does now [source] markup.zig:451 |
| iii. No fold | any edit of a directive value needs a build |

## 6. R5 and R6: modules and the early check (answer 5)

### 6.1 Layout

| Module | Content | Owner today |
|---|---|---|
| `packages/core/AnimSpec.roc` (new, small) | `encode`, `decode`, `timing`, `tight`, `num`, `sample(css)`, `with_token` (for `always`, `global`); Str only | desktop session (core) |
| `packages/html/Anim.roc` (moved from core) | `Anim` type; `css`, `between`, `keyframes`, `custom`, `move`, `measured`; `fade` ... `flip`; `transition`, `intro`, `outro`, `animate`; `global`, `always` | this session (html) |
| `packages/html/boink.zon` | the 4 directive entries (`module = "html.Anim"`), arg sets with `fold` | this session |
| `packages/core/boink.zon` | no animation entries | desktop session (one deletion) |
| `packages/dvui/Tween.roc` (later) | `Tween` type, `between`, `alpha`/`dx`/`dy` frames, its own `fade`; easing sampled with `Motion.ease` | DVUI target work |
| `packages/macos/MacAnim.roc` (T18) | `MacAnim` type, key path frames, CA timing | T18 |

`Motion` stays in core: values are engine-free (row E of the animation doc).

### 6.2 The check: type checker, through the schema (chosen)

| Case | Who finds it | Where |
|---|---|---|
| `in:fade` on a target with no engine (DVUI before E8d, macOS before T18) | boink: `UNKNOWN DIRECTIVE`, plus the hint "the dvui target has no animation engine" | the attribute |
| `in:fade` on DVUI with `Tween` | `roc check`: `Tween.fade` does not exist (the map entry at the arg, as for `in:fdae` today) | the arg |
| `in:spin` with `spin : {} -> Anim` on DVUI | `roc check`: `Tween.intro` expects `Tween`, finds `Anim` | the arg (mapped) |
| an L3 DVUI app with `Dvui.intro(Anim.fade({}))` | `roc check` | the call |
| a spec from an attribute hole (dynamic text) | no check; the host plays an unknown kind as nothing (instant) | run time |

Why the type checker and not a boink allow-list: the user function is Roc, so only Roc knows its type; a boink list would only know the built-in names. The schema only selects the attach function; the types do the check. It needs no new boink code beyond moving the entries.

### 6.3 DVUI fit (not built)

| Need | Shape |
|---|---|
| Engine hooks | the DVUI adapter implements `leave`, `intro`, `revive`, `flip` (the engine already calls them when present [source] engine.zig:98-105) |
| Player | each frame, for each playing node: `p = clamp((now - start - delay) / duration)`, then a linear interpolation between the two frames around `p`, written to the node's `alpha` and offset. About 150 lines of Zig [inferred] |
| Spec | `tween duration=300 delay=0 frames=0%{alpha:0;dy:20}4%{...}...`: Roc samples the easing (`Motion.ease`) into 26 frames, so the host has no easing code |
| Why not Roc per frame | a leaving block is frozen: no hole calls, no subscriptions [source] ANIMATION_DESIGN.md 4.2. A Roc-per-frame engine needs the host to call a pure function outside the model each frame (option a of section 4, per frame). Not needed: `Motion` with `<boink:frame>` already covers values in live blocks |

### 6.4 macOS fit (T18)

| Hook | Core Animation |
|---|---|
| INTRO, LEAVE | `CAKeyframeAnimation` per key path from `frames`, `keyTimes` from the offsets, `timingFunction` from `easing=c1x,c1y,c2x,c2y`; LEAVE then `shp_left` at its end; table rows: `removeRows(withAnimation:)` and `boink_left` at once |
| REVIVE | restart from the presentation layer's value (the progress rule of 3.5) |
| FLIP | frames before the batch; additive `CABasicAnimation` (`isAdditive`, the analogue of `composite: add`) with `--boink-dx/dy` substituted |
| Reduced motion | `NSWorkspace.accessibilityDisplayShouldReduceMotion` |

So T18 needs only generic players, and its built-ins are Roc in `MacAnim.roc`.

## 7. Migration (answer 6)

| Item | Change | Behaviour |
|---|---|---|
| `import core.Anim` (23 files in `packages/ui`, `examples`, `tests`) | `import html.Anim` | none |
| `Anim.fade({})`, `fly`, `slide`, `scale`, `blur`, `flip`, `custom`, `css` | same names, same option records | same values (2-frame plays as today; `custom` still 26 samples) |
| `Html.transition/intro/outro/animate` | aliases of `html.Anim` | none |
| `.boink` templates | none (the schema now points at `html.Anim`) | goldens change in the import line and spec text only |
| `tests/parity/builtin`, `flip`, `dialog`, `nest`, `ui`, `anim`, `frame` | none in the scripts | the expected values must hold on both hosts: the gate of E2 and E3 |
| `expect keyframes N` | still one registration per spec text | same counts |
| `packages/ui` (`Anim.css` plus `Ui.css` phase rules) | import only | `css` kind unchanged |
| `tests/boink/check_map_builtin`, `anim_*` goldens | regenerated | the error columns stay |

## 8. What does not change

The engine, `compile.zig` `animBits`, the op set (INTRO 12, LEAVE 13, REVIVE 14, FLIP 15), the attribute names, `|local`/`|global`/`|always`, the `place = each_item_root` rule, `Motion`, `<boink:frame>`.

## 9. Step plan (answer 7)

Owners: S = this session (boink, html, web); D = the desktop session (Rust host, packages/ui, hostlib/engine, packages/core .roc). Core changes need D's agreement.

| Step | Work | Owner | Depends | Gate |
|---|---|---|---|---|
| E0 | Agreement: D accepts `core/AnimSpec.roc`, the removal of the core directive entries and `core/Anim.roc` at E6 | S asks D | - | written yes |
| E1 | Done 2026-11-26 (web, section 12). Hosts accept the generic kind, old kinds stay. Web: `keyframes` on t/in/out and animate, `--boink-m-*` measure, `--boink-dx/dy/sx/sy` binding | S | - | new parity part `tests/parity/builtin/` `#gen` (a `keyframes` fade, a `measured` slide, a `keyframes` flip) gives the same values as the old kinds at fixed times on the web; each new rule fails with it reverted |
| E2 | The same on the desktop: frames rules, measure by names found in the frames, FLIP as a keyframes play with inline variables; keep the 8.6.6 stop and exact-end rules | D | E1 (the parity part) | the E1 part passes on the desktop with the web's values; all `flip_*` scripts still pass |
| E3 | Done 2026-11-26 on the web (section 13): `html/Anim.roc` and `core/AnimSpec.roc`: `between`, `keyframes`, `move`, `move_between`, `measured`; the built-ins on them; `custom` kept. No app switched (E6) | S (html), D agrees (core) | E0, E1, E2 | Roc expects for every built-in spec; new parity dir `tests/parity/engines/` on the web with the expected values of `builtin` and `flip`; `roc check` type probe; the desktop half waits for E2 (`engines_desktop.roc` draft) |
| E4 | Done 2026-11-26: web half (section 17), desktop half (section 18). Hosts drop per-kind code: `KINDS`, `SLIDE`, `flipSpec` (web); `Kind`, `closed`, `open`, `SLIDE_*`, `FlipSpec` (desktop) | S (web), D (desktop) | E3 | `grep -n 'fade\|slide\|flip' runtime.js motion.rs` finds no kind dispatch; parity on both hosts; release size of the 79 apps stated |
| E5 | Done 2026-11-26 (section 14). boink: the 4 entries move to `html/boink.zon`; the schema's `engine` names their module (`html.Anim`, one line); R1 search order (5.1); `fold`, `attr` and `inert` schema fields; markup.zig `anim_attrs`/`anim_kinds` replaced by the template expander; the "no engine" hint | S | E3 | goldens; new `tests/boink/anim_user` (`in:spin` from `<script>`, `in:Spin.spin`, a script `fade` shadowing, `animate:wobble`) with an L3 twin, equal ops; `check_map` case: a name of another engine's type fails at its `.boink` column; level 2 test: a literal `fade` edit folds, a script name gives level 1 |
| E6 | Done 2026-11-26 (sections 15, 16). Migration of 7 and deletion of `core/Anim.roc` and the core entries. S part (15): `Html.transition`, `intro`, `outro`, `animate` take `html.Anim`; examples, tests/boink, `todos_flip.txt`. D part (16): `packages/ui`, the parity and desktop apps, the type probe on a second engine, the deletion | D (its files), S (html, examples, tests/boink, tests/e2e) | E5 | `scripts/ci.sh` full; parity on both hosts |
| E7 | Done 2026-11-26 (`docs/ANIMATION_DESIGN.md` 10, `docs/BOINK_SCHEMA.md` 19.0, the table at the top of this file). Docs: ANIMATION_DESIGN.md new section, BOINK_SCHEMA.md (entries per frontend, `fold`), README of engines | S | E6 | review |
| E8 | Open (rows E8a to E8e of `docs/BOINK_CONSOLIDATE.md`): DVUI `Tween` engine (6.3); T18 macOS uses 6.4. E8b done; E8d partial (the schema, the golden, `examples/dvui/fade` without its script step) | DVUI target work, T18 | E6, T6 | a DVUI fade and leave at fixed times (`examples/dvui/fade/fade.txt`, in `dvui-tpl` after E8c) |

## 10. Open questions (answer 8): decided 2026-11-26 as recommended; the user may override

| # | Question | Recommendation |
|---|---|---|
| 1 | Where does the CSS `Anim` live: `packages/html` (CSS is the HTML frontend's) or stay in `packages/core`? | html. It also keeps most of the work out of core, which D holds |
| 2 | Distinct type per engine, or `Anim(engine)` phantom? | distinct (2.2) |
| 3 | `animate:` user functions: symbolic delta (b) or a Roc call per FLIP batch (a)? | b. Revisit only if an app needs numeric branching on the delta |
| 4 | Distance-based FLIP duration (Svelte `sqrt(d) * 120`) | not in v1; later a `duration_per_px` field that hosts apply (generic, not per kind) |
| 5 | May a `<script>` name shadow a built-in (`fade`)? | yes, as a Svelte import; `boink explain` shows the source |
| 6 | dev level 2 for directives: fold templates in the schema, or drop folding? | templates (5.3 ii) |
| 7 | Wire kind name `keyframes` (long, readable) or `kf` | `keyframes`; the size is per template, not per node |
| 8 | Keep the 26-sample `custom` next to exact `keyframes`? | yes: it is the Svelte `css(t, u)` contract for curves that are not affine |
| 9 | DVUI engine: host interpolation with Roc-sampled easing, or Roc per frame? | host interpolation (6.3) |

## 11. Probes and risks

| Item | State |
|---|---|
| Phantom `Anim(e)` with typed attach functions (`experiments/anim-engines/`) | [measured] `roc check`: good.roc no errors; bad.roc one type mismatch, `Anim(Css)` against `Anim(Tween)`, at the argument column |
| `var()` in a registered `@keyframes` rule with inline custom properties on the desktop | works today for `slide` [source, parity scripts pass]; FLIP use is gate E2 |
| WAAPI and `var()` | avoided: the web host substitutes the text |
| Affinity of Svelte's built-ins | [inferred]; E3 checks the values against the current parity expectations, which match Svelte's 2-keyframe plays |
| Desktop FLIP rewrite (transition to keyframes) | the main risk: its stop and the exact end at an integer ms (8.6.6) must be kept |
| `slide` spec size (about 330 B) | accepted, or a short variable name (`--m-height`) |

## 12. E1 result (web, 2026-11-26)

### 12.1 Wire as built

| Attribute | Spec | Web host (`platforms/web/www/runtime.js`) |
|---|---|---|
| `data-boink-t`, `-in`, `-out` | `keyframes duration=D delay=D easing=E frames=F [always] [global]` | `KINDS.keyframes` is the `custom` parser: decoded `F`, each `P%{n:v;n:v}` is a WAAPI keyframe at offset `P/100`. The intro plays the frames, the outro plays them back (offset `1 - o`, reversed). `fill: both` |
| same, `F` names `var(--boink-m-PROP)` | as above | at the play, after the element's old motion is cancelled: `getComputedStyle(el).getPropertyValue(PROP)` is put in the text of each frame value |
| `data-boink-animate` | `keyframes ...` (same grammar) | the FLIP record as for `flip`; for each moved element: `dx = old.left - new.left`, `dy = old.top - new.top` (text `Npx`), `sx = old.width / new.width`, `sy = old.height / new.height` (text `N`; `1` if the new size is 0), put in the frames, then one play: `fill: backwards`, `composite: add` |
| any other kind on `data-boink-animate` | as before | plays as `flip` |

Examples (the `#gen` part, all 200 ms linear):

| Element | Spec |
|---|---|
| `#gfade` (`fade`) | `keyframes duration=200 delay=0 easing=linear frames=0%25{opacity:0}` |
| `#gslide` (`slide`, y) | `keyframes duration=200 delay=0 easing=linear frames=0%25{height:0px;padding-top:0px;padding-bottom:0px;margin-top:0px;margin-bottom:0px;border-top-width:0px;border-bottom-width:0px;overflow:hidden}100%25{height:var(--boink-m-height);padding-top:var(--boink-m-padding-top);...;border-bottom-width:var(--boink-m-border-bottom-width);overflow:hidden}` (517 B; fade 67 B, this FLIP 151 B) |
| `#ga` to `#gd` FLIP | `keyframes duration=200 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}` |
| `#ga` to `#gd` intro | the `#gfade` spec plus ` always global` |
| `#ga` to `#gd` outro | the `#gfade` spec |

Generic machinery: the same code as for the old kinds (`specs` and the counter, `motion` revival at the current progress, reduced motion and `always`, `settle` end check, `playing` and `global`, `fix` and `unfix` of a leaving item).

### 12.2 Gate

| Script (`tests/parity/builtin/`) | Holds the `keyframes` kind to | Values |
|---|---|---|
| `builtin_gen` | `builtin_motion` (#fade, #slide) | intro at 0, 100, 200 ms: opacity 0, 0.5, 1; height 10px, 20px; overflow hidden, visible. Outro at 100, 150 ms: 0.5, 0.25; 10px, 5px. Items (`always global` intro): 0.5 at 100 ms; no outro (not global). `expect keyframes 0`, then 4, still 4 after a second show |
| `builtin_gen_revive` | `builtin_revive` | shown again at 100 ms of the outro: 0.5, 0.75, 1 and 10px, 15px, 20px at +0, +50, +100 ms |
| `builtin_gen_reduce` | `builtin_reduce`, `flip_reduce` | instant fade and slide; the `always global` intro plays (0.5 at 100 ms); the FLIP and the outro are instant |
| `builtin_gen_flip` | `flip_reorder` | reverse: -60, -20, 20, 60 px; half at 100 ms; a second reverse from there: 30, 10, -30, then 15, -15; `none` at the end |
| `builtin_gen_leave` | `flip_leave` | `#gb` leaves: `position: absolute`, opacity 1, 0.5; `#gc`, `#gd` 20 then 10; reverse at 100 ms: 10, 50, -40, then 25, -20 |
| `builtin_gen_back` | `flip_revive` | `#gb` back at 100 ms of its outro: static, no style, opacity 0.5 to 1, transform 20 to 10; `#ga` -20 to -10, `#gc` and `#gd` -10 |

The part `#gen` (`#toggle4`) registers its specs only when it shows, so the old scripts keep their counts (`builtin_once` 9, `builtin_custom` 3).

### 12.3 For E2 (desktop)

| Item | Contract |
|---|---|
| Scripts | add the 6 `builtin_gen*` scripts to `scripts/blitz.sh` (they are not in its list yet). `builtin_desktop.roc` has the same `#gen` part |
| Frames | the decoded `frames` is the intro rule's body; the outro rule has each `P%` as `(100 - P)%` (as `custom`, 8.5.7.3) |
| `--boink-m-PROP` | set the inline custom property `--boink-m-PROP` to the computed PROP before the play; find the names in the frames text (`var(--boink-m-` ...`)`) |
| FLIP | set `--boink-dx: Npx`, `--boink-dy: Npx`, `--boink-sx: N`, `--boink-sy: N` inline, play the rule once (additive to the element's own transform); keep the 8.6.6 stop and exact-end rules |
| Counter | one registration per distinct `keyframes` spec text, also on `data-boink-animate`: `builtin_gen` expects 4 |

### 12.4 E2 result (desktop, 2026-11-26)

| Item | Desktop host (`platforms/blitz/host/src/motion.rs`, `blitzview.rs`) |
|---|---|
| Frames | `Kind::Keyframes` has the rules of `custom`: the intro rule is the decoded `frames`, the outro rule has each `P%` at `(100 - P)%` |
| `--boink-m-PROP` | the names come from the frames text at parse; at the play, after the old motion stops and a style pass, each inline `--boink-m-PROP` is the resolved PROP; the end or a stop removes them |
| FLIP | inline `--boink-dx`, `--boink-dy` (`Npx`), `--boink-sx`, `--boink-sy` (1 when the new size is 0), then the intro rule as an inline `animation` (fill `backwards`) with `animation-composition: add`: the delta is added to the element's own transform, as on the web. Plays on a move or a change of size. Stop and exact end as 8.6.6 of `docs/ANIMATION_DESIGN.md` |
| Two animations on one element | a built-in and a `keyframes` FLIP share the inline `animation` as one list; Stylo patch 0010 makes the running one keep its underlying value when the list changes |
| Counter | `data-boink-animate` values are registered at TEMPLATE; `builtin_gen` gives 4 |
| Gate | the six `builtin_gen*` scripts pass in `scripts/blitz.sh ui` with the web's values; details and revert checks in `docs/gpu/blitz-design.md` 12, "E2: generic kinds" |

## 13. E3 result (modules, web gate, 2026-11-26)

### 13.1 Modules

| Module | Content |
|---|---|
| `packages/core/AnimSpec.roc` (new) | `AnimSpec :: [].{}`, Str only, for every engine: `timing`, `tight`, `style` (declarations in the short form `name:value;...`), `frames` (a `@keyframes` body from `(t, text)` pairs), `sample` (26 samples of `css(t, u)`), `num`, `encode`, `decode`, `always`, `global` (the token rules on the spec text) |
| `packages/html/Anim.roc` (new) | the CSS engine: the nominal type `Anim :: { spec : Str }` (option A of 2.2), distinct from `core.Anim` |
| `packages/core/main.roc` | exposes `AnimSpec` (one line) |
| `packages/html/main.roc` | exposes `Anim` |
| `packages/core/Anim.roc`, `Html.roc` | not changed. `Html.transition`, `intro`, `outro`, `animate` still take `core.Anim` until E6 |

### 13.2 API of `html.Anim` as built

| Call | Type | Wire |
|---|---|---|
| `between` | `{ duration : U64 ?? 400, delay : U64 ?? 0, easing : Str ?? "linear", closed : Str, open : Str ?? "" } -> Anim` | `keyframes`, frame `0%` is `closed`, frame `100%` is `open` (no frame if `open` is empty) |
| `keyframes` | `{ duration, delay, easing, frames : List((Dec, Str)) } -> Anim` | `keyframes`, the frames as given. `t` is 0 to 1 (`0.6` is `60%`), not a percent |
| `move` | `{ duration, delay, easing, css : (Dec, Dec, Delta -> Str) } -> Anim` | `keyframes`, 26 samples of `css(t, u, delta)`; for `animate` |
| `move_between` | `{ duration, delay, easing, closed : (Delta -> Str) } -> Anim` | `keyframes`, frame `0%` is `closed(delta)`; for `animate` |
| `measured` | `Str -> Str` | `measured("height")` is `var(--boink-m-height)` |
| `Delta`, `delta` | `{ dx : Str, dy : Str, sx : Str, sy : Str }` | `var(--boink-dx)`, `var(--boink-dy)`, `var(--boink-sx)`, `var(--boink-sy)` |
| `custom` | `Custom -> Anim` (as core) | `custom ... frames=` with 26 samples; the same text as `core.Anim.custom` |
| `css` | `{} -> Anim` | `css` |
| `fade`, `fly`, `slide`, `scale`, `blur`, `flip` | the option records and defaults of `core.Anim` | see 13.3 |
| `always`, `global`, `text` | `Anim -> Anim`, `Anim -> Str` | `always` before `global`, each once; `always` does not change `css` |
| `transition`, `intro`, `outro`, `animate` | `Anim -> Attr(s)` | `data-boink-t`, `-in`, `-out`, `-animate` |

Rules of the text:

| Rule | As built |
|---|---|
| Declarations | `between`, `keyframes`, `move`, `move_between` write each frame body in the short form (`AnimSpec.style`): `"transform: translate(0px, 20px); opacity: 0"` is `transform:translate(0px,20px);opacity:0`. The split is on `;` and the first `:`, so a `;` in a CSS string value is not supported |
| `custom` | not in the short form: its text is byte-equal to `core.Anim.custom`, so its parity values cannot change |
| Easing | the easing of the whole play (WAAPI `easing`), as for the old kinds |
| Names in this module | the module is `Anim` in `packages/html` (the design name). An app that imports both engines names one with `as`: `import html.Anim as CssAnim` (the temporary alias until E6; the type probe uses it) |

The built-ins in Roc (`packages/html/Anim.roc`):

| Built-in | Call |
|---|---|
| `fade` | `between({ .., closed: "opacity: 0" })` |
| `fly` | `between({ .., closed: "transform: translate(${x}px, ${y}px); opacity: ${opacity}" })` |
| `slide` | `between({ .., closed: 7 longhands at 0px and overflow hidden, open: the same 7 at measured(p) and overflow hidden })` |
| `scale` | `between({ .., closed: "transform: scale(${start}); opacity: ${opacity}" })` |
| `blur` | `between({ .., closed: "filter: blur(${amount}px); opacity: ${opacity}" })` |
| `flip` | `move_between({ .., closed: \|d\| "transform: translate(${d.dx}, ${d.dy}) scale(${d.sx}, ${d.sy})" })` |

### 13.3 Exact or sampled

| Built-in | Svelte's curve in `t` (`u = 1 - t`) | Affine | Wire |
|---|---|---|---|
| `fade` | `opacity: t * o` | yes | exact, 1 frame |
| `fly` | `translate(u * x, u * y)`, `opacity: target - od * u` | yes | exact, 1 frame |
| `slide` | `height: t * h` and the paddings, margins, borders | yes | exact, 2 frames (open measured) |
| `scale` | `scale(1 - sd * u)`, opacity as `fly` | yes | exact, 1 frame |
| `blur` | `blur(u * amount)`, opacity as `fly` | yes | exact, 1 frame |
| `flip` | `translate(u * dx, u * dy) scale(t + u * sx, t + u * sy)` | yes (each function argument) | exact, 1 frame |
| `custom`, `move` | any | not known | sampled, 26 frames |

No built-in is sampled. The check is the parity gate: the old kinds play 2 keyframes with the effect easing, and the new specs give the same values at every checked time (13.5). The old `flip` played a translate only; the new one also has `scale(sx, sy)` (Svelte's flip). With equal sizes (`sx = sy = 1`) the values are the same.

### 13.4 Distinct types (`roc check` probe)

| File (`tests/parity/engines/types/`) | Content | `roc check` [measured] |
|---|---|---|
| `good.roc` | both engines in one app (`import core.Anim`, `import html.Anim as CssAnim`), each attach function with its own engine's value | no errors |
| `bad.roc` | `CssAnim.intro(Anim.fade({}))`, `Anim.outro(CssAnim.fly({ y: 20 }))`, `Html.transition(CssAnim.fade({}))` | 3 errors `type mismatch` at the columns 33, 60 and 101 of the argument |

The message says "The type involved is: Anim. The difference is inside this type, but it is not visible in this display": the two types have the same name, so the message does not name the module. A distinct name per engine (`Tween`, `MacAnim`) gives a clear message; for two `Anim` types it is only the column.

### 13.5 Parity gate (web)

`tests/parity/engines/engines_web.roc` is the builtin app (without `#gen`) and the flip app in one page on `html.Anim`, with the same ids and the same layout (the flip lists first). `scripts/parity-web.sh` runs it after the flip part; `PARITY_ENGINES_DIR` sets another directory. `engines_desktop.roc` is the desktop draft (only the platform line differs); `scripts/blitz.sh` does not run it yet (E2).

| Script | Copy of | Holds |
|---|---|---|
| `engines_motion` | `builtin_motion` | fade, fly, slide, scale, blur mid-way and at the end; intro with a delay; outro |
| `engines_reduce` | `builtin_reduce` | reduced motion: instant built-ins, `always` plays |
| `engines_revive` | `builtin_revive` | revival at 100 ms of the outro, all kinds |
| `engines_always` | `builtin_always` | `global().always()` under reduced motion; `custom` instant |
| `engines_custom`, `engines_custom_revive` | `builtin_custom`, `builtin_custom_revive` | `custom` (26 samples). The count is `expect keyframes 7`, not 3: the lists add 4 specs at the start |
| `engines_flip_reorder`, `_leave`, `_revive`, `_reduce`, `_remove` | `flip_*` | FLIP reorder (half way, a second reverse), leave, revive, reduced motion with `always`, drop-self |
| `engines_user` | new | `swish`, a user transition on `keyframes` (3 frames): opacity 0, 0.4, 0.8, 0.9, 1 and translateX 40, 25, 10, 5, 0 px at 0, 50, 100, 150, 200 ms; the outro back; revival at 100 ms; `expect keyframes 4`, then 5 |
| `engines_glide` | new | `glide`, a user `animate:` function on `move`: `translate(calc(dx * u), calc(dy * u * 0.5))`. Reverse: -30, -10, 10, 30 px, then -15, -5, 15 at 100 ms; a leave; reduced motion instant |

All the expected values of the copied scripts are unchanged; only the count of `engines_custom` differs.

Finding (host, not E3), fixed (2026-11-26):

| Item | Result |
|---|---|
| Fault | the web host recorded the old rects of a keyed list's items at that list's FLIP op. On `#drop`, `#b2` went from `#list2` before the FLIP op of `#ulist`, so the delta of `#ulist`'s items had 20 px less than the move on the screen (they jumped 20 px, then moved the rest) |
| Fix | `runtime.js` `flipFirst`: a pre-pass over the batch's ops records the rects for all FLIP ops before the first op of the batch (docs/ANIMATION_DESIGN.md 8.6.1, 8.6.5) |
| `engines_glide` leave step | dy 40, 40, 60 px (was 20, 20, 40); y move (half) 20, 20, 30 px (was 10, 10, 20) |
| Test | `tests/parity/flip/flip_batch.txt`: two keyed lists, an item of `#xlist` removed (then inserted) above `#ylist` in the same batch as a reverse of `#ylist` |

### 13.6 Mutants

Each mutant is one literal replacement, then the test with a time limit (`roc test` 300 s, a parity run 600 s), then the file back. Scripts: `.tmp/e3/mutants.sh` (Roc expects), `.tmp/e3/pmutants.sh` (parity, web).

| Mutant | File | Change | Roc expects | Parity (web) |
|---|---|---|---|---|
| baseline | html/Anim.roc | a comment | pass | - |
| fade-frames | html/Anim.roc | `fade` closed `opacity: 0.1` | 7 failed | `engines_motion` 9 failed |
| easing-dropped | html/Anim.roc | `between` always `linear` | 10 failed | - (the scripts use `linear`) |
| slide-measured-off | html/Anim.roc | `slide` with no open frame | 2 failed | `engines_motion` 1 failed (overflow) |
| delta-text | html/Anim.roc | `delta.dx` is `var(--boink-x)` | 5 failed | (dx and dy swapped) `engines_flip_reorder` 13, `engines_glide` 12 failed |
| flip-no-scale | html/Anim.roc | `flip` without `scale(sx, sy)` | 2 failed | - (equal sizes) |
| between-open-dropped | html/Anim.roc | `between` drops `open` | 3 failed | - |
| always-dropped | html/Anim.roc | `always` returns its argument | - | `engines_reduce` 3, `engines_flip_reduce` 3 failed |
| encode-space | AnimSpec.roc | a space is kept | 3 failed | - |
| encode-lowerhex | AnimSpec.roc | `%xx` in lower case | 2 failed | - |
| always-after-global | AnimSpec.roc | `always` after `global` | 1 failed | - |
| global-twice | AnimSpec.roc | `global` added again | 1 failed | - |
| frames-offset | AnimSpec.roc | `t * 10` in place of `t * 100` | 3 failed | - |
| style-not-tight | AnimSpec.roc | values not `tight` | 1 failed | - |
| move-samples | AnimSpec.roc | 25 samples, not 26 | 2 failed | - |

All 14 mutants fail a test; the baseline passes.

### 13.7 Sizes

Spec text per built-in, default options (B):

| Spec | `core.Anim` | `html.Anim` | Change |
|---|---|---|---|
| `fade({})` | 39 | 67 | +28 |
| `fly({})` | 77 | 117 | +40 |
| `fly({ y: 20 })` | 78 | 118 | +40 |
| `slide({})` | 68 | 538 | +470 |
| `scale({})` | 79 | 107 | +28 |
| `blur({})` | 79 | 105 | +26 |
| `flip({})` | 60 | 172 | +112 |

The new texts are the ones of the Roc expects in `packages/html/Anim.roc`. Each text is once per template (a static attribute), not once per node.

Release wasm (`scripts/roc-build-app.sh <roc> size <app> <out> release`), information only [measured]:

| App | Raw (B) | gzip -9 (B) |
|---|---|---|
| `engines_web.roc` on `html.Anim` | 88,924 | 36,767 |
| the same app on `core.Anim` (`swish` as `custom`, `glide` as `flip`; a local probe, not in the tree) | 86,533 | 36,278 |
| Change | +2,391 (+2.8 %) | +489 (+1.3 %) |

An L3 app builds its view in the wasm, so the change is mostly the Roc code of `AnimSpec` (`style`, `tight`, `encode`, `sample`) and the longer spec texts. A template app gets its spec texts from the template module; E5 can make them constants.

### 13.8 For the desktop session (E2 to E3)

| Item | Contract |
|---|---|
| Parity | `tests/parity/engines/engines_desktop.roc` is a draft (only the platform line differs from the web copy). Add it and the 13 `engines_*.txt` scripts to `scripts/blitz.sh ui`; the values are the web's |
| Wire | only `keyframes` (E1, E2) and `custom`, `css`; no new kind. `flip` is now `keyframes` with `translate(var(--boink-dx),var(--boink-dy)) scale(var(--boink-sx),var(--boink-sy))` |
| `engines_glide` | the frames of a user `animate:` function have `calc(var(--boink-dy) * 0.52 * 0.5)` etc. in a transform: the host binds the variables inline and Stylo resolves the `calc()` |
| `engines_glide` leave step | the web host records the old rects before the first op of the batch (13.5 finding, fixed): 20, 20, 30 px. The desktop records from a style pass before the batch's first op (8.6.6), so it is expected to give the same values |
| `engines_custom` | `expect keyframes 7` counts the specs of `data-boink-animate` too (E2 counter rule) |
| `core/AnimSpec.roc` | new core module (agreed at E0); no other core file changed. E6 moves the apps and deletes `core/Anim.roc` |

### 13.9 Suites (worktree at c4792ca with the E3 files)

| Suite | Result |
|---|---|
| `scripts/roc-test.sh` core (`packages/core/main.roc`) | pass |
| `scripts/roc-test.sh` html (`packages/html/main.roc`) | pass, 170 tests |
| `roc test packages/core/AnimSpec.roc` | pass, 27 tests |
| `zig build test` | pass |
| `scripts/parity-web.sh` | pass, 54 scripts (13 of them `engines_*`) |
| `zig build e2e-web-1`, `e2e-web-2` | pass, 26 and 26 |
| `roc fmt --check` (advisory) | the new files fail as the old ones do (`core/Anim.roc`, `html/main.roc` at HEAD): the formatter wants `if (cond)` and a multi-line `package` header |

### 13.10 E3 on the desktop (2026-11-26)

| Item (13.8) | Desktop result |
|---|---|
| Parity | `engines_desktop.roc` and the 13 `engines_*.txt` scripts are in `scripts/blitz.sh ui` and give the web's values with no new host code: the built-ins of `html.Anim` arrive as `keyframes` and `custom`, which E2 plays |
| `flip` as `keyframes` | plays as the E2 `keyframes` FLIP (`engines_flip_reorder`, `_leave`, `_revive`, `_reduce`, `_remove` pass) |
| `calc()` in a transform | Stylo resolves `calc(var(--boink-dy) * 0.52 * 0.5)` in a keyframe of `transform` with the inline variables: no patch. A value between two sampled keyframes can differ from the web's text in the 7th digit (Stylo keeps keyframe offsets and lengths as f32: `-14.999999`, the web `-15`); the harness compares `expect css` numbers at 6 significant digits, as a browser serializes them (`uiscript.rs` `six_digits`) |
| `engines_glide` leave step | the desktop records the old rects of all FLIP ops before the batch's first op, so `#ud`, `#uc`, `#ua` start at 20, 20, 30 px (10, 15 at 100 ms). The web does the same since 3533d86, and the script has these values: `engines_glide` passes on both hosts. `parity/flip/flip_batch` (the same record rule) passes on the desktop with no host change |
| `engines_custom` | `expect keyframes 7` passes (the E2 counter) |

## 14. E5 result (boink, 2026-11-26)

### 14.1 What changed

| File | Change |
|---|---|
| `packages/core/boink.zon` | the 4 animation entries and the arg sets `anim` and `animate` removed |
| `packages/html/boink.zon` | the 4 entries (with `attr`, without `module`), `engine = "html.Anim"`, the arg sets with `fold` templates and `inert` |
| `zig/boink/src/schema.zig` | `Schema.engine` (a static directive with no `module` gets it in `resolve`), `Directive.attr`, `Fold`, `Arg.fold`, `Arg.inert`, `Arg.foldFor`, `argOf`, `isEngine`, `holeAt`; compile errors for a bad hole, folds with no `attr`, an `inert` name that is not a modifier |
| `zig/boink/src/gen.zig` | `ArgNames`, `argNames`, `exposedNames`, `resolveArg` (the search order of 5.1); `staticCall` uses it; the explain row of a static directive ends with its source; `noEngineHint` on `UNKNOWN DIRECTIVE` |
| `zig/boink/src/markup.zig` | `anim_attrs`, `anim_kinds` and `foldKind` removed; `foldStatic` finds the directive by its `call` in a target schema, checks the module import, and expands the arg's fold template (`expand`, `render`); `Split.unread` is the reason, and `compare` gives it |
| `zig/boink/src/lsp_analyze.zig` | completion after `in:`: the arg set, then the script functions of the engine's type (`userKinds`); the hover uses `resolveArg` |
| `tests/boink/` | new `anim_user`, `check_map_user`, `err_anim_no_engine`; regenerated `anim_always`, `anim_directives`, `anim_flip`, `todomvc`, `check_map_anim` |
| `tests/e2e/dev_web.mjs` | the expected `animate:flip` texts are the `html.Anim` ones |
| `docs/BOINK_SCHEMA.md` | section 19 (entries per frontend, the fields, the fold templates, the search order, the LSP); 17.7 point 1 and 18.7 point 2 closed |

### 14.2 The module choice

E2 and the desktop half of E3 landed (`c875d9c`) before the end of E5, so the default lowering is `html.Anim` at once (the engine line of `packages/html/boink.zon`). A template app's specs are now the `keyframes` texts of 13.2; both hosts play them. The L3 apps keep `core.Anim` until E6. The fold templates are per engine module, so a later engine (`dvui.Tween`) adds its own templates; markup.zig takes the templates of the directive's module.

### 14.3 Search order as built (`gen.resolveArg`)

| # | Arg | Lowering | Explain |
|---|---|---|---|
| 1 | top-level name of the `<script>` | `spin({})` | `(<script>)` |
| 1b | name of the `<script module>` | `Sheet.spin({})` | `(<script module>)` |
| 2 | name of an `import X exposing [...]` line | `spin({})` | `(import X)` |
| 3 | qualified (`Spin.spin`) | `Spin.spin({})` | `(qualified)` |
| 4 | else | `Anim.spin({})` (the entry's `arg`) | `(html.Anim)` |

The `<script module>` row is new against 5.1: the module script's names are members of the generated module, so a bare name does not resolve there [measured: a probe, `roc check`].

### 14.4 Golden diffs

| Case | Diff | Why |
|---|---|---|
| `anim_always`, `anim_directives`, `anim_flip`, `todomvc` (`.roc`) | `import core.Anim` is `import html.Anim` | the engine of the html schema |
| the same (`.explain.txt`) | each `static` row ends with ` (html.Anim)` | `boink explain` shows where the arg came from |
| `anim_always/Sheet.boink` | the script imports `html.Anim` (its `spin : Anim.Custom` is the engine's type) | a script that names `core.Anim` and the generated `import html.Anim` would both be `Anim` |
| `anim_*/app.roc` (L3 twins) | `html.Anim` calls (`Anim.intro(...)` for `Html.intro(...)`) and the `keyframes` spec texts in the expects | `Html.intro` takes `core.Anim` until E6 |
| `check_map_anim/report.txt` | `html.Anim.fdae does not exist`, `html.Anim is in scope` (was `core.Anim`) | the module of the pattern |

New cases: `anim_user` (outputs, explain, `roc test` with its L3 twin: equal static ops, equal op list shape, the spec texts), `check_map_user` (3 errors at the arg: `html.Anim.spinn does not exist` at `Sheet.boink:18:9`, `Sheet.spun does not exist` at `19:10`, a `core.Anim` function on the html engine, type mismatch at `20:17`), `err_anim_no_engine` (`run.sh`: the dvui target from the platform line; `--target=html` compiles).

### 14.5 Gates

| Gate | Result |
|---|---|
| Op identity (the D3 method): `anim_user` as a template app (`ops = User.ops`) and its L3 twin (`ops = Template.lower(l3)`), check host, decoded op streams over show, rev, hide, show, rev (`.tmp/e5/twin.sh`) | byte-identical, 28 lines (6 batches; 1 `INTRO`, 2 `FLIP`, 1 `LEAVE`, 1 `REVIVE`), law fails 0 |
| dev level 2: `tests/e2e/dev_web.mjs` (`scripts/dev-web.sh`), the `animate:flip` value edit | level 2 (no build), with the `html.Anim` texts |
| dev level 1 with the reason: markup.zig unit test (`spin({})`, `Spin.spin({})`, `Sheet.spin({ turns: 2 })`; `Anim.custom`; no import) | pass |
| Fold agreement: markup.zig "foldStatic: the engine modules' own expects" | every `.text() == "..."` expect of `packages/html/Anim.roc` with a fold template folds to the same text (14 or more); `custom`, the generic calls and `slide({ axis: X })` do not fold |
| `tests/lsp/client.py` lists | unchanged; `boink-lsp-test` 0 failed |

### 14.6 Mutants

Each mutant is one literal replacement, then the boink unit tests and the lsp unit tests (each in a 16 GB scope, 500 s limit), then the file back (`.tmp/e5/mutants.py`). The baseline (a comment) fails nothing.

| Mutant | File | Killed by |
|---|---|---|
| search order: no import step | gen.zig `resolveArg` | gen "search order", lsp "the script functions ... hover" |
| search order: no `<script module>` step | gen.zig | gen "search order" (both binaries) |
| shadowing: a built-in name wins over the script's `fade` | gen.zig | gen "search order" (both binaries) |
| DVUI no-engine hint off | gen.zig `noEngineHint` | gen "no animation engine (DVUI)" (both binaries) |
| engine not applied (`module = core.Anim`) | schema.zig `resolve` | gen D3 lowering, gen no-engine, markup level 2 |
| fold template wrong (`fade` frame `opacity:0.1`) | html/boink.zon | markup "own expects", markup level 2, schema |
| fold agreement (`fly` x and y swapped) | html/boink.zon | markup "own expects" only |
| fold: `inert` ignored (`css` takes `always`) | markup.zig | markup "own expects" |
| fold: a user name folded as a built-in | markup.zig | markup level 2 (the user-name reason) |
| LSP: no user kinds | lsp_analyze.zig `userKinds` | lsp "the script functions of the engine type" |

### 14.7 Sizes and suites

`scripts/perf-record.sh sizes` (on `5eec6e2`, K1): pass. One size differs: `web/size/todomvc.wasm` 96,481 to 96,594 B (+113 B; budget 97,472 B): its `animate:flip` spec is the `html.Anim` text (172 B against 60 B). The other 11 sizes do not change (no other app of the list has an animation directive). The record is updated (`--update`).

| Suite (worktree at `5eec6e2` with E5; each job in a 16 GB, 600 s scope) | Result |
|---|---|
| `zig build test` | pass (an earlier run on `c04d719` timed out in `tests/check_serve.mjs`, a pending promise for 485 s; the next run passed in 153 s; not related to E5) |
| `zig build boink-test` | pass, 113 lines `PASS` |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates` | pass, 19 |
| `zig build e2e-web-1`, `e2e-web-2`, `dvui-tpl` (run on `63fbb94` with E5, before the rebase onto L1, L2 and K1) | pass, 26 and 26; pass |
| `scripts/dev-web.sh` | pass |
| `scripts/parity-web.sh` | 1 check fails: `tests/parity/todos/todos_flip.txt` line 17 expects the `core.Anim` text `flip duration=400 ...` on the template TodoMVC. The same script runs on the L3 TodoMVC (still `core.Anim` until E6), so one exact text cannot hold for both. With that line removed (a copy in `PARITY_TODOS_DIR`), all 55 scripts pass. The owner of `tests/parity` decides: drop the line, or make it the `keyframes` text at E6 |

## 15. E6 result, S part (html, examples, tests, 2026-11-26)

The D part (its files and the deletion of `packages/core/Anim.roc`) comes in the same commit. Alone, the S part breaks the files that still import `core.Anim` and call `Html.transition`, `intro`, `outro` or `animate` (15.4).

### 15.1 What changed

| File | Change |
|---|---|
| `packages/html/Html.roc` | `import Anim` (the sibling `html.Anim`) for `import core.Anim`. `Html.transition`, `intro`, `outro`, `animate` take `html.Anim`; they stay aliases of `Anim.transition` etc. No `as CssAnim` alias was in the package |
| `packages/html/Anim.roc` | doc comments only: no reference to `core.Anim` |
| `examples/todomvc_l3/app.roc`, `examples/blitz/todos_l3/todos.roc` | `import html.Anim`; the call `Html.animate(Anim.flip({}))` does not change |
| `tests/boink/anim_always`, `anim_directives`, `anim_flip`, `anim_user` (`app.roc`, the L3 twins) | `Html.intro(...)`, `Html.outro(...)`, `Html.transition(...)`, `Html.animate(...)` again (E5 used `Anim.intro(...)` as a workaround) |
| `tests/boink/check_map_user` | the `<script>` function of another engine's type is a local `Tween := { spec : Str }`, not `core.Anim`; `report.txt` regenerated |
| `tests/boink/err_anim_no_engine/run.sh` | comment: html has the `html.Anim` engine |
| `tests/parity/todos/todos_flip.txt` | the exact `data-boink-animate` text again (E5 dropped it): the `html.Anim` text of `flip({})` |
| `zig/boink/src/schema.zig` | a unit test names `dvui.Tween` (not `core.Anim`) as a module with no fold template |

### 15.2 Golden diffs

| Case | Diff | Why |
|---|---|---|
| `anim_always`, `anim_directives`, `anim_flip`, `anim_user`, `todomvc` (`.roc`, `.roc.map`, `.explain.*`) | none | the generated code calls the engine's `Anim.intro` etc. since E5 |
| `check_map_user/report.txt` | the 3 errors move 2 lines down (`Sheet.boink:20:9`, `21:10`, `22:17`); the type mismatch now names both types: `This argument has the type: Tween`, `But the function needs the first argument to be: Anim` | the new script; two types with the same name `Anim` gave "the difference is not visible in this display" (13.4) |

### 15.3 The TodoMVC text

`todos_flip.txt` line 18: `expect attr .todo-list>li data-boink-animate "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}"`. The L3 app (`examples/todomvc_l3`, `Html.animate(Anim.flip({}))`) and the template app (`examples/todomvc`, `animate:flip`) give this same text [measured: the todos part of `scripts/parity-web.sh`, `todos_flip: ok` on both apps].

### 15.4 Files of the D part that use `core.Anim`

| File | Break with the S part alone |
|---|---|
| `packages/ui/Ui.roc` | 5 type mismatches (`Html.transition(Anim.css({}))` at lines 104, 215, 285, 291, 750): every app on `packages/ui` (`examples/widgets_l3`, the DVUI examples, `tests/parity/ui`) fails to build |
| `tests/parity/builtin/builtin_{web,desktop}.roc`, `dialog/dialog_{web,desktop}.roc`, `flip/flip_{web,desktop}.roc` | `import core.Anim` with `Html.transition` etc.: type mismatch |
| `tests/blitz/queue/guard.roc`, `leave.roc`, `revive.roc` | the same |
| `tests/parity/engines/types/good.roc`, `bad.roc` | the two-engine probe (13.4): `import core.Anim`; it ends with `core/Anim.roc` |
| `tests/parity/engines/engines_{web,desktop}.roc` | comments only |
| `packages/core/Anim.roc`, `packages/core/main.roc` | the deletion |

### 15.5 Gates (worktree at `0fb4f56` with the S part; each job in a 16 GB, 600 s scope)

| Gate | Result |
|---|---|
| `roc test packages/html/main.roc` | pass, 135 tests |
| `zig build boink-test` | pass |
| `zig build boink-lsp-test` | pass, `lsp: 0 failed` |
| `zig build e2e-templates` | pass, 19 |
| `zig build e2e-web-1`, `e2e-web-2` | fail, only at the build of `examples/widgets_l3/app.roc` (`packages/ui/Ui.roc`, 15.4); pass needs the D part |
| `scripts/dev-web.sh` (`zig build host boink` first) | pass |
| todos part of `scripts/parity-web.sh` (both TodoMVC apps) | pass |
| `scripts/perf-record.sh sizes` (no `--update`) | `web/size/todomvc.wasm` 115,100 to 115,213 B (+113 B, budget 116,288 B): the `html.Anim` flip text, the same change as `todomvc` at E5. `web/size/widgets.wasm` not measured (`packages/ui`, 15.4). The other 10 do not change (8 wasm, `runtime.js` raw and Brotli) |

### 15.6 Mutant

| Mutant | Change | Result (`zig build boink-test`, 16 GB, 600 s) |
|---|---|---|
| Html on core | `packages/html/Html.roc`: `import core.Anim` for `import Anim` (one line; `.tmp/e6/mutant.sh`, the file is put back on exit) | fail: `roc check` and `roc test` of the 4 L3 twins (`anim_always`, `anim_directives`, `anim_flip`, `anim_user`), and `dev_keep` (`todomvc`, `own`: no good build) |

## 16. E6 result, D part (desktop, ui, parity apps, the deletion, 2026-11-26)

Lands in one commit with the S part (15). After it no file imports `core.Anim`; `packages/core` exposes `AnimSpec` and no `Anim`.

### 16.1 What changed

| File | Change |
|---|---|
| `packages/core/Anim.roc` | deleted |
| `packages/core/main.roc` | `Anim` left the `package [...]` list; the doc line names `AnimSpec` only |
| `packages/ui/Ui.roc` | `import html.Anim`; the 5 `Html.transition(Anim.css({}))` calls do not change (`css` is the same text in both engines) |
| `tests/parity/{builtin,dialog,flip}/*_{web,desktop}.roc`, `tests/blitz/queue/{guard,leave,revive}.roc` | `import html.Anim`; the calls do not change |
| `tests/parity/engines/engines_{web,desktop}.roc` | a comment (the builtin and flip apps are on `html.Anim` too) |
| `tests/parity/engines/types/` | the probe of 13.4 on two engines with distinct names: `html.Anim` and `Tween` (new `Tween.roc`, a stand-in second engine with its own nominal type and `intro`). `good.roc`: no errors. `bad.roc`: 3 type mismatches at the columns 30, 59 and 97 of the argument, and the message names both types (`Tween`, `Anim`) |
| `tests/blitz/m3/todos-flip.scm`, `.expected` | the exact `data-boink-animate` text is the `html.Anim` text of `flip({})` (as `todos_flip.txt` on the web, 15.3); text only |
| `scripts/package-blitz.sh` | the dev specs tool of the release smoke builds `markup.zig` with the 3 `boink.zon` modules (the same E5 break that `3b07c64` fixed in `scripts/blitz.sh`) |
| `platforms/blitz/**`, `packages/dvui/**` | no change: the host names kinds only in comments (`Anim.custom`, `Anim.flip`, still the names of `html.Anim`); per-kind host code goes at E4 |

### 16.2 Behaviour

No desktop `.expected` changed apart from the `todos-flip` text above. The built-ins of `html.Anim` are the `keyframes` specs that E2 and E3 already held to the old kinds' values (`engines_*`), and now the `builtin_*`, `flip_*`, `dialog_*`, `ui_*` and `queue/*` scripts run them with their old expected values, counts and end times: `builtin_once` still `expect keyframes 9`, `builtin_custom` 3, `builtin_gen` 4 (the `#gen` part's literal `fade` text equals `Anim.fade({ duration: 200, easing: "linear" })` now, but `#gen` is shown alone in those scripts).

### 16.3 Mutant

| Mutant | Result |
|---|---|
| a copy of `tests/blitz/queue/guard.roc` with `import core.Anim` (a leftover import) | `roc check` fails: "The package import `core.Anim` does not name a public module declared by that package", and `Anim.css does not exist` |

### 16.4 Gates

Worktree at `6a6e678` with the S part (`boink.patch`) and the D part; each job one `scripts/ci.sh` step (16 GB, 600 s) or `zig build` in a 16 GB, 600 s scope.

| Gate | Result |
|---|---|
| `roc check` of each changed Roc file (`packages/ui`, `html`, `core`, the parity apps of `builtin`, `dialog`, `flip`, `engines`, `ui`, the type probe, the 3 queue apps) | no errors |
| `blitz-host`, `blitz-test-1`, `blitz-test-2` (`ui` 111 of 111, `sets`, `allocs`), `blitz-test-3` (`dev`) | pass |
| `blitz-window` (runs `queue/guard.roc`: the outro ends at the 10 s guard, 10,301 ms) | pass |
| `dvui-check` (also `roc check` of `examples/dvui/*`, which import `packages/ui`), `dvui-test-engine`, `dvui-test-walk` | pass |
| `zig build test`, `boink-test`, `boink-lsp-test` | pass |
| `e2e-web-1`, `e2e-web-2` (with `examples/widgets_l3` on `packages/ui`) | pass |
| `parity-web` (all scripts, both TodoMVC apps with the exact `flip` text), `l3-sets` | pass |
| `scripts/perf-record.sh sizes` | pass. Against the base `6a6e678` measured the same way: `web/size/todomvc.wasm` 113,973 to 114,086 B (+113 B, the `html.Anim` flip text, 15.5); `widgets.wasm` 323,909 B and the other 10 do not change. The record was older than the base (115,100 and 327,289 B: EW1 and the commits before it made both smaller without `--update`); `--update` writes the measured values |

## 17. E4 result, web half (2026-11-26)

Since E6 every app uses `html.Anim`. Its specs have the kinds `keyframes`, `custom` and `css` only. The web host had code for kinds that no app sends. E4 removes it from `platforms/web/www/runtime.js`. The desktop half (`motion.rs`) is the D session's work.

### 17.1 Kinds that an app or a test can send

| Source | Kinds |
|---|---|
| `packages/html/Anim.roc` | `css` (`Anim.css`), `custom` (`Anim.custom`, 26 samples), `keyframes` (all other constructors and built-ins, also `move` and `move_between`) |
| `packages/html/boink.zon` fold templates | `keyframes` (`fade`, `fly`, `slide`, `scale`, `blur`, `flip`); `custom` has no template |
| `tests/parity/**` literal texts | `keyframes` (`builtin_*.roc` `gen_fade`, `gen_slide`, `gen_flip`), `css global` (`nest_*.roc`) |
| `packages/core/AnimSpec.roc` | none: the `"fade"` texts of its expects are test strings of `always` and `global` |
| `hostlib/engine` tests, `platforms/blitz/**` tests | old texts (`fade duration=...`, `flip ...`), but no web host reads them: `animBits` reads only the attribute name and a last `global`; the desktop texts are the D session's |

### 17.2 What changed in `runtime.js`

| Before | After |
|---|---|
| `KINDS`: closed states of `fade`, `fly`, `scale`, `blur`, `slide`, the `custom` parser, `KINDS.keyframes = KINDS.custom` | `keyframes(body)`: the one parser of a `frames=` body to WAAPI keyframes |
| `spec()`: a kind in `KINDS` plays, any other kind is `css` | `spec()` reads no kind name: a spec with `frames=` plays its frames, a spec with no `frames=` is `css` |
| `SLIDE` and the slide branch of `motion()` (7 longhands, measure of the open state) | removed: `slide` is `keyframes` with `var(--boink-m-*)` |
| `motion()`: an object closed state (2 frames) or a frames list | a frames list only: the intro in order, the outro mirrored |
| `fields()`, `flipSpec()`, `flipSpecs`: `data-boink-animate` of any kind plays as `flip` (a translate) | removed. `flipPlay()` plays the frames of the spec with `dx`, `dy`, `sx`, `sy` bound. A spec with no frames (`css`) does not move |
| FLIP skip: the old kinds on a move only, `keyframes` on a move or a size change | one rule: a move or a size change |

Unchanged: `bind` (`var(--boink-*)`), the `--boink-m-PROP` measure, reduced motion and `always`, revival at the current progress, `fill: both` (t, in, out), `fill: backwards` with `composite: add` (FLIP), the counter (one per distinct frames spec), `css` phases, leaving blocks (`fix`, `unfix`, `settle`, `boink_left`).

Acceptance: `grep -n 'fade\|slide\|flip' platforms/web/www/runtime.js` finds only the FLIP op machinery (`flips`, `flipping`, `flipFirst`, `flipPlay`) and no kind name.

### 17.3 Gates (worktree at `77e6014` with the change, parity again at `9643601`; each job in a 16 GB, 600 s scope)

| Gate | Result |
|---|---|
| `zig build e2e-web-1`, `e2e-web-2` | pass |
| `scripts/parity-web.sh` (all parts) | pass, 55 scripts at `77e6014`; 56 at `9643601` (with the new `flip_size`, the size-only FLIP rule) |
| `zig build e2e-templates` | pass, 19 |
| dev-web (`zig build host boink`, then `scripts/dev-web.sh`) | pass |
| `zig build boink-test` | pass |

### 17.4 Mutant

| Mutant | Change | Result (`scripts/parity-web.sh`, 16 GB, 600 s; `.tmp/e4/mutant.sh`, the file is put back on exit) |
|---|---|---|
| frames ignored | `spec()`: `frames: keyframes("")` for `frames: keyframes(f.frames)` | fail: 120 checks in the builtin part (`builtin_motion` 23, `builtin_custom` 20, `builtin_revive` 15, `builtin_gen_flip` 12, `builtin_gen` 11 and others) |

### 17.5 Sizes (`scripts/perf-record.sh sizes`, on `b63d331` with the change; record updated)

| Key | Before (B) | After (B) | Change |
|---|---|---|---|
| `web/runtime.js.raw` | 84,098 | 82,122 | -1,976 |
| `web/runtime.js.br` | 23,399 | 22,847 | -552 |
| the 10 release wasm apps | - | - | no change (the host code is JavaScript) |

## 18. E4 result, desktop half (2026-11-26)

The desktop host (`platforms/blitz/host/src/motion.rs`, `blitzview.rs`) loses the per-kind code that E2 kept "playing as before", with the web's rule of 17.2: the host reads no kind name.

### 18.1 Who still sent an old kind

| Place | Old kind | Done |
|---|---|---|
| apps, `packages/*`, `examples/*`, `tests/**/*.roc`, `tests/boink`, the fold templates of `packages/html/boink.zon` | none (`git grep` of the old kind names before `duration=` and of literal `data-boink-*` texts) | - |
| `scripts/dev-blitz.sh` (a manual dev-mode check, not a CI step) | expected `flip duration=400 ...` and `flip duration=123 ...` on the template TodoMVC (stale since E5) | the `html.Anim` `keyframes` texts; not run |
| host unit tests (`blitzview.rs`: `builtin_takes_over_from_css_and_back`, `flip_reads_places_after_the_batch_before`, `builtin_specs_register_at_template`; `motion.rs`) | `fade ...`, `flip ...` | `keyframes` texts |
| `hostlib/engine/engine_anim_test.zig` | `fade ...`, `flip ...` as opaque text (`animBits` reads only the attribute name and `global`) | unchanged (H1 holds hostlib) |

No emitter had to move. A spec with no `frames=` that is not `css` (an app built before E5, a stale dev-specs file, a `keyframes` spec that lost its frames) does not play, as on the web, and the host reports it: `motion::not_played` names its kind, `Anim::spec` adds one line per spec text, `Blitz::take_reports` hands the lines out, and the harness fails on them as on the engine's check lines (`check: animation: spec "fade duration=200" of kind `fade` has no frames= and is not css: it does not play ...`); a window prints `[host] check: ...`. On t, in and out such a spec gets the `css` phases (no CSS of the app styles them); on `data-boink-animate` nothing moves (before, any kind there played as the `flip` transition). A spec with `frames=` plays whatever its kind (`keyframes`, `custom`, another name), as the web's `spec()`.

### 18.2 What was removed

| File | Removed | Lines (code before `#[cfg(test)]`; whole file) |
|---|---|---|
| `motion.rs` | `Kind` (7 kinds, the per-kind default easings), `SLIDE_X`, `SLIDE_Y`, `SLIDE_VARS`, `closed`, `open`, `slide_props`, `axis_x`, `num`, the per-kind field list, the `from`/`to` rules of the built-ins, `FlipSpec` and its `transition` | code 318 to 198; file 412 to 280 |
| `blitzview.rs` | the `flip` transition FLIP: the inline translate, the `transition: none` cancel with its extra style pass at a stop and at the end, the `stopped` and `plays` lists, `FlipPlay.css: Option`; the `Kind::Keyframes` filter (a spec with frames on `data-boink-animate` is the one FLIP play) | code 1,857 to 1,794; file 2,191 to 2,157 |

The `slide` measure is the generic `var(--boink-m-PROP)` measure of E2 (one path). Acceptance: `grep -n 'fade\|slide\|flip' motion.rs` finds comments, test strings and `flip_animation` (the FLIP play of a frames spec); no kind dispatch.

### 18.3 New tests (the E2 follow-ups of `docs/gpu/blitz-design.md` 12, "E2")

| Script | Hosts | Holds |
|---|---|---|
| `tests/parity/flip/flip_delay.txt` | both (part `#e4` of the flip app at the right, list `#plist`, button `#prev`) | a FLIP with `delay: 100`: the old place holds during the delay (-20 px at 0, 50, 100 ms), then -15, -10, -5 at 150, 200, 250 ms, `none` at 300 ms; a reverse back, then a reverse during its delay: nothing moves |
| `tests/parity/flip/flip_own.txt` | both (part `#e4`, list `#olist`, button `#orev`) | items with their own `transform: translateX(5px)`: `matrix(1, 0, 0, 1, 5, -20)`, `5, -10`, then `5, 0`; a second reverse at 100 ms starts at `5, 10` |
| `tests/blitz/queue/flip_window.scm` | desktop only (the web has one document; `tests/blitz/queue/flip_window.roc`) | a FLIP in a secondary window whose spec was registered in the main window before it opened: `#w1` -40, -20, `none`; `expect keyframes 1`; the main window's list does not move |

### 18.4 Mutants and gates

| Mutant (`.tmp/e4/mutant.sh`, the file is put back on exit) | Result |
|---|---|
| no `animation-composition: add` on the FLIP | `flip_own` fails |
| the FLIP ignores `delay` | `flip_delay` fails |
| the FLIP record names the main window | `queue/flip_window` fails (the host aborts) |
| a new window does not get the rules at its open | equivalent: `sync_keyframes` writes them after the same batch |

Gates (work tree at 1603a45 with the change; each job in a 16 GB, 600 s scope): blitz-host, blitz-test-1, -2 (`ui` 115 of 115), -3, blitz-window, blitz-release-smoke (with E6's `package-blitz.sh` dev specs fix), parity-web (58 scripts), the host's unit tests (66), sizes (equal to the record; host sizes are not recorded): all pass. Details: `docs/gpu/blitz-design.md` 12, "E4".


# View.persist crashes `roc check` without `--specialize=yes`

Status: investigation stopped early (0.0.5 follow-up). Compiler: roc nightly-2026-11-30-67e986d.

## Repro

A web app with one `View.persist` node. Put it in `examples/<dir>/app.roc` (the paths below are for a file two levels under the repo root).

```roc
app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html
import core.Ctx
import core.View
import core.Stored
import core.Codec
import core.Lens

Model : { theme : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { theme: "light" }

theme_key : Stored(Str)
theme_key = Stored.local("theme", Codec.text)

theme_lens : Lens(Model, Str)
theme_lens = Lens.new(|m| m.theme, |m, f| { ..m, theme: f(m.theme) })

view : View(Model)
view = Html.el("p", [], [View.persist(theme_key, theme_lens, |_, m| m), Html.text_of(|m| m.theme)])
```

| Command | Result |
|---|---|
| `roc check app.roc` | SIGSEGV, exit 139 |
| `roc check --specialize=yes app.roc` | No errors (290 ms) |

Crash output (no stack trace, tracing is off in the nightly):

```
Segmentation fault (SIGSEGV) in the Roc compiler.
Work in progress on thread ... (main), outermost first:
  post-check    boxy_lowering
```

The crash is the same with the repo's roc cache keying (`scripts/roc-env.sh`) and with a copy of `packages/core` and `packages/html` beside the app. Peak memory 264 MiB.

## Known and unknown

| Item | State |
|---|---|
| Phase | post-check `boxy_lowering`, the pinned nightly's default lowering. `--specialize=yes` selects lambda-set specialization and avoids it. |
| Same family | `docs/DEVELOPING.md` and `scripts/roc-env.sh` name roc-lang/roc#13687 and #13688 (Boxy lowering crashes on some views). This case is not yet matched to one of them. |
| Which line of `View.persist` | Not found. `View.persist` (packages/core/View.roc:217) calls `persist_derive` (:626, a `Derive` that builds the child) and `persist_node` (:644, an `Each` of a `Switch` with two `Sub` and `With` closures that capture `st`, `lens`, `on_problem`, `n`). |
| Bisect | One step was tried: `persist = persist_node(..., 0)` without the derive. It failed with an unrelated type mismatch on `main` (App(Model) against App(_c)), so the result says nothing. Not repeated. |
| Compiler source | Not read. The crash is in the Roc compiler (no roc-boink code can be shown to be at fault yet). |

## Minimal repro (2026-12-16)

No roc-boink code needed. `roc main.roc`, `roc check`, `roc test` and `roc build --specialize=no` (or `--opt=dev`, `--opt=interpreter`) of this headerless file segfault in `boxy_lowering` on nightly-2026-11-30-67e986d; nightly-2026-12-16-0107675 passes every command, so no upstream issue was filed (closest open one: roc-lang/roc#13714).

```roc
Wrap(a) := { f : Str -> a }

make : Wrap(a), b -> (Str -> Str)
make = |w, x|
	|_s| {
		_ = w
		_ = x
		"ok"
	}

g = make(Wrap.{ f: |_| "y" }, "x")

main! = |_args| {
	echo!(g("a"))
	Ok({})
}
```

The shape: a top-level constant holds a closure that captures a value of a generic nominal type with a function field (in `persist_derive`, the `Lens(s, a)`) and a value of another type variable. Any one of these avoids it: a structural record or a plain function instead of the nominal type, a monomorphic second capture, no annotation on `make`, or `g` local to `main!`. A `persist_derive` whose child is a constant still crashes, so `persist_node` is not involved.

## Who hits it

Every script and `boink` command passes `--specialize=yes` (`scripts/roc-env.sh` `ROC_LOWER`, `build.zig` `roc_lower`, `zig/boink/src/main.zig` `rocArgv`), so the repo's own gates pass. A user who types plain `roc check`, `roc test`, `roc build --opt=size` or `roc run` on an app that calls `View.persist` hits it. The language server path was not checked.

## Open questions for 0.0.5

1. Which part of `persist_node` or `persist_derive` triggers it. Bisect in a scratch copy of `packages/core` (keep `main`'s type unchanged): the `Derive` alone, the `Each`/`Switch` alone, one `Sub` branch, the `if n == 0` split.
2. Is it #13687 or #13688, or a new bug. Read the Boxy lowering in the Roc source (post-check `boxy_lowering`).
3. Does the language server (`boink-lsp`) run roc with `--specialize=yes`.

## Fix options

| Option | Size | Risk | Gates |
|---|---|---|---|
| a. Source workaround in `packages/core/View.roc` that avoids the pattern, no API change | small, after the bisect | low | test-roc, e2e-web (storage), sizes |
| b. Compiler patch or a newer nightly with the Boxy fix | unknown | high, the compiler is pinned in `.roc-version` | all steps |
| c. Document that every roc command needs `--specialize=yes` (README already says so for check, test and size builds) | one line | low, users can still hit it | docs only |

Fixed by the pin move to nightly-2026-12-16-0107675: plain `roc check`, `roc test` and `roc run` of an app that uses `View.persist` no longer crash.

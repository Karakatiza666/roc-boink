# 17. SIGSEGV in post-check `monotype`: an app leaves out a defaulted field of a nominal record

Bug 17 of `docs/gpu/roc-compiler-bugs.md`. Upstream: not filed.

| File | Contents |
|---|---|
| `pf/App.roc` | The nominal record `App(model)`: `init!`, `view`, an optional `ops ?:` and a defaulted `keep : Ctx.Keep(model) ?? { ... }`. |
| `pf/main.roc` | A platform that requires `main : App(model)`, reads `main.keep` and matches `main.?ops`. It uses `packages/core` of this repo. |
| `main.roc` | An app that gives `init!` and `view` only. |
| `with_keep.roc` | The same app with `keep`. |
| `run.sh` | `roc check` and `roc build --opt=size` of both apps, each with a fresh cache and a time limit. |

## Run

From the repo root:

```
tests/dvui/compiler-repros/17-default-field-nominal-monotype/run.sh tools/roc/roc [seconds]
```

## Result on `nightly-2026-11-30-67e986d`

| Command | Exit | Output |
|---|---|---|
| `roc check main.roc` | 0 | `No errors found` |
| `roc build main.roc` | 139 (SIGSEGV) | `post-check monotype` |
| `roc check with_keep.roc` | 0 | `No errors found` |
| `roc build with_keep.roc` | 0 | builds |

Without the optional `ops` field and its `.?ops` match, both apps build.

## Source

The FL1 prototype of one Blitz platform (`App(model)` in `packages/core`): with
`keep ?? default`, every app that left `keep` out crashed in the build. `packages/core/App.roc`
uses `keep ?:` for that reason.

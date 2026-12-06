# 16. `roc check` SIGTRAP without `--specialize=yes`: a type module whose constant is a core `Each`

Bug 16 of `docs/gpu/roc-compiler-bugs.md`. Upstream: not filed.

| File | Contents |
|---|---|
| `main.roc` | An app on the web platform. It imports `Page` and uses `Page.view`. |
| `Page.roc` | A type module. Its `view` constant is `Each(keys function, Text)` of `packages/core/View.roc`. |
| `run.sh` | Runs `roc check main.roc` four times, each with a fresh cache and a time limit. |

## Run

From the repo root:

```
tests/dvui/compiler-repros/16-check-view-each-type-module/run.sh tools/roc/roc [seconds]
```

## Result on `nightly-2026-11-30-67e986d`

| Command | Exit | Output |
|---|---|---|
| `roc check main.roc` | 133 (SIGTRAP) | none |
| `roc check --specialize=no main.roc` | 133 (SIGTRAP) | none |
| `roc check --no-cache main.roc` | 133 (SIGTRAP) | none |
| `roc check --specialize=yes main.roc` | 0 | `No errors found` |

`roc test main.roc` and `roc check Page.roc` stop in the same way.

## Source

The crash came from boink's output for a page with a component in a component, where the inner
component has an `{#each}` (three generated modules, 290 lines). The files here are that output,
reduced by hand.

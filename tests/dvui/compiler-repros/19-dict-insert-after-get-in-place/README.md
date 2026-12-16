# 19: an `insert` after a `match` on `get` of the same `Dict` updates it in place

`./run.sh ROC`: see the header of run.sh. On nightly-2026-12-16-0107675 the interpreter,
`--opt=dev` and `--specialize=no` print `A Loading`; `--opt=speed` and `--opt=size` with
`--specialize=yes` print `A Ready("ann")`. docs/gpu/roc-compiler-bugs.md 19.

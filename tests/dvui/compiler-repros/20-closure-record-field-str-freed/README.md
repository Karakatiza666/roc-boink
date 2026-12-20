# 20: a text is freed before the closure reads it (Roc nightly 12-17 to 12-19)

`./run.sh ROC`: see the header of run.sh. On nightly-2026-12-16-0107675 the text is right in every
mode. On 12-17, 12-18 and 12-19, `--opt=speed` and `--opt=size --specialize=yes` print a wrong text with
exit code 0: one generated function calls `roc_dealloc` on the selector text, then builds the error
message from it. `--opt=dev` is right. Boink checks this in the ci step `roc-repros` so that a pin move
cannot bring the fault back unseen. A second fault of the same nightlies (a lazy list renders 0 rows at
`--opt=speed` on the native test host) is `lazy-fault.scm`, run by the same step.

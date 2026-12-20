# 20: a text is freed before the closure reads it (Roc nightlies from 12-17)

Reported as https://github.com/roc-lang/roc/issues/14093. `./run.sh ROC`: see the header of run.sh.

| Nightly | `--opt=speed`, `--opt=size --specialize=yes` | other modes |
|---|---|---|
| 12-16 | right text | right text |
| 12-17 to 12-20 | wrong text, exit code 0 | right text |

Boink checks this in the ci step `roc-repros`, so that a pin move cannot bring the fault back unseen. The same
step runs `lazy-fault.scm`: on 12-18 and 12-19 a lazy list renders 0 rows at `--opt=speed` on the native test host.

; `expect-react` on every runner but macOS (docs/BOINK_SPECS.md 17, RT1b), on
; tests/spec/react.roc (tests/dvui/apps/spec_react.roc on DVUI). Each checkpoint counts the
; work since the start of the last action step: the mount before any action; "+" one hole
; call and one write, though a check comes between; "add" the keys hole and the new item;
; the advance after another "+" nothing (the advance is the last action). The counts are in
; react.react, a column per runner (native has no engine counters and refuses those kinds);
; the verdict lines, in react.verdict, are the same on every runner. The desktop and DVUI
; task layers run on the simulation (`seed`), so the mount's await settles before the first
; step there; native and the web ignore the seed.
(test "react: checkpoints of the reactivity counts"
  (setup
    (app "tests/spec/react.roc")
    (app "tests/dvui/apps/spec_react.roc" dvui)
    (seed 1))
  (steps
    (expect-react "mount" :skip starts cancels ends running awaits settles)
    (click (css "#plus"))
    (expect-text (css "#count") "count 1")
    (expect-react "plus" :skip starts cancels ends running)
    (click (css "#add"))
    (expect-react "add" :at-most calls writes :skip starts cancels ends running)
    (click (css "#plus"))
    (advance 10)
    (expect-react "idle" :skip holes starts cancels ends running)
    (expect-text (css "#count") "count 2")))

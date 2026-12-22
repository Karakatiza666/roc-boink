; `do` of `<boink:effect>` (EF3, docs/EFFECT_DESIGN.md 4, 10, tests/spec/effect_do_tpl): it runs
; its commands when its block mounts and when what it reads changes, in an `{#if}` and in each item.
; Its reply runs on `{}`, so the model stays as it is. Web only.
(test "effect do: commands on mount and on a change of what it reads"
  (setup
    (app "tests/spec/effect_do_tpl/app.roc")
    (hosts web))
  (steps
    (expect-port-sent "theme" 1 "t a")
    (expect-port-sent "once" 1 "a")
    (expect-port-sent "row" 1 "x")
    (click (css "#other"))
    (expect-port-sent "theme" 1 "t a")
    (click (css "#theme"))
    (expect-port-sent "theme" 2 "t ab")
    (click (css "#open"))
    (expect-port-sent "shown" 1 "yes")
    (click (css "#row"))
    (expect-port-sent "row" 2 "y")
    (advance 20)
    (expect-text (css "#seen") "ab o 0")
    (expect-law)
    (click (css "#open"))
    (click (css "#open"))
    (expect-port-sent "shown" 2 "yes")
    (click (css "#theme"))
    (expect-port-sent "theme" 3 "t abb")
    (expect-port-sent "once" 1 "a")
    (expect-port-sent "row" 2 "y")))

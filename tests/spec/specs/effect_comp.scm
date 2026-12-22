; An effect in a component (EF4, docs/EFFECT_DESIGN.md 7, 10): each row's task waits for `go`,
; then writes `state` of its own row. A reverse of the rows and a drop of a row while the tasks
; wait must not send a write to another row: the writer finds its row with the env of the
; write, not of the start, and the task of a dropped row is canceled
; (tests/spec/effect_comp_tpl). Web only.
(test "effect in a component: after a reverse and a drop each write stays on its row"
  (setup
    (app "tests/spec/effect_comp_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#starts") "1 1 1")
    (expect-text (css "#states") "a= b= c=")
    (click (css "#reverse"))
    (expect-text (css "#states") "c= b= a=")
    (expect-text (css "#starts") "1 1 1")
    (expect-law)
    (click (css "#drop"))
    (expect-text (css "#states") "b= a=")
    (expect-text (css "#starts") "1 1")
    (click (css "#go"))
    (expect-text (css "#states") "b=t:b a=t:a")
    (expect-text (css ".row:nth-child(1) .state") "t:b")
    (expect-text (css "#starts") "1 1")
    (expect-law)))

; Converted from tests/desktop/sched/scopes.txt (and its DVUI twin
; tests/dvui/sched/scopes.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). Scheduler II (phase 11) on tests/desktop/sched/apps/scopes.roc (from
; tests/dvui/apps/scopes.roc): scopes, spawn and await, all!/race!/timeout!, defers on scopes,
; a cancel that cascades, max_tasks. spawn! and await! (a future awaited twice).
(test "Sched scopes"
  (setup
    (app "tests/desktop/sched/apps/scopes.roc")
    (app "tests/dvui/apps/scopes.roc" dvui)
    (seed 0)
    (hosts desktop dvui))
  (steps
    (click (css "#await"))
    (advance 30)
    (expect-text (css "#log") "await aba")
    (only desktop dvui (host expect running 0))
    (click (css "#clear"))
    ; The body ends with a child it never awaited: the child is canceled, its defer applies.
    (click (css "#unawaited"))
    (expect-text (css "#log") "body done|orphan defer")
    (only desktop dvui (host expect running 0))
    (click (css "#clear"))
    ; Task.scope!: its defer applies and its child is canceled when the scope ends.
    (click (css "#scoped"))
    (expect-text (css "#log") "scope defer|after inner")
    (only desktop dvui (host expect running 0))
    (click (css "#clear"))
    ; all!: the results in order.
    (click (css "#all_ok"))
    (advance 20)
    (expect-text (css "#log") "all x,y,z")
    (click (css "#clear"))
    ; all!: the first error cancels the others (their defers apply).
    (click (css "#all_err"))
    (advance 10)
    (expect-text (css "#log") "sibling defer|all Boom")
    (only desktop dvui (host expect running 0))
    (advance 200)
    (expect-text (css "#log") "sibling defer|all Boom")
    (click (css "#clear"))
    ; race!: the first to end wins, the loser is canceled before it writes.
    (click (css "#race"))
    (advance 10)
    (expect-text (css "#log") "race fast")
    (advance 100)
    (expect-text (css "#log") "race fast")
    (only desktop dvui (host expect running 0))
    (click (css "#clear"))
    ; timeout!: a slow child times out (and is canceled), a quick one gives its value.
    (click (css "#timeouts"))
    (advance 50)
    (advance 10)
    (expect-text (css "#log") "timeout timed out quick")
    (only desktop dvui (host expect running 0))
    (click (css "#clear"))
    ; A cancel cascades to the children and grandchildren (bottom-up); await! is a
    ; cancellation point; every scope's defers apply.
    (click (css "#tree"))
    (advance 100)
    (only desktop dvui (host expect running 3))
    (click (css "#stop_tree"))
    (expect-text (css "#log") "grandchild defer|child defer|root defer")
    (only desktop dvui (host expect running 0))
    (click (css "#clear"))
    ; R15 max_tasks: a refused spawn is a child canceled at once.
    (only desktop dvui (host max_tasks 3))
    (click (css "#many"))
    (advance 10)
    (expect-text (css "#log") "many canceled")
    (only desktop dvui
      (host expect running 0)
      (host expect abandoned 0))))

; Converted from tests/desktop/sched/crash.txt (and its DVUI twin tests/dvui/sched/crash.txt)
; by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10, SP4e). Crashes and the watchdog
; (phase 11, R14, R15) on tests/desktop/sched/apps/scopes.roc (from
; tests/dvui/apps/scopes.roc). Abandoned tasks leak the heap their dead frames held, so this
; script allows live allocations at exit (scopes.txt, the same app, checks 0). A `crash` in a
; child: the child and its ancestors up to the root are abandoned; the root's other child is
; canceled; every defer applies; a task of another tree (the bystander) goes on.
(test "Sched crash"
  (setup
    (app "tests/desktop/sched/apps/scopes.roc")
    (app "tests/dvui/apps/scopes.roc" dvui)
    (seed 0)
    (hosts desktop dvui))
  (steps
    (click (css "#bystander"))
    (click (css "#crashy"))
    (advance 10)
    (only desktop dvui (host expect running 1))
    (advance 40)
    (expect-text (css "#log") "crash root defer|sibling defer|bystander")
    (only desktop dvui
      (host expect running 0)
      (host expect abandoned 2))
    (click (css "#clear"))
    ; A `crash` inside a write function: the task is abandoned, the model is whole.
    (click (css "#bad_write"))
    (expect-text (css "#log") "before|write crash defer")
    (only desktop dvui
      (host expect running 0)
      (host expect abandoned 3))
    (click (css "#clear"))
    ; A stack overflow in a task: abandoned; the app runs on.
    (click (css "#overflow"))
    (expect-text (css "#log") "overflow defer")
    (only desktop dvui
      (host expect running 0)
      (host expect abandoned 4))
    (click (css "#clear"))
    ; The watchdog: a canceled task that swallows Canceled and waits again is
    ; abandoned after 100 more waits; its defer applies.
    (click (css "#stubborn"))
    (advance 30)
    (click (css "#stop_stubborn"))
    (expect-text (css "#log") "stubborn defer")
    (only desktop dvui
      (host expect running 0)
      (host expect abandoned 5))
    (click (css "#clear"))
    ; A task that never waits is canceled by the busy detector, then abandoned.
    (click (css "#spin"))
    (expect-text (css "#log") "spin defer")
    (only desktop dvui
      (host expect running 0)
      (host expect abandoned 6))
    ; The app still works.
    (click (css "#await"))
    (advance 30)
    (expect-text (css "#log") "spin defer|await aba")
    ; A crash in one row's task: the other rows run on; the crashed row's defer
    ; (applied through its row, R8) turns it "stopped".
    (click (css "#jobs"))
    (only desktop dvui (host expect running 3))
    (advance 10)
    (expect-count (css "div.job") 3)
    (expect-text (css "div.job" :nth 0) "a running")
    (expect-text (css "div.job" :nth 1) "bad stopped")
    (expect-text (css "div.job" :nth 2) "c running")
    (only desktop dvui
      (host expect running 2)
      (host expect abandoned 7))
    (advance 10)
    (expect-count (css "div.job") 3)
    (expect-text (css "div.job" :nth 0) "a done")
    (expect-text (css "div.job" :nth 1) "bad stopped")
    (expect-text (css "div.job" :nth 2) "c done")
    (only desktop dvui (host expect running 0))))

; Converted from tests/blitz/sched/lists.txt (and its DVUI twin tests/dvui/sched/lists.txt)
; by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10, SP4e). Task nodes of
; tests/blitz/sched/apps/lists.roc (from tests/dvui/apps/lists.roc) in the simulation host
; (phase 10): each mounted task node's starter runs once (a row per item, the effect of the
; query, the shown sync node); the tasks end at once (`|_| Ok({})`).
(test "Sched lists"
  (setup
    (app "tests/blitz/sched/apps/lists.roc")
    (app "tests/dvui/apps/lists.roc" dvui)
    (seed 0)
    (hosts blitz dvui))
  (steps
    (only blitz dvui (host expect running 0))
    ; A filter frees and mounts item blocks: each newly mounted row node starts its task.
    (check (css "div.item input" :nth 1))
    (click (css "#done"))
    (click (css "#all"))
    ; effect: each new key starts a new task.
    (only blitz dvui
      (dispatch (css "#query") input "ro")
      (dispatch (css "#query") input "roc")
      (dispatch (css "#query") input "roc"))
    (click (css "#sync"))
    (click (css "#sync"))
    (click (css "div.item button.remove" :nth 0))
    (only blitz dvui (host expect running 0))))

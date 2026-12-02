; RL2: the task nodes of tests/blitz/sched/apps/lists.roc (a plain `each` over
; `Lens.filtered`) start while the filter hides items. Each start leaves the stored list
; (#model, the ids in model order) as it is; once it moved the hidden items.
(test "Sched lists: task starts while items are hidden"
  (setup
    (app "tests/blitz/sched/apps/lists.roc")
    (seed 0)
    (hosts blitz))
  (steps
    (expect-text (css "#model") "c a e b d")
    ; a is done: "done" hides the other four, whose tasks go with their rows.
    (check (css "div.item input" :nth 1))
    (click (css "#done"))
    (expect-count (css "div.item") 1)
    (expect-text (css "#model") "c a e b d")
    ; "active" hides a and mounts c e b d: four task starts beside a hidden item.
    (click (css "#active"))
    (expect-count (css "div.item") 4)
    (only blitz (host expect running 0))
    (expect-text (css "#model") "c a e b d")
    ; e is done and leaves the list (a click, not a check, which reads the box after it:
    ; the box goes with its row).
    (click (css "div.item input" :nth 1))
    (expect-count (css "div.item") 3)
    (expect-text (css "#model") "c a e b d")
    ; "done" mounts a and e beside three hidden items.
    (click (css "#done"))
    (expect-count (css "div.item") 2)
    (expect-text (css "#model") "c a e b d")
    (expect-law)
    (click (css "#all"))
    (expect-text (css "div.item label" :nth 0) "c")
    (expect-text (css "div.item label" :nth 1) "a")
    (expect-text (css "div.item label" :nth 2) "e")
    (expect-text (css "div.item label" :nth 3) "b")
    (expect-text (css "div.item label" :nth 4) "d")
    (expect-text (css "#model") "c a e b d")
    (expect-law)))

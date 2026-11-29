; Converted from tests/desktop/sched/writers.txt (and its DVUI twin
; tests/dvui/sched/writers.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). The writers of a task (X2b, docs/BOINK_TASK_WRITES.md 3.3) on
; tests/desktop/sched/apps/writers.roc (a port of the DVUI suite's). Each `next` lets the task
; make one write; `expect calls` counts the holes of that write. The click writes nothing
; itself, and the task's own set is empty: no hole.
(test "Sched writers"
  (setup
    (app "tests/desktop/sched/apps/writers.roc")
    (app "tests/dvui/apps/writers.roc" dvui)
    (seed 0)
    (hosts desktop dvui))
  (steps
    (click (css "#go"))
    (expect-calls 0)
    ; `busy`: only the busy hole (not the hits hole).
    (click (css "#next"))
    (expect-text (css "#busy") "yes")
    (expect-text (css "#hits") "")
    (expect-calls 1)
    ; The group `busy+error`: one write, one refresh of both.
    (click (css "#next"))
    (expect-text (css "#busy") "start")
    (expect-text (css "#error") "none")
    (expect-calls 2)
    ; A child task writes `hits` through the writer it captures.
    (click (css "#next"))
    (expect-text (css "#hits") "3 hits")
    (expect-calls 1)
    ; The root writer `/`: every hole.
    (click (css "#next"))
    (expect-text (css "#other") "root")
    (expect-calls 5)
    ; The task ends: the defer of `busy` writes `busy`.
    (click (css "#next"))
    (expect-text (css "#busy") "done")
    (only desktop dvui (host expect running 1))))

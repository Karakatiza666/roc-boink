; Converted from tests/blitz/sched/rules.txt (and its DVUI twin tests/dvui/sched/rules.txt)
; by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10, SP4e). The scheduler's rules on
; tests/blitz/sched/apps/rules.roc (from tests/dvui/apps/rules.roc) (phase 10). The
; simulation host: a virtual clock moved by `advance`, the law after every task turn. The
; `watch` node's task waits (when!) for three presses.
(test "Sched rules"
  (setup
    (app "tests/blitz/sched/apps/rules.roc")
    (app "tests/dvui/apps/rules.roc" dvui)
    (seed 0)
    (hosts blitz dvui))
  (steps
    (only blitz dvui (host expect running 1))
    ; A `show`n task node: starts with its part, canceled in its sleep when it hides.
    (click (css "#tick"))
    (advance 250)
    (expect-text (css "#ticks") "2")
    (click (css "#tick"))
    (advance 300)
    (expect-text (css "#ticks") "2")
    (only blitz dvui (host expect running 1))
    ; ctx.latest!: a second press cancels the first task (key "timer"); ctx.cancel! stops it.
    (click (css "#restart"))
    (advance 100)
    (click (css "#restart"))
    (advance 150)
    (expect-text (css "#timer") "armed")
    (advance 50)
    (expect-text (css "#timer") "fired")
    (click (css "#restart"))
    (advance 100)
    (click (css "#stop"))
    (advance 300)
    (expect-text (css "#timer") "stopped")
    ; io.latest! from a task shares the top-level key table with ctx.latest!.
    (click (css "#restart"))
    (click (css "#relay"))
    (advance 60)
    (expect-text (css "#timer") "relayed")
    (advance 300)
    (expect-text (css "#timer") "relayed")
    ; io.run!: the child is owned by the handler's block, not by its starter, which ends at once.
    (click (css "#spawn"))
    (advance 299)
    (only blitz dvui (host expect running 2))
    (advance 1)
    (expect-text (css "#timer") "child done")
    (only blitz dvui (host expect running 1))
    ; R4: the handler's write applies before its task runs.
    (click (css "#flag"))
    (expect-text (css "#saw") "flag set")
    ; defer!: applied when the task ends, also when it is canceled by its key.
    (click (css "#busy"))
    (expect-text (css "#busyflag") "busy")
    (advance 100)
    (click (css "#busy"))
    (expect-text (css "#busyflag") "busy")
    (advance 500)
    (expect-text (css "#busyflag") "free")
    (expect-text (css "#sum") "1000")
    ; R13: a computation that yields runs over several turns (64 units each).
    (click (css "#compute"))
    (expect-text (css "#sum") "19900")
    ; when!: the watch task wakes after each write and ends at the third press.
    (click (css "#press"))
    (click (css "#press"))
    (expect-text (css "#reached") "no")
    (click (css "#press"))
    (expect-text (css "#reached") "yes at 3")
    (only blitz dvui (host expect running 0))
    ; Item tasks: owned by the item's block; removing the item cancels them.
    (click (css "div.item button.start" :nth 0))
    (click (css "div.item button.start" :nth 1))
    (advance 100)
    (expect-count (css "div.item label.count") 2)
    (expect-text (css "div.item label.count" :nth 0) "1")
    (expect-text (css "div.item label.count" :nth 1) "1")
    (click (css "div.item button.remove" :nth 0))
    (advance 200)
    (expect-count (css "div.item label.count") 1)
    (expect-text (css "div.item label.count" :nth 0) "2")
    ; R7: the "done" write hides the job's own node: "late" and "after" are dropped.
    (click (css "div.item button.go" :nth 0))
    (advance 100)
    (expect-count (css "div.item label.status") 1)
    (expect-text (css "div.item label.status" :nth 0) "done")
    (expect-count (css "div.item label.note") 1)
    (expect-text (css "div.item label.note" :nth 0) "")
    ; R9: a task of the last row reads its row after the removal (a stale read, no crash).
    (click (css "#add"))
    (click (css "div.item button.watch" :nth 1))
    (advance 10)
    (click (css "div.item button.remove" :nth 1))
    (expect-count (css "div.item label.name") 1)
    (expect-text (css "div.item label.name" :nth 0) "row 2")
    (only blitz dvui (host expect running 0))
    ; ctx.first! (F4): a press while the first task runs starts nothing; the first writes at
    ; 300 ms (newest-wins would write at 400, both would write twice).
    (click (css "#first"))
    (advance 100)
    (click (css "#first"))
    (advance 200)
    (expect-text (css "#firsts") "1")
    (advance 200)
    (expect-text (css "#firsts") "1")
    ; Once it ended, the key is free again.
    (click (css "#first"))
    (advance 300)
    (expect-text (css "#firsts") "2")
    ; Fut.cancel!: the canceled child gives Canceled, its sibling runs on.
    (click (css "#futs"))
    (advance 100)
    (expect-text (css "#futs-out") "a canceled, b")
    ; ctx.root(): a row's root task writes its row; ctx.root().cancel! in a row's handler
    ; reaches it in the root's key table ("saved" never comes).
    (click (css "div.item button.save" :nth 0))
    (expect-text (css "div.item label.note" :nth 0) "saving")
    (click (css "div.item button.unsave" :nth 0))
    (advance 200)
    (expect-text (css "div.item label.note" :nth 0) "saving")
    ; A row's root task outlives its row: the removal does not cancel it; its next touch of
    ; the row does (its write is dropped). `save` is `first!`: this start after the cancel
    ; by key shows that the cancel freed the key.
    (click (css "div.item button.save" :nth 0))
    (click (css "div.item button.remove" :nth 0))
    (only blitz dvui (host expect running 1))
    (advance 200)
    (only blitz dvui (host expect running 0))
    ; The key is free after the end by the part going, and after an end of its own.
    (click (css "#add"))
    (expect-count (css "div.item label.note") 1)
    (click (css "div.item button.save" :nth 0))
    (expect-text (css "div.item label.note" :nth 0) "saving")
    (advance 200)
    (expect-text (css "div.item label.note" :nth 0) "saved")
    (click (css "div.item button.save" :nth 0))
    (expect-text (css "div.item label.note" :nth 0) "saving")
    (advance 200)
    (expect-text (css "div.item label.note" :nth 0) "saved")))

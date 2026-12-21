; Structured concurrency (examples/structured_l3/app.roc; was tests/e2e/structured_test.roc):
; `Task.all!`, `race!`, `timeout!`, `spawn!`/`await!` and `scope!` over JSPI tasks. A
; cancellation reaches the children (a closed panel, a newer `latest!`, a race loser, a
; timeout, a failed sibling) and their late writes never land; a crash cancels its tree
; (R14) and is reported with its path (R12); calls that do not wait do not suspend (R1);
; `yield!` has a turn budget (R13); a canceled task that keeps waiting is abandoned (R15).
; The sleeps are on the test clock: a task's next sleep starts when it resumes after the
; step that ended its last one, so the tickers tick once per `advance 100`, and "late
; writes never land" is an `advance` past every canceled sleep and a check that nothing
; was written. The /after/MS requests of `all!` are real, so that check is a bounded `until`.
(test "Structured: all, race, timeout, spawn and scope cancel their children; failures are reported"
  (setup
    (app "examples/structured_l3/app.roc")
    (hosts web))
  (steps
    ; A supervisor task node runs two tickers and a scope whose ticker it ends at 250 ms.
    (advance 100)
    (advance 100)
    (advance 100)
    (advance 100)
    (expect-text (css "#ticks") "4 4 2")
    (expect-text (css "#stopped") "c")
    ; Closing the panel cancels the supervisor and its children: their defers apply, and
    ; their ticks stop (closed before any `until`, which moves the clock with the real time).
    (click (css "#toggle"))
    (expect-text (css "#stopped") "c,a,b")
    (advance 300)
    (expect-text (css "#ticks") "4 4 2")
    ; all!: three requests at once; parts as they arrive, results in order.
    (click (css "#all"))
    (until 5000 (expect-text (css "#total") "\"after 300\",\"after 100\",\"after 200\" together"))
    (expect-text (css "#parts") "\"after 100\",\"after 200\",\"after 300\"")
    ; all! with a failing child: the error is the result, the sibling is canceled.
    (click (css "#all-fails"))
    (advance 100)
    (expect-text (css "#failed") "boom")
    ; race!: the faster wins, the slower is canceled.
    (click (css "#race"))
    (advance 100)
    (expect-text (css "#raced") "fast")
    ; timeout!: the slow body times out (and is canceled), then the quick one is in time.
    (click (css "#timeout"))
    (advance 150)
    (advance 50)
    (expect-text (css "#timed") "timed out|in time")
    ; spawn!/await!: a grandchild's result comes back up; awaiting twice works.
    (click (css "#nested"))
    (advance 50)
    (expect-text (css "#nested-out") "nested 3 3")
    ; latest!: the second click cancels the first task and its child.
    (click (css "#keyed"))
    (click (css "#keyed"))
    (advance 400)
    (expect-text (css "#keyed-out") "child 2")
    ; Nothing canceled ever wrote: the race loser, the timed-out body, the failed sibling,
    ; the first keyed child, the panel's tickers.
    (advance 1000)
    (expect-text (css "#late") "")
    (expect-text (css "#ticks") "4 4 2")
    (expect-text (css "#keyed-out") "child 2")
    ; A crash in a child cancels its tree from the root: the parent's defer applies at once
    ; (it does not wait out its 2 s sleep, which the clock never reaches); the path is reported.
    (click (css "#crash"))
    (advance 20)
    (expect-text (css "#crashed") "parent ended")
    (expect-task-error "task > spawn: child crashed")
    ; R1: fifty children read, print and ask the clock, then write: no lost update.
    (click (css "#count"))
    (advance 50)
    (expect-text (css "#count-out") "50")
    ; R13: 2000 yields in far less than 2000 turns (real time).
    (click (css "#yield"))
    (until 5000 (expect-text (css "#yields") "fast"))
    ; R15: a task that ignores `Canceled` and keeps waiting is abandoned.
    (click (css "#stubborn"))
    (click (css "#stubborn"))
    (until 5000 (expect-task-error "stubborn: abandoned"))
    ; R9: a task in a removed item reads its row as it was (no crash); the task in the kept
    ; item writes it.
    (click (css "#rows .watch" :nth 0))
    (click (css "#rows .watch" :nth 1))
    (click (css "#rows .remove" :nth 1))
    (advance 300)
    (expect-count (css "#rows li") 1)
    (expect-text (css "#rows li") "r1:seen r1watchremovesave")
    (expect-no-task-errors)
    (only web (host expect running 0))
    ; ctx.first! (F4): a click while the first task runs starts nothing; the first writes at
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
    ; ctx.root().first!("save"): the row's root task writes its row and holds "save" in the
    ; root's key table, so the top's root-first starts nothing.
    (click (css "#rows .save" :nth 0))
    (expect-text (css "#rows li") "r1:savingwatchremovesave")
    (click (css "#root-first"))
    (expect-text (css "#firsts") "2")
    (advance 300)
    (expect-text (css "#rows li") "r1:savedwatchremovesave")
    ; Its end freed the key: the next save starts (a task started before it takes the id
    ; the ended one had, so the save's own id differs from the one in the table).
    (click (css "#first"))
    (click (css "#rows .save" :nth 0))
    (expect-text (css "#rows li") "r1:savingwatchremovesave")
    ; It outlives the row's removal; its write after it is dropped (the task ends there,
    ; with no task error).
    (click (css "#rows .remove" :nth 0))
    (expect-count (css "#rows li") 0)
    (only web (host expect running 2))
    (advance 300)
    (only web (host expect running 0))
    (expect-no-task-errors)
    ; That end freed the key too.
    (click (css "#root-first"))
    (expect-text (css "#firsts") "13")
    (expect-law)))

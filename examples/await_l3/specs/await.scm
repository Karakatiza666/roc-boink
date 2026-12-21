; Direct-style tasks (examples/await_l3/app.roc; was tests/e2e/await_test.roc): a task waits in
; place for a response, other events run while it waits, and its write goes to the model
; (and the item) of the time it ends. The requests are real (serve.mjs: /slow takes 2 s,
; /quote and /echo answer at once), so their checks are bounded `until`s; the sleeps are
; on the test clock. A task's next wait starts when it resumes after the step that ended
; its last one, so the two sleeps of #nap (400 ms, then 100 ms) take two `advance`s.
; `(host expect running N)` reads the running tasks (`app.tasks()`).
(test "Await: tasks wait in place while other events run; writes go to the model of their end"
  (setup
    (app "examples/await_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#slow"))
    (expect-text (css "#status") "loading")
    (only web (host expect running 1))
    (click (css "#chain"))
    (click (css "#inc"))
    (click (css "#inc"))
    (click (css "#inc"))
    (expect-text (css "#inc") "count 3")
    (until 5000 (expect-text (css "#chained") "200 [\"A real fetch, answered by the dev server.\"]"))
    (expect-text (css "#status") "loading")
    (only web (host expect running 1))
    (until 5000 (expect-text (css "#status") "done"))
    (expect-text (css "#quote") "[\"late\"]")
    (expect-text (css "#inc") "count 3")
    (click (css "li .load" :nth 0))
    (click (css "#reverse"))
    (expect-text (css "li" :nth 0) "i1load")
    (expect-text (css "li" :nth 1) "i0load")
    (until 5000 (expect-text (css "li" :nth 1) "i0: [\"late\"]load"))
    (expect-text (css "li" :nth 0) "i1load")
    (only web (host expect running 0))
    (click (css "#nap"))
    (only web (host expect running 1))
    (click (css "#inc"))
    (advance 400)
    (expect-text (css "#napped") "")
    (advance 99)
    (expect-text (css "#napped") "")
    (advance 1)
    (expect-text (css "#napped") "woke at count 4")
    (only web (host expect running 0))
    (expect-no-task-errors)
    (expect-law)))

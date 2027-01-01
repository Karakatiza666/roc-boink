; A lambda of a handler that reads the model (tests/spec/lambda_reads_tpl): boink reads the value
; into a local before the statement, since Roc refuses a `var` in a lambda. The lambda gets the
; value at its statement: after the write before it, not the write after it. The law while a task
; waits: the task holds the value, not the model.
(test "a lambda of a handler reads the model at its statement, and its task does not hold the model"
  (setup
    (app "tests/spec/lambda_reads_tpl/app.roc")
    (seed 1)
    (hosts web blitz))
  (steps
    (click (css "#task"))
    (expect-text (css "#q") "abc")
    (expect-law)
    (advance 100)
    (expect-text (css "#log") "ab;")
    (click (css "#over"))
    (expect-text (css "#n") "2")
    (click (css "#next"))
    (click (css "#over"))
    (expect-text (css "#n") "4")
    ; An item: its name before the write of the same handler.
    (click (css ".item" :nth 1))
    (expect-law)
    (advance 100)
    (expect-text (css ".seen" :nth 1) "y;")
    ; A slot argument, and an item of the component in a lambda of a write.
    (click (css ".slot" :nth 1))
    (expect-law)
    (advance 100)
    (expect-text (css "#log") "ab;y!;")
    (click (css ".own" :nth 0))
    (expect-text (css "#log") "ab;y!;y!;")
    (expect-law)))

; A task and a reply that a subscription starts refresh the holes of the fields they write,
; also those the handler does not write (EF0, tests/spec/sub_reply_tpl): a task node writes
; `late` through the root writer, a keyed one `keyed`, and the reply of an `every` writes `status`.
(test "a reply of a subscription refreshes what it writes"
  (setup
    (app "tests/spec/sub_reply_tpl/app.roc")
    (app "tests/dvui/apps/sub_reply_tpl/app.roc" dvui)
    (seed 3)
    ; Native starts no task node.
    (hosts web blitz dvui))
  (steps
    (expect-text (css "#late") "none")
    (advance 20)
    (expect-text (css "#late") "late")
    ; Later than `late`, whose write refreshes all: nothing else covers this one.
    (advance 10)
    (expect-text (css "#keyed") "keyed")
    (expect-law)
    (advance 70)
    (expect-text (css "#ticks") "1")
    (expect-text (css "#status") "idle")
    (advance 10)
    (expect-text (css "#status") "replied")
    (expect-law)))

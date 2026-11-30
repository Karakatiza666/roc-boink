; The modal example (examples/modal.roc; was tests/e2e/modal_test.roc): show_modal! opens
; the <dialog> as a real modal (only showModal makes it match :modal; the open attribute
; alone does not), close_modal! closes it. Web only: :modal and the dialog's top layer are
; the browser's.
(test "modal: show_modal! opens a modal dialog, close_modal! closes it"
  (setup
    (app "examples/modal.roc")
    (hosts web))
  (steps
    (expect-absent (css "#prompt"))
    (click (css "#open"))
    (expect-visible (css "#prompt"))
    (expect-count (css "#confirm:modal") 1)
    (click (css "#yes"))
    (expect-absent (css "#prompt"))
    (expect-text (css "#counts") "opened 1, confirmed 1")
    (expect-law)))

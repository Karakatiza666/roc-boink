; DF6: the JFP probe's `fx_modal` (BOINK_CONSOLIDATE DF6; it failed on Blitz, where
; `show_modal!` did nothing): `show_modal!` opens the dialog as a modal, with the focus in it;
; Escape closes it, and its `close` handler gives the model's `open` back.
(test "DF6 JFP fx_modal"
  (setup
    (app "tests/parity/modal/app.roc")
    (hosts web blitz))
  (steps
    (click (css "#openj"))
    (expect-attr (css "#j") "open" "")
    (expect-count (css "#j:modal") 1)
    (expect-focused (css "#closej"))
    (press "Escape")
    (expect-no-attr (css "#j") "open")
    (expect-count (css "dialog:modal") 0)
    (expect-focused (css "#openj"))
    (expect-law)))

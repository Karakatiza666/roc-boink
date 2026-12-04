; JF1, item 3, option (c) of the behavior text: a radio group with the forms that exist today,
; a `checked` hole (`checked={size == "s"}`) and a `change` handler on each radio. A click
; checks the radio and writes the model; a model write checks its radio; a change that the
; radio's own handler refuses shows the whole group as the model has it (R1, R2). On the base it
; passes on Blitz (JF1d) and fails on the web at the refused click (step 14: the clicked radio
; stays checked). It is the reference for options (a) and (b).
(test "a radio group of checked holes and change handlers"
  (setup
    (app "tests/parity/forms/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (expect-checked (css "#size-m") true)
    (expect-checked (css "#size-s") false)
    (click (css "#size-s"))
    (expect-checked (css "#size-s") true)
    (expect-checked (css "#size-m") false)
    (expect-text (css "#size-model") "s")
    (click (css "#pick-l"))
    (expect-checked (css "#size-l") true)
    (expect-checked (css "#size-s") false)
    (expect-law)
    (click (css "#lock"))
    (click (css "#size-m"))
    (expect-text (css "#size-model") "l")
    (expect-checked (css "#size-l") true)
    (expect-checked (css "#size-m") false)
    (expect-law)
    ; A size that no radio has: a refused click leaves every radio unchecked.
    (click (css "#pick-none"))
    (click (css "#size-s"))
    (expect-text (css "#size-model") "xl")
    (expect-checked (css "#size-s") false)
    (expect-checked (css "#size-l") false)
    (expect-law)))

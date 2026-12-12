; Rows EV4 and EV8, docs/BOINK_SPECS.md 3.1 "Pointer steps": tests/spec/pointer_tpl (the header of
; pointer.scm says what EV2 and EV3 turn on). The DVUI walk runs rows 1 and 2 (G4 on DVUI: the
; checkbox's change comes before the click of the row around it in the frame's records); its host
; sends an event to one handler and has no `|prevent`, no radio input and no label around a
; checkbox, so rows 3 to 7 are the other runners'.
; The order of the handlers of one click (G2 to G6): a toggle's `input` and `change` handlers
; (each with its bind written first) run before the `click` handlers on its path, which see the
; committed value; a prevented click toggles nothing and its handlers run at once; a click on
; a label is one click, as its field's.
(test "values: the order of a toggle's change and click handlers"
  (setup
    (app "tests/spec/pointer_tpl/app.roc")
    (app "tests/spec/pointer_tpl/dvui.roc" dvui)
    (hosts native dvui-walk))
  (steps
    (click (css "#c1"))
    (expect-text (css "#l1") "hT cT")
    (click (css "#c1"))
    (expect-text (css "#l1") "hT cT hF cF")
    (click (css "#c2"))
    (expect-text (css "#l2") "h cT")
    (only native web blitz macos
      (click (css "#r3 input" :nth 0))
      (expect-text (css "#l3") "h u")
      (expect-count (css "#r3 input") 1)
      (click (css "#c4"))
      (expect-text (css "#l4") "c")
      (expect-checked (css "#c4") false)
      (click (css "#size-s"))
      (expect-text (css "#l5") "c")
      (click (css "#size-m"))
      (expect-text (css "#l5") "c c")
      (click (css "#r7 label"))
      (expect-text (css "#l7") "c")
      (expect-checked (css "#c7") true))
    (expect-law)))

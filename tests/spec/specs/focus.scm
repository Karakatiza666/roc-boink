; focus, blur and expect-focused on every runner (FS1): two fields with focus and blur
; handlers and a log of the counts. focus moves the focus (a blur event on the old field,
; then a focus event on the new one); blur takes it from the field that has it. One golden.
; Twins: tests/spec/focus/app.roc (native, web, Blitz), tests/spec/focus/dvui.roc (DVUI).
(test "focus: focus, blur and expect-focused"
  (setup
    (app "tests/spec/focus/app.roc")
    (app "tests/spec/focus/dvui.roc" dvui)
    (hosts native web blitz dvui dvui-walk))
  (steps
    (expect-text (css "#log") "first in 0, first out 0, second in 0, second out 0")
    (focus (css "#first"))
    (expect-focused (css "#first"))
    (expect-text (css "#log") "first in 1, first out 0, second in 0, second out 0")
    (focus (css "#second"))
    (expect-focused (css "#second"))
    (expect-text (css "#log") "first in 1, first out 1, second in 1, second out 0")
    (blur (css "#second"))
    (expect-text (css "#log") "first in 1, first out 1, second in 1, second out 1")
    (focus (css "#first"))
    (expect-focused (css "#first"))
    (expect-text (css "#log") "first in 2, first out 1, second in 1, second out 1")
    (expect-law)))

; The calculator on the block host (examples/calculator_tpl/; was
; tests/e2e/calculator_test.roc): lifted parts (`focus`), and an effectful handler whose
; reply is applied to the state at reply time. The div's text is the select's options
; ("+-*"), the result and the button's "fetch". The reply is a real GET of serve.mjs's
; examples/calculator_tpl/www/answer, so its check is a bounded `until`; it arrives after a
; later write to another part and changes only its own part. Web only: native has no
; server to answer the GET. The spec starts at /calculator_tpl/, the page's own path, so the
; relative URL "answer" is the app's file.
(test "calculator: lifted parts and a reply applied at reply time"
  (setup
    (app "examples/calculator_tpl/app.roc")
    (initial-location "/calculator_tpl/")
    (hosts web))
  (steps
    (fill (css "input" :nth 0) "7")
    (fill (css "input" :nth 1) "5")
    (expect-text (css "div") "+-* = 12fetch")
    (select-option (css "select") "Mul")
    (expect-text (css "div") "+-* = 35fetch")
    (click (css "button"))
    (fill (css "input" :nth 0) "8")
    (until 5000 (expect-text (css "div") "+-* = 40fetch42"))
    (expect-law)))

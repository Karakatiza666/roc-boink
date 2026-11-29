; Converted from tests/desktop/sched/checks.txt (and its DVUI twin
; tests/dvui/sched/checks.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). tests/desktop/sched/apps/checks.roc (from examples/dvui/checks.roc, phase 11):
; per-field server checks as row tasks keyed by the value (typing cancels a check by data),
; and submit, which waits with when! until no field is checking. HTTP is the script's routes.
(test "Sched checks"
  (setup
    (app "tests/desktop/sched/apps/checks.roc")
    (app "examples/dvui/checks.roc" dvui)
    (args "http://a.test")
    (hosts desktop dvui))
  (steps
    (only desktop dvui
      (host route GET "http://a.test/validate/username?v=al" 200 "taken" 100)
      (host route GET "http://a.test/validate/username?v=ali" 200 "ok" 100)
      (host route GET "http://a.test/validate/email?v=a@b.c" 200 "ok" 50)
      (host route GET "http://a.test/validate/invite?v=x" 200 "ok" 150)
      (host route POST "http://a.test/signup" 201 "" 30)
      (host sim)
      ; Blur checks the field; typing during the check cancels it (in its request).
      (dispatch (css "div.field input" :nth 0) input "al")
      (dispatch (css "div.field input" :nth 0) focus "false"))
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "checking...")
    (expect-text (css "div.field" :nth 1) "")
    (expect-text (css "div.field" :nth 2) "")
    (advance 50)
    (only desktop dvui (dispatch (css "div.field input" :nth 0) input "ali"))
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "")
    (expect-text (css "div.field" :nth 1) "")
    (expect-text (css "div.field" :nth 2) "")
    (only desktop dvui (host expect running 0))
    (advance 100)
    (only desktop dvui (dispatch (css "div.field input" :nth 0) focus "false"))
    (advance 100)
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "ok")
    (expect-text (css "div.field" :nth 1) "")
    (expect-text (css "div.field" :nth 2) "")
    ; Submit with an empty field: it is invalid at once, nothing is posted, and the
    ; defer puts the submit state back to Idle.
    (click (css "button"))
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "ok")
    (expect-text (css "div.field" :nth 1) "required")
    (expect-text (css "div.field" :nth 2) "required")
    (expect-text (css "main" :nth 0) "okrequiredrequiredSubmitIdle")
    ; Fill the rest; submit asks for both checks and waits until they end.
    (only desktop dvui
      (dispatch (css "div.field input" :nth 1) input "a@b.c")
      (dispatch (css "div.field input" :nth 2) input "x"))
    (click (css "button"))
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "ok")
    (expect-text (css "div.field" :nth 1) "checking...")
    (expect-text (css "div.field" :nth 2) "checking...")
    (expect-text (css "main" :nth 0) "okchecking...checking...SubmitWaiting")
    (advance 50)
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "ok")
    (expect-text (css "div.field" :nth 1) "ok")
    (expect-text (css "div.field" :nth 2) "checking...")
    (expect-text (css "main" :nth 0) "okokchecking...SubmitWaiting")
    (advance 100)
    (expect-count (css "div.field") 3)
    (expect-text (css "div.field" :nth 0) "ok")
    (expect-text (css "div.field" :nth 1) "ok")
    (expect-text (css "div.field" :nth 2) "ok")
    (expect-text (css "main" :nth 0) "okokokSubmitPosting")
    (advance 30)
    (expect-text (css "main" :nth 0) "okokokSubmitSent")
    (only desktop dvui (host expect running 0))))

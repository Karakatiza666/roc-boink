; The focus effect boink generates for a form (FM3, MR3) on the Blitz host: an invalid submit bumps
; `F.focus`, and the keyed `<boink:effect>` calls `ctx.focus!` with the attribute selector
; `[aria-invalid="true"]`. The effect runs in the refresh after the submit, so the host moves the
; focus after that refresh, to the first invalid field in document order (the same step on web).
(test "Form focus effect: an invalid submit focuses the first invalid field"
  (setup
    (app "tests/blitz/forms_effect/app.roc")
    (hosts blitz))
  (steps
    (expect-text (css "#counts") "focus 0")
    (click (css "#save"))
    (expect-text (css "#counts") "focus 1")
    (expect-attr (css "#name") "aria-invalid" "true")
    (only blitz (host expect invalid "#name" "true"))
    (expect-focused (css "#name"))
    ; Fixing the name moves the next failed submit to the email.
    (fill (css "#name") "Ada")
    (click (css "#save"))
    (expect-text (css "#counts") "focus 2")
    (expect-focused (css "#email"))
    (expect-law)))

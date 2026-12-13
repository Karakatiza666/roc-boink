; Form accessibility on the Blitz host (FM5): `ctx.focus!` with an attribute selector (the first
; element that matches, here the first invalid field in document order) and with an id; `aria-invalid`
; is the node's invalid state in the AccessKit tree, and `aria-describedby` names the message element
; (`host expect invalid SEL true|false` and `host expect described-by SEL ID` read the tree as an
; assistive technology does).
(test "Forms: focus on the first invalid field, the invalid state and the description in AccessKit"
  (setup
    (app "tests/blitz/forms_a11y/forms.roc")
    (hosts blitz))
  (steps
    ; Nothing shows before a submit: no field is invalid, and no selector matches.
    (only blitz (host expect invalid "#name" "false"))
    (fill (css "#age") "x")
    (click (css "#submit"))
    ; Name and email are empty, age is not a number: the first in document order has the focus.
    (expect-focused (css "#name"))
    (expect-attr (css "#name") "aria-invalid" "true")
    (expect-text (css "#name-msg") "Name is required")
    (only blitz
      (host expect invalid "#name" "true")
      (host expect invalid "#email" "true")
      (host expect invalid "#age" "true")
      (host expect described-by "#name" "name-msg"))
    ; Fixing the first moves the next submit to the next invalid one.
    (fill (css "#name") "Ada")
    (only blitz (host expect invalid "#name" "false"))
    (click (css "#submit"))
    (expect-focused (css "#email"))
    (fill (css "#email") "ada@example.com")
    (fill (css "#age") "36")
    (only blitz
      (host expect invalid "#email" "false")
      (host expect invalid "#age" "false"))
    ; A selector by id.
    (click (css "#to-email"))
    (expect-focused (css "#email"))
    (expect-law)))

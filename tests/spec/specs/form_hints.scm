; FM9 (docs/BOINK_SCHEMA.md 27): a form field's hints (`F.hint(key)`) become native attributes,
; on web and Blitz (tests/spec/form_hints_tpl): `required` from `required`, `minlength` and
; `maxlength` from the text rules, `min`, `max` and `step` from the number rules; an element's own
; attributes win, and a field with no hint has no constraint (the empty value, which a browser reads as none).
(test "FM9 native attributes from the hints"
  (setup
    (app "tests/spec/form_hints_tpl/app.roc")
    (hosts web blitz))
  (steps
    (expect-attr (css "#name") "required" "")
    (expect-attr (css "#name") "minlength" "2")
    (expect-attr (css "#name") "maxlength" "20")
    (expect-no-attr (css "#name") "min")
    (expect-no-attr (css "#nick") "required")
    (expect-attr (css "#nick") "maxlength" "")
    (expect-attr (css "#age") "min" "0")
    (expect-attr (css "#age") "max" "120")
    (expect-attr (css "#age") "step" "1")
    (expect-no-attr (css "#age") "required")
    (expect-no-attr (css "#own") "required")
    (expect-attr (css "#own") "maxlength" "5")
    (expect-law)))

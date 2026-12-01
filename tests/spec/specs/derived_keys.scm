; Script functions of `model` in the filter of an `{#each}` at the root (docs/TEMPLATES_DESIGN.md
; 5.5, DS1): tests/spec/derived_keys_tpl. The fields it reads are key fields, so a root write of
; `filter` calls the keys. Web only: the check host applies the read sets.
(test "derived: a script function in a filter"
  (setup
    (app "tests/spec/derived_keys_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#vis") "AB")
    (click (css "#flt"))
    (expect-law)
    (expect-text (css "#vis") "B")
    (click (css "#flt"))
    (expect-law)
    (expect-text (css "#vis") "AB")))

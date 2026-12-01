; Derived values: functions of `<script>` called in a template (docs/TEMPLATES_DESIGN.md 5.5,
; DS1): tests/spec/derived_tpl. Typing in the draft calls only its own hole: no `left(model)` or
; `label(model)` hole runs. A write of `todos[].done` calls them, also in the items. A write of a
; title calls `first_title(model)`, which returns a field of an item, and the title holes of both
; items (an item that calls `left(model)` has the list as an outer field). `expect-law` checks that
; no hole changed outside the write set the template states.
(test "derived: the holes that a script function reads for"
  (setup
    (app "tests/spec/derived_tpl/app.roc")
    (hosts web blitz))
  (steps
    (expect-text (css "#left") "2 items")
    (expect-text (css "#first") "A")
    (fill (css "#draft") "x")
    (expect-calls 1)
    (expect-law)
    (click (css "button" :nth 0))
    (expect-text (css "#left") "1 item")
    (expect-text (css "#first") "B")
    (expect-text (css "button" :nth 2) "B of 1")
    (expect-calls 5)
    (expect-law)
    (click (css "button" :nth 3))
    (expect-text (css "#first") "item")
    (expect-text (css "button" :nth 2) "item of 1")
    (expect-calls 3)
    (expect-law)
    (click (css "button" :nth 0))
    (expect-text (css "#left") "2 items")
    (expect-text (css "#first") "A")
    (expect-law)))

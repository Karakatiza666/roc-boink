; A method of a nominal type named like a List item function (docs/TEMPLATES_DESIGN.md 5.5,
; RS2): tests/spec/read_sets_tpl. `bag.any` is `Bag.any`, which reads `bag.bonus`, not List's
; `any`: the hole reads all of `bag`, so a write of `bag.bonus` calls it. `expect-law` checks
; that no hole changed outside the write set the template states. Web only, as
; read_sets_items.scm.
(test "read sets: a nominal method named any; a write of bag.bonus"
  (setup
    (app "tests/spec/read_sets_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#any") "no")
    (click (css "#bonus"))
    (expect-text (css "#any") "yes")
    (expect-law)))

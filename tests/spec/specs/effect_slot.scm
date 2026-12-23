; Effects in slot content (EF4b, docs/EFFECT_DESIGN.md 7.2): each task reads the slot argument
; `item` and adds its name to `log` (a derived key) or `log2` (a written key). A new name of the
; item starts both tasks again (tests/spec/effect_slot_tpl). Web only.
; The law after the restart (EF4c): the task holds the values it read at its start, not the
; model (the list was a part of the model that it held).
(test "effect in slot content: a new value of the slot argument starts the task again"
  (setup
    (app "tests/spec/effect_slot_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#log") "a;")
    (expect-text (css "#log2") "a;")
    (click (css "#ren"))
    (expect-text (css ".name") "a!")
    (expect-text (css "#log") "a;a!;")
    (expect-text (css "#log2") "a;a!;")
    (expect-law)))

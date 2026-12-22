; An effect in slot content (EF4b, docs/EFFECT_DESIGN.md 7.2): its task reads the slot argument
; `item` and adds its name to `log`. A new name of the item starts the task again, because the
; derived key has the value of the argument (tests/spec/effect_slot_tpl). Web only.
; The law is read before the restart: after a restart, a task that reads a slot argument holds
; a part of the model, with a written key too (an open finding of EF4b).
(test "effect in slot content: a new value of the slot argument starts the task again"
  (setup
    (app "tests/spec/effect_slot_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#log") "a;")
    (expect-law)
    (click (css "#ren"))
    (expect-text (css ".name") "a!")
    (expect-text (css "#log") "a;a!;")))

; A reply of `do` is quiet (EF3b, docs/EFFECT_DESIGN.md 6, 10; tests/spec/effect_do_quiet_tpl): the
; `do` starts `c.after!(10, ...)` at mount, and when the timer is due the host drops its reply with
; no call and no refresh. The checkpoint "due" counts the work of the `advance`: 0 updates and 0
; hole calls on every runner (effect_do_quiet.react).
(test "effect do: a reply does not refresh"
  (setup
    (app "tests/spec/effect_do_quiet_tpl/app.roc")
    (app "tests/dvui/apps/effect_do_quiet_tpl/app.roc" dvui)
    (seed 3)
    (hosts web blitz dvui))
  (steps
    (expect-text (css "#theme") "a")
    (advance 20)
    (expect-react "due" :skip starts cancels ends running holes)
    (expect-text (css "#theme") "a")))

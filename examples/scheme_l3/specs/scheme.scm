; The colour scheme example (examples/scheme_l3/app.roc; was tests/e2e/scheme_test.roc):
; `Html.on_scheme` and `Html.on_reduced_motion` give one turn each when they mount, with the
; browser's preference (the default here: light, no-preference); both subscriptions run.
; Web only: TestHost gives the media subscriptions no mount turn.
(test "scheme: the mount turns of the scheme and motion subscriptions"
  (setup
    (app "examples/scheme_l3/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#log") "scheme light, motion no-preference")
    (expect-text (css "#scheme") "light")
    (expect-text (css "#motion") "no-preference")
    (expect-subs 2)
    (expect-law)))

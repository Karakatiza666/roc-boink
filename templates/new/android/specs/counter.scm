; specs/counter.scm: the counter of `boink new`. The Android spec host comes in a later boink
; (`boink test --no-specs` until then). The app is the app directory's, so the spec names no app.
(test "counter goes up and down"
  (setup)
  (steps
    (expect-visible (text "0"))
    (click (role button :name "+"))
    (click (role button :name "+"))
    (expect-visible (text "2"))
    (click (role button :name "-"))
    (expect-visible (text "1"))))

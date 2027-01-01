; specs/counter.scm: the counter of `boink new`. iOS has no spec host yet: `boink test --no-specs`
; runs the expects only. The app is the app directory's, so the spec names no app.
(test "counter goes up and down"
  (setup)
  (steps
    (expect-visible (text "0"))
    (click (role button :name "+"))
    (click (role button :name "+"))
    (expect-visible (text "2"))
    (click (role button :name "-"))
    (expect-visible (text "1"))))

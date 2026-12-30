; The date, time and color pickers: a new value reaches the model through `bind:value`, and the
; picker shows the model's.
(test "Controls: pickers"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-value (label "Day") "2026-01-05")
    (fill (label "Day") "2026-03-04")
    (expect-value (label "Day") "2026-03-04")
    (fill (label "At") "17:45")
    (expect-value (label "At") "17:45")
    (fill (label "Tint") "#ff8800")
    (expect-value (label "Tint") "#ff8800")
    (expect-visible (text "Day is 2026-03-04 at 17:45, tint #ff8800"))
    (expect-law)))

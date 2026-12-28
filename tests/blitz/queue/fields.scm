; Blitz patch 0070: an input that is a line of text has a text field's box with no CSS size.
; A number input was a box of a few pixels that showed nothing, and the date, month, week,
; time, datetime-local, color and unknown types had no editor.
(test "Blitz queue/fields"
  (setup
    (app "tests/blitz/queue/fields.roc")
    (hosts blitz))
  (steps
    (size 420 520)
    (expect-rect (css "#number") 8 2 306 25.2)
    (expect-rect (css "#date") 8 34.2 306 25.2)
    (expect-rect (css "#text") 8 66.4 306 25.2)
    (expect-rect (css "#email") 8 98.6 306 25.2)
    (expect-rect (css "#url") 8 130.8 306 25.2)
    (expect-rect (css "#tel") 8 163 306 25.2)
    (expect-rect (css "#search") 8 195.2 306 25.2)
    (expect-rect (css "#time") 8 227.4 306 25.2)
    (expect-rect (css "#datetime-local") 8 259.6 306 25.2)
    (expect-rect (css "#month") 8 291.8 306 25.2)
    (expect-rect (css "#week") 8 324 306 25.2)
    (expect-rect (css "#color") 8 356.2 306 25.2)
    (expect-rect (css "#unknown") 8 388.4 306 25.2)
    (only blitz (host expect ink "#number" 20))
    (only blitz (host expect pixels "tests/blitz/queue/goldens/fields.png" 32 1))
    (only blitz (host type "#date" "2026-12-27"))
    (expect-value (css "#date") "2026-12-27")
    (expect-text (css "#echo") "12|2026-12-27")
    (expect-law)))

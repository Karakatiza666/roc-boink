; Flow and grid: their children in order, and the words of their layout. The places of the
; children are the Mac runner's: a flow of 200 points holds two boxes of 80 in a line.
(test "Looks: flow and grid"
  (setup
    (app "examples/macos/looks/app.roc" macos))
  (steps
    (expect-attr (css "#tags") "spacing" "8")
    (expect-attr (css "#tags") "line-spacing" "8")
    (expect-attr (css "#cells") "columns" "fixed:3")
    (expect-attr (css "#cells") "padding" "4 4 4 4")
    (expect-attr (css "#tiles") "columns" "at-least:160")
    (expect-attr (css "#actions") "align" "trailing")
    (expect-text (css "text" :nth 0) "One")
    (expect-text (css "text" :nth 1) "Two")
    (expect-text (css "text" :nth 2) "Three")
    (expect-text (css "text" :nth 3) "North")
    (check (label "Lift the card"))
    (expect-text (css "text" :nth 3) "Four")
    (expect-visible (css "#four"))
    (uncheck (label "Lift the card"))
    (expect-text (css "text" :nth 3) "North")
    (expect-absent (css "#four"))
    (expect-law)
    ; The Linux test host has no layout: it stops here (flow.linux.verdict).
    (expect-rect (css "#one") 24 24 80 20)
    (expect-rect (css "#two") 112 24 80 20)
    (expect-rect (css "#three") 24 52 80 20)))

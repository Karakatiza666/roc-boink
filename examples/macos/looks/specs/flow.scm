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
    ; The places are in the window's content: the window's padding of 20 and the stack's of 24.
    (expect-rect (css "#one") 44 44 80 20)
    (expect-rect (css "#two") 132 44 80 20)
    (expect-rect (css "#three") 44 72 80 20)))

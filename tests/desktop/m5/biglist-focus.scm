; Converted from tests/desktop/m5/biglist-focus.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M5: the focused row of a culled list
; (`Html.each_window`) stays mounted while it is scrolled out (at its place, after a gap
; spacer), so its node, the focus, the caret and the typed text survive; Tab moves on from it;
; it keeps its stripe.
(test "Desktop m5/biglist-focus"
  (setup
    (app "examples/biglist/desktop.roc")
    (args "100000")
    (hosts desktop))
  (steps
    (only desktop (host type "#r6 .note" "hello"))
    (expect-focused (css "#r6 .note"))
    (expect-text (css "#status") "100000 rows; 0 done; focus 6")
    (wheel (css "#list") 2400)
    (expect-count (css "#r6") 1)
    (expect-count (css "#list > .row") 20)
    (expect-focused (css "#r6 .note"))
    (expect-rect (css "#r6") 9 -2231 462 24)
    (expect-css (css "#r6") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r97") background-color "rgb(220, 232, 255)")
    (only desktop (host type "#r6 .note" " world"))
    (expect-value (css "#r6 .note") "hello world")
    (only desktop (host expect selection "#r6 .note" 11 11))
    ; Back: the row is in the window again, with its node and text.
    (wheel (css "#list") -2300)
    (expect-focused (css "#r6 .note"))
    (expect-value (css "#r6 .note") "hello world")
    (expect-rect (css "#r6") 9 69 462 24)
    ; Below the window: a row focused far down, then the box scrolled back to the top.
    (wheel (css "#list") 2300)
    (only desktop (host type "#r101 .note" "far"))
    (expect-text (css "#status") "100000 rows; 0 done; focus 101")
    (wheel (css "#list") -2400)
    (expect-count (css "#r101") 1)
    (expect-focused (css "#r101 .note"))
    (expect-rect (css "#r101") 9 2449 462 24)
    (expect-css (css "#r101") background-color "rgb(220, 232, 255)")
    (only desktop (host type "#r101 .note" "!"))
    (expect-value (css "#r101 .note") "far!")
    (wheel (css "#list") 2300)
    (expect-rect (css "#r101") 9 149 462 24)
    (wheel (css "#list") -2300)
    (only desktop (host type "#r6 .note" ""))
    (press "Tab")
    (expect-focused (css "#r7 .done"))
    (expect-text (css "#status") "100000 rows; 0 done; focus 7")
    ; A row the focus left is unpinned: scrolled out, it unmounts; its text is in the model.
    (wheel (css "#list") 2400)
    (expect-count (css "#r6") 0)
    (expect-count (css "#r7") 1)
    (wheel (css "#list") -2400)
    (expect-value (css "#r6 .note") "hello world")))

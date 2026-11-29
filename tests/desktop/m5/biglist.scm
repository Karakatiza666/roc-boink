; Converted from tests/desktop/m5/biglist.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M5: list culling in the engine
; (`Html.each_window`, docs/gpu/blitz-design.md 8.4) on a real Blitz document:
; examples/biglist/desktop.roc, 100,000 rows of 24 px in a 240 px box. Only the rows in the
; window plus 4 rows of overscan are mounted, between spacers that keep the box's scroll
; height; a scroll moves the window (the box's `scroll` data is "TOP HEIGHT"); rows that stay
; keep their nodes; the render law holds after every step.
(test "Desktop m5/biglist"
  (setup
    (app "examples/biglist/desktop.roc")
    (args "100000")
    (hosts desktop))
  (steps
    (expect-count (css "#list > .row") 15)
    (expect-rect (css "#r0") 9 25 462 24)
    (expect-rect (css "#r14") 9 361 462 24)
    ; The first spacer is followed by a filler, so row 0 is the third child: odd, as in the
    ; whole list (sibling parity, `ListWindow.stripe`).
    (expect-text (css "#list > .row:nth-child(3) .label") "Row 0")
    (expect-css (css "#r0") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r1") background-color "rgb(220, 232, 255)")
    ; Scrolls by odd numbers of rows: 5 rows (the window starts at row 1), then 1, then 3. Each
    ; row keeps the stripe of its index in the list: even rows white, odd rows blue.
    (wheel (css "#list") 120)
    ; The allocation gate (tests/desktop/alloc_limits.txt): a scroll by 5 rows, then by 1.
    (only desktop (host allocs scroll))
    (expect-count (css "#list > .row") 19)
    (expect-count (css "#r0") 0)
    (expect-rect (css "#r5") 9 25 462 24)
    (expect-css (css "#r1") background-color "rgb(220, 232, 255)")
    (expect-css (css "#r2") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r5") background-color "rgb(220, 232, 255)")
    (wheel (css "#list") 24)
    (only desktop (host allocs scroll-row))
    (expect-count (css "#r1") 0)
    (expect-css (css "#r2") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r3") background-color "rgb(220, 232, 255)")
    (expect-css (css "#r6") background-color "rgb(255, 255, 255)")
    (wheel (css "#list") 72)
    (expect-rect (css "#r9") 9 25 462 24)
    (expect-css (css "#r5") background-color "rgb(220, 232, 255)")
    (expect-css (css "#r9") background-color "rgb(220, 232, 255)")
    (expect-css (css "#r10") background-color "rgb(255, 255, 255)")
    ; Far down and to the end: the last row sits at the bottom of the box.
    (wheel (css "#list") 1000000)
    (expect-css (css "#r41672") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r41673") background-color "rgb(220, 232, 255)")
    (wheel (css "#list") 100000000)
    (expect-text (css "#r99999 .label") "Row 99999")
    (expect-rect (css "#r99999") 9 239 462 24)
    (expect-css (css "#r99999") background-color "rgb(220, 232, 255)")
    (wheel (css "#list") -100000000)
    (expect-rect (css "#r0") 9 25 462 24)
    ; The Tailwind list (`odd:bg-amber-100 even:bg-sky-100`: row 0 is child 1 of the whole list,
    ; so even rows are amber) after scrolls by 5, 1 and 3 rows of 24 px.
    (expect-css (css "#t0") background-color "oklch(0.962 0.059 95.617)")
    (expect-css (css "#t1") background-color "oklch(0.951 0.026 236.824)")
    (wheel (css "#tw") 120)
    (wheel (css "#tw") 24)
    (expect-count (css "#t1") 0)
    (expect-css (css "#t2") background-color "oklch(0.962 0.059 95.617)")
    (expect-css (css "#t7") background-color "oklch(0.951 0.026 236.824)")
    (wheel (css "#tw") 72)
    (expect-count (css "#t4") 0)
    (expect-css (css "#t9") background-color "oklch(0.951 0.026 236.824)")
    (expect-css (css "#t10") background-color "oklch(0.962 0.059 95.617)")
    ; A row's checkbox writes its row (the index in the list, not the place in the window).
    (wheel (css "#list") 2400)
    (only desktop (host toggle "#r103 .done"))
    (expect-checked (css "#r103 .done") true)
    (expect-attr (css "#r103") "class" "row done")
    (expect-text (css "#status") "100000 rows; 1 done; focus 103")
    (wheel (css "#list") -2400)
    (wheel (css "#list") 2400)
    (expect-checked (css "#r103 .done") true)
    (wheel (css "#list") -2400)))

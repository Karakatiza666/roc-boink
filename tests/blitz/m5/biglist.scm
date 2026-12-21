; Converted from tests/blitz/m5/biglist.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M5: list culling in the engine
; (`Html.each_lazy`, docs/gpu/blitz-design.md 8.4, WN4) on a real Blitz document:
; examples/biglist_l3/blitz.roc, 10,000 rows of 24 px in a 240 px box (238 px inside its border); the
; render law after every step prints each row of a lazy each, so 100,000 rows would cost seconds a step.
; Only the rows in view plus 4 rows of overscan are mounted, between spacers that keep the
; box's scroll height; a scroll moves the places (the host measures the rows, `lazy.rs`); rows
; that stay keep their nodes; the render law holds after every step.
(test "Blitz m5/biglist"
  (setup
    (app "examples/biglist_l3/blitz.roc")
    (args "10000")
    (hosts blitz))
  (steps
    (expect-count (css "#list > .row") 14)
    (expect-rect (css "#r0") 9 25 462 24)
    (expect-rect (css "#r13") 9 337 462 24)
    ; The first spacer is followed by a filler, so row 0 is the third child: odd, as in the
    ; whole list (sibling parity, `ListWindow.stripe`).
    (expect-text (css "#list > .row:nth-child(3) .label") "Row 0")
    (expect-css (css "#r0") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r1") background-color "rgb(220, 232, 255)")
    ; Scrolls by odd numbers of rows: 5 rows (the window starts at row 1), then 1, then 3. Each
    ; row keeps the stripe of its index in the list: even rows white, odd rows blue.
    (wheel (css "#list") 120)
    ; The allocation gate (tests/blitz/alloc_limits.txt): a scroll by 5 rows, then by 1.
    (only blitz (host allocs scroll))
    (expect-count (css "#list > .row") 18)
    (expect-count (css "#r0") 0)
    (expect-rect (css "#r5") 9 25 462 24)
    (expect-css (css "#r1") background-color "rgb(220, 232, 255)")
    (expect-css (css "#r2") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r5") background-color "rgb(220, 232, 255)")
    (wheel (css "#list") 24)
    (only blitz (host allocs scroll-row))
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
    (wheel (css "#list") 100000)
    (expect-css (css "#r4172") background-color "rgb(255, 255, 255)")
    (expect-css (css "#r4173") background-color "rgb(220, 232, 255)")
    (wheel (css "#list") 100000000)
    (expect-text (css "#r9999 .label") "Row 9999")
    (expect-rect (css "#r9999") 9 239 462 24)
    (expect-css (css "#r9999") background-color "rgb(220, 232, 255)")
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
    (only blitz (host toggle "#r103 .done"))
    (expect-checked (css "#r103 .done") true)
    (expect-attr (css "#r103") "class" "row done")
    (expect-text (css "#status") "10000 rows; 1 done; focus 103")
    (wheel (css "#list") -2400)
    (wheel (css "#list") 2400)
    (expect-checked (css "#r103 .done") true)
    (wheel (css "#list") -2400)))

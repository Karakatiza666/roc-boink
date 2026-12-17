; The rows of a lazy list have their own heights (WN3): tests/spec/lazy_heights/app.roc has 1,000
; rows in a box of 200 px, 60 px high for each id that is a multiple of 3, else 20 px. The host measures
; them: `scroll_to!` with Index 500 and Start puts row 500 at the top of the box, whatever the heights
; of the rows before it; Nearest scrolls no row that is in view; a row that grows moves the rows
; below it.
(test "lazy: rows of 20 and 60 px, scroll_to! and a row that grows"
  (setup
    (app "tests/spec/lazy_heights/app.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 400 600)
    (expect-rect (css "#r0") 0 0 300 60)
    (expect-rect (css "#r1") 0 60 300 20)
    (click (css "#to500"))
    (expect-rect (css "#r500") 0 0 300 20)
    (expect-rect (css "#r501") 0 20 300 60)
    (click (css "#near501"))
    (expect-rect (css "#r501") 0 20 300 60)
    (expect-law)
    (click (css "#to0"))
    (expect-rect (css "#r2") 0 80 300 20)
    (click (css "#grow"))
    (expect-rect (css "#r1") 0 60 300 100)
    (expect-rect (css "#r2") 0 160 300 20)
    (expect-law)))

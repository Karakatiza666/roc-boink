; tests/parity/engines/engines_glide.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step E3 (docs/ANIMATION_ENGINES.md 13): a user
; `animate:` function, `glide` of engines_web.roc, written on `Anim.move` with the symbolic
; delta: `translate(calc(dx * u), calc(dy * u * 0.5))`, 200 ms linear. The host binds
; `var(--boink-dx)` and `var(--boink-dy)` per item; the y move is half the delta. The items of
; #ulist are 20 px high: #ua at 240, #ub 260, #uc 280, #ud 300.
(test "Parity engines_glide"
  (setup
    (app "tests/parity/engines/engines_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-rect (css "#ua") 0 240 100 20)
    (expect-rect (css "#ud") 0 300 100 20)
    (click (css "#rev"))
    (expect-css (css "#ua") transform "matrix(1, 0, 0, 1, 0, -30)")
    (expect-css (css "#ub") transform "matrix(1, 0, 0, 1, 0, -10)")
    (expect-css (css "#uc") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#ud") transform "matrix(1, 0, 0, 1, 0, 30)")
    (advance 100)
    (expect-css (css "#ua") transform "matrix(1, 0, 0, 1, 0, -15)")
    (expect-css (css "#ub") transform "matrix(1, 0, 0, 1, 0, -5)")
    (expect-css (css "#ud") transform "matrix(1, 0, 0, 1, 0, 15)")
    (advance 100)
    (expect-css (css "#ua") transform "none")
    (expect-css (css "#ud") transform "none")
    (expect-rect (css "#ua") 0 300 100 20)
    (expect-rect (css "#ud") 0 240 100 20)
    (expect-animating false)
    (expect-law)
    ; A leave: #b goes from the lists (in #list it leaves the flow, #b2 goes at once), so #ulist
    ; starts 40 px higher and #ub goes: #ud 240 to 200, #uc 260 to 220, #ua 300 to 240. The host
    ; keeps the old rects before the first op of the batch (before #b2 goes), so dy is 40, 40, 60
    ; and the y move (half) is 20, 20, 30.
    (click (css "#drop"))
    (expect-count (css "#ub") 0)
    (expect-css (css "#ud") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#uc") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-css (css "#ua") transform "matrix(1, 0, 0, 1, 0, 30)")
    (advance 100)
    (expect-css (css "#ud") transform "matrix(1, 0, 0, 1, 0, 10)")
    (expect-css (css "#ua") transform "matrix(1, 0, 0, 1, 0, 15)")
    (advance 100)
    (expect-css (css "#ua") transform "none")
    (expect-rect (css "#ua") 0 240 100 20)
    (expect-animating false)
    (expect-law)
    ; Reduced motion: `glide` has no `.always()`, so the items move at once.
    (click (css "#reset"))
    (advance 200)
    (motion reduce)
    (click (css "#rev"))
    (expect-css (css "#ua") transform "none")
    (expect-css (css "#ud") transform "none")
    (advance 200)
    (expect-animating false)
    (expect-law)
    (motion no-preference)))

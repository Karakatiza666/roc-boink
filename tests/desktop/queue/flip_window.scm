; Converted from tests/desktop/queue/flip_window.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/flip_window"
  (setup
    (app "tests/desktop/queue/flip_window.roc")
    (hosts desktop))
  (steps
    (size 200 300)
    ; Step E4 (docs/ANIMATION_ENGINES.md 12.3): a FLIP in a secondary window (flip_window.roc).
    ; The main list first: `#m1` at 40 px, `#m2` at 60 px.
    (only desktop (host expect windows 1))
    (expect-keyframes 1)
    (click (css "#mrev"))
    (expect-css (css "#m1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (advance 200)
    (expect-css (css "#m1") transform "none")
    (expect-animating false)
    ; The window `#side`: `#wrev` at 0, `#w1` at 20, `#w2` at 40, `#w3` at 60 px of its document.
    (click (css "#open"))
    (only desktop
      (host expect windows 2)
      (host expect title "#side" "Side"))
    (expect-rect (css "#w1") 0 20 100 20)
    (expect-rect (css "#w3") 0 60 100 20)
    (expect-law)
    (click (css "#wrev"))
    ; The same spec text: no new rule; the window's document has the rule.
    (expect-keyframes 1)
    (expect-css (css "#w1") transform "matrix(1, 0, 0, 1, 0, -40)")
    (expect-css (css "#w2") transform "none")
    (expect-css (css "#w3") transform "matrix(1, 0, 0, 1, 0, 40)")
    (expect-css (css "#w1") animation-name "boink-k0-in")
    (expect-css (css "#m1") transform "none")
    (advance 100)
    (expect-css (css "#w1") transform "matrix(1, 0, 0, 1, 0, -20)")
    (expect-css (css "#w3") transform "matrix(1, 0, 0, 1, 0, 20)")
    (expect-animating true)
    (advance 100)
    (expect-css (css "#w1") transform "none")
    (expect-css (css "#w3") transform "none")
    (expect-rect (css "#w1") 0 60 100 20)
    (expect-rect (css "#w3") 0 20 100 20)
    (expect-animating false)
    (expect-law)))

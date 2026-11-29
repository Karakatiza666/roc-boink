; tests/parity/builtin/builtin_once.txt as a spec (docs/BOINK_SPECS.md 6.5, SP3e), on the web
; and desktop runners with the same lines. Step A7 (docs/ANIMATION_DESIGN.md 8.5): the host
; registers the keyframes of a spec once, when its template arrives, not at each play. The
; app has 9 built-in specs (#p2 has the spec of #fade).
(test "Parity builtin_once: each built-in spec is registered once"
  (setup
    (app "tests/parity/builtin/builtin_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle"))
    (click (css "#toggle2"))
    (advance 400)
    (expect-keyframes 9)
    (click (css "#toggle"))
    (click (css "#toggle2"))
    (advance 400)
    ; Open, hide during the intro (the outro starts at its progress), open again.
    (click (css "#toggle"))
    (advance 100)
    (click (css "#toggle"))
    (advance 400)
    (expect-count (css "#box") 0)
    (click (css "#toggle"))
    (advance 400)
    (expect-count (css "#box") 1)
    (expect-keyframes 9)
    (expect-law)))

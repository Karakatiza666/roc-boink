; MC4b (docs/ANIMATION_DESIGN.md 4.7): a row that crosses the edge of a windowed each plays
; nothing, on the web and Blitz runners with the same lines. `#box` mounts `#r0` to `#r3`;
; each row fades in and out (1 s, linear, global). `#ins` puts `#x` at the top of the full
; window: `#x` fades in, `#r3` (pushed out) goes at once, with no outro. `#del` removes
; `#r0` inside the window: it fades out, and `#r4` (pulled in) comes with no intro.
(test "Parity window_cross: a row that crosses the window edge plays nothing; an insert or a removal inside plays"
  (setup
    (app "tests/parity/flip/window_cross_web.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 200 300)
    (expect-count (css "#box .it") 4)
    (expect-animating false)
    (click (css "#ins"))
    (expect-count (css "#x") 1)
    (expect-count (css "#r3") 0)
    (expect-count (css "#box .it") 4)
    (expect-css (css "#x") opacity "0")
    (advance 500)
    (expect-css (css "#x") opacity "0.5")
    (advance 500)
    (expect-animating false)
    (expect-css (css "#x") opacity "1")
    (click (css "#del"))
    (expect-count (css "#r0") 1)
    (expect-count (css "#r3") 1)
    (expect-css (css "#r3") opacity "1")
    (advance 500)
    (expect-css (css "#r0") opacity "0.5")
    (expect-css (css "#r3") opacity "1")
    (advance 500)
    (expect-count (css "#r0") 0)
    (expect-count (css "#box .it") 4)
    (expect-animating false)
    (expect-law)))

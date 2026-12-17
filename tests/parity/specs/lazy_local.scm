; EI1 (docs/ANIMATION_DESIGN.md 4.7): window_cross with a local fade on the rows. A lazy each has no place switch around a row, so a row's local intro and
; outro play on an insert or a removal inside the slice, on the web and Blitz runners with
; the same lines; a row that crosses the edge plays nothing (MC4b). `#box` mounts
; `#r0` to `#r3`; each row fades in and out (1 s, linear, local). `#ins` puts `#x` at the top of the full
; list: `#x` fades in, `#r3` (pushed out) goes at once, with no outro. `#del` removes
; `#r0` inside the slice: it fades out, and `#r4` (pulled in) comes with no intro.
(test "Parity lazy_local: a row's local intro and outro play on an insert or a removal inside the slice; a crosser plays nothing"
  (setup
    (app "tests/parity/flip/lazy_local_web.roc")
    (bare)
    (hosts web))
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
    ; A scroll moves the places: the rows that leave or come in play nothing, whatever their transitions
    ; (the web runner only: the box scrolls on a host with a layout).
    (scroll (css "#box") 6 3)
    (expect-count (css "#box .it") 5)
    (expect-animating false)
    (expect-law)))

; tests/parity/anim/anim_clock.txt as a spec (docs/BOINK_SPECS.md 6.5, SP3e), on the web and
; desktop runners with the same lines. Desktop work queue Q8, step A0
; (docs/ANIMATION_DESIGN.md 8): every CSS transition and animation moves with the host clock,
; here the runner's virtual clock, which moves only with `advance`.
(test "Parity anim_clock: CSS transitions and animations on the virtual clock"
  (setup
    (app "tests/parity/anim/anim_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-css (css "#a1") opacity "0")
    (expect-animating true)
    (advance 500)
    (expect-css (css "#a1") opacity "0.5")
    (click (css "#go"))
    (expect-css (css "#t1") opacity "0.2")
    (advance 500)
    (expect-css (css "#t1") opacity "0.6")
    (expect-css (css "#a1") opacity "1")
    (advance 700)
    (expect-css (css "#t1") opacity "1")
    ; Every transition and animation ended: no more frames are needed.
    (expect-animating false)
    ; Reversed half-way: back from 0.6 toward 0.2 (CSS Transitions' reversing).
    (click (css "#go"))
    (advance 500)
    (expect-css (css "#t1") opacity "0.6")
    (click (css "#go"))
    (advance 100)
    (expect-animating true)
    (advance 2000)
    (expect-css (css "#t1") opacity "1")
    (expect-animating false)
    ; Every event of the wrappers, with its event data (the property or animation name; Q8g).
    (expect-entry (css "#all") "t1 transitionend opacity")
    (expect-text (css "#all") "a1 animationstart fadein, t1 transitionrun opacity, t1 transitionstart opacity, a1 animationend fadein, t1 transitionend opacity, t1 transitionrun opacity, t1 transitionstart opacity, t1 transitioncancel opacity, t1 transitionrun opacity, t1 transitionstart opacity, t1 transitionend opacity")
    (expect-law)))

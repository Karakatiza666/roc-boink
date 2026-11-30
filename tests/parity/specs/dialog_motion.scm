; tests/parity/dialog/dialog_motion.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step A4 (docs/ANIMATION_DESIGN.md 5.1): the css
; kind follows the app's CSS. Under reduced motion neither element has a transition
; (`transition: none`, Tailwind `motion-reduce:transition-none`), so the part shows at once
; and goes at once.
(test "Parity dialog_motion"
  (setup
    (app "tests/parity/dialog/dialog_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (motion reduce)
    (click (css "#toggle"))
    (expect-count (css "#dlg") 1)
    (expect-css (css "#dlg") opacity "1")
    (expect-css (css "#tw") opacity "1")
    (expect-animating false)
    (click (css "#close"))
    (expect-count (css "#dlg") 0)
    (expect-count (css "#tw") 0)
    (expect-animating false)
    (expect-law)))

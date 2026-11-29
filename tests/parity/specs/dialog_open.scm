; tests/parity/dialog/dialog_open.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step A4 (docs/ANIMATION_DESIGN.md 8):
; `Html.transition(Anim.css)` on the elements of a `show` part. The first render plays no
; intro: nothing is open.
(test "Parity dialog_open"
  (setup
    (app "tests/parity/dialog/dialog_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-count (css "#dlg") 0)
    (click (css "#toggle"))
    ; Enter: the host set data-closed data-enter data-transition, flushed the style and took
    ; data-closed away, so both 200 ms transitions run from 0.
    (expect-count (css "#dlg") 1)
    (expect-css (css "#dlg") opacity "0")
    (expect-css (css "#tw") opacity "0")
    (expect-attr (css "#dlg") data-enter "")
    (advance 100)
    (expect-css (css "#dlg") opacity "0.5")
    (expect-css (css "#tw") opacity "0.5")
    (advance 150)
    (expect-css (css "#dlg") opacity "1")
    (expect-css (css "#tw") opacity "1")
    ; The enter phase ended: no phase attribute is left.
    (expect-no-attr (css "#dlg") data-enter)
    (expect-no-attr (css "#dlg") data-transition)
    (expect-animating false)
    (expect-law)
    ; Leave: the part is removed from the view, but its nodes stay until the fade ended. They
    ; are frozen (no hole call, no handler) and the render law does not see them.
    (click (css "#close"))
    (expect-count (css "#dlg") 1)
    (expect-css (css "#dlg") opacity "1")
    (expect-attr (css "#dlg") data-leave "")
    (advance 100)
    (expect-count (css "#dlg") 1)
    (expect-count (css "#tw") 1)
    (expect-css (css "#dlg") opacity "0.5")
    (expect-css (css "#tw") opacity "0.5")
    (advance 150)
    (expect-count (css "#dlg") 0)
    (expect-count (css "#tw") 0)
    (expect-animating false)
    (expect-law)
    ; Again with the toggle outside the part: the same intro and outro.
    (click (css "#toggle"))
    (advance 100)
    (expect-css (css "#dlg") opacity "0.5")
    (advance 150)
    (click (css "#toggle"))
    (advance 100)
    (expect-count (css "#box") 1)
    (expect-css (css "#dlg") opacity "0.5")
    (advance 150)
    (expect-count (css "#box") 0)
    (expect-animating false)
    (expect-law)))

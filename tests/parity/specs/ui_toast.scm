; tests/parity/ui/ui_toast.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Step A10 (docs/ANIMATION_DESIGN.md 8.8): the toasts of
; packages/ui. A new toast fades in and moves up from 8 px below (200 ms here, linear); a
; closed one fades out (100 ms) in place.
(test "Parity ui_toast"
  (setup
    (app "tests/parity/ui/ui_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-count (css ".ui-toast") 0)
    (click (css "#notify"))
    (expect-count (css ".ui-toast") 1)
    (expect-attr (css "#toasts-0") data-enter "")
    (expect-css (css "#toasts-0") opacity "0")
    (expect-css (css "#toasts-0") transform "matrix(1, 0, 0, 1, 0, 8)")
    (advance 100)
    (expect-css (css "#toasts-0") opacity "0.5")
    (expect-css (css "#toasts-0") transform "matrix(1, 0, 0, 1, 0, 4)")
    (advance 100)
    (expect-css (css "#toasts-0") opacity "1")
    (expect-css (css "#toasts-0") transform "none")
    (expect-no-attr (css "#toasts-0") data-enter)
    (expect-animating false)
    (expect-law)
    (click (css "#notify"))
    (advance 200)
    (expect-count (css ".ui-toast") 2)
    (expect-css (css "#toasts-1") opacity "1")
    ; Its close button removes the toast: it stays, inert, until the fade ended; no move.
    (click (css "#toasts-0>.ui-toast-close"))
    (expect-count (css ".ui-toast") 2)
    (expect-attr (css "#toasts-0") data-leave "")
    (expect-css (css "#toasts-0") transform "none")
    (advance 50)
    (expect-css (css "#toasts-0") opacity "0.5")
    (advance 50)
    (expect-count (css ".ui-toast") 1)
    (expect-count (css "#toasts-0") 0)
    (expect-css (css "#toasts-1") opacity "1")
    (expect-animating false)
    (expect-law)))

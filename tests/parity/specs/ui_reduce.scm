; tests/parity/ui/ui_reduce.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Step A10 (docs/ANIMATION_DESIGN.md 8.8): under reduced
; motion Ui.css has no transition (`prefers-reduced-motion: reduce`), so the popups, the
; dialog and the toasts show at once and go at once.
(test "Parity ui_reduce"
  (setup
    (app "tests/parity/ui/ui_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (motion reduce)
    (click (css "#fruit-button"))
    (expect-count (css "#fruit-list") 1)
    (expect-css (css "#fruit-list") opacity "1")
    (expect-animating false)
    (click (css "#fruit-opt-plum"))
    (expect-count (css "#fruit-list") 0)
    (expect-text (css "#fruit-button") "Plum")
    (click (css "#file-button"))
    (expect-css (css "#file-list") opacity "1")
    (click (css "#file-item-0"))
    (expect-count (css "#file-list") 0)
    (expect-text (css "#log") "new")
    (click (css "#open"))
    (expect-css (css "#dlg") opacity "1")
    (expect-css (css ".ui-dim") opacity "1")
    (expect-animating false)
    (click (css "#dlg-cancel"))
    (expect-count (css "#dlg") 0)
    (click (css "#notify"))
    (expect-css (css "#toasts-0") opacity "1")
    (expect-css (css "#toasts-0") transform "none")
    (click (css "#toasts-0>.ui-toast-close"))
    (expect-count (css ".ui-toast") 0)
    (expect-animating false)
    (expect-law)))

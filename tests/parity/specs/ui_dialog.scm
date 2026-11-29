; tests/parity/ui/ui_dialog.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Step A10 (docs/ANIMATION_DESIGN.md 8.8): the dialog of
; packages/ui and its dimmed backdrop fade in 200 ms and out in 100 ms (this app's times,
; linear). The dialog also scales from 0.95 (its transform depends on its size, so the script
; reads only the opacity).
(test "Parity ui_dialog"
  (setup
    (app "tests/parity/ui/ui_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-count (css "#dlg") 0)
    (click (css "#open"))
    (expect-count (css "#dlg") 1)
    (expect-attr (css "#dlg") data-enter "")
    (expect-css (css "#dlg") opacity "0")
    (expect-css (css ".ui-dim") opacity "0")
    (advance 100)
    (expect-css (css "#dlg") opacity "0.5")
    (expect-css (css ".ui-dim") opacity "0.5")
    (advance 100)
    (expect-css (css "#dlg") opacity "1")
    (expect-css (css ".ui-dim") opacity "1")
    (expect-no-attr (css "#dlg") data-enter)
    (expect-no-attr (css ".ui-dim") data-enter)
    (expect-animating false)
    (expect-law)
    ; Cancel closes it: the layer stays, inert, until both fades ended.
    (click (css "#dlg-cancel"))
    (expect-count (css "#dlg") 1)
    (expect-attr (css "#dlg") data-leave "")
    (expect-attr (css ".ui-dim") data-leave "")
    (advance 50)
    (expect-css (css "#dlg") opacity "0.5")
    (expect-css (css ".ui-dim") opacity "0.5")
    ; Gone at the exact end time, not 1 ms before it (the desktop ends a leave on its clock in
    ; ms: 0.2 s + 0.1 s is not 0.3 s in f64, docs/gpu/blitz-design.md 12, "Leave end time").
    (advance 49)
    (expect-count (css "#dlg") 1)
    (advance 1)
    (expect-count (css "#dlg") 0)
    (expect-count (css ".ui-layer") 0)
    (expect-animating false)
    (expect-law)
    ; The opener opens it again with the full intro.
    (click (css "#open"))
    (advance 100)
    (expect-css (css "#dlg") opacity "0.5")
    (advance 100)
    (expect-css (css "#dlg") opacity "1")
    (expect-animating false)
    (expect-law)))

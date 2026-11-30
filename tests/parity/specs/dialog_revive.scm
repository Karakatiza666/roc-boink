; tests/parity/dialog/dialog_revive.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Step A5 (docs/ANIMATION_DESIGN.md 4.4): revival.
; The part is shown again while it leaves: the leaving part comes back (no second part), and
; both transitions reverse from their current value. CSS Transitions 1 shortens a reversed
; transition to the part already run, so the way back from 0.5 to 1 takes 100 ms.
(test "Parity dialog_revive"
  (setup
    (app "tests/parity/dialog/dialog_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#toggle"))
    (advance 250)
    (expect-css (css "#dlg") opacity "1")
    (expect-animating false)
    ; Leave, then at 50 % show again.
    (click (css "#toggle"))
    (advance 100)
    (expect-count (css "#dlg") 1)
    (expect-css (css "#dlg") opacity "0.5")
    (click (css "#toggle"))
    ; One element of each, not a leaving one and a new one; the opacity goes back up from 0.5.
    (expect-count (css "#dlg") 1)
    (expect-count (css "#tw") 1)
    (expect-count (css "#box") 1)
    (expect-css (css "#dlg") opacity "0.5")
    (expect-css (css "#tw") opacity "0.5")
    (expect-no-attr (css "#dlg") data-leave)
    (expect-no-attr (css "#dlg") data-closed)
    (expect-attr (css "#dlg") data-enter "")
    (advance 50)
    (expect-css (css "#dlg") opacity "0.75")
    (expect-css (css "#tw") opacity "0.75")
    (advance 100)
    (expect-css (css "#dlg") opacity "1")
    (expect-css (css "#tw") opacity "1")
    (expect-count (css "#dlg") 1)
    ; The enter phase ended, the cancelled leave freed nothing.
    (expect-no-attr (css "#dlg") data-enter)
    (expect-no-attr (css "#dlg") data-transition)
    (expect-animating false)
    (expect-law)
    ; The revived part is not inert: its own button closes it, with a full outro.
    (click (css "#close"))
    (advance 100)
    (expect-count (css "#dlg") 1)
    (expect-css (css "#dlg") opacity "0.5")
    (advance 150)
    (expect-count (css "#dlg") 0)
    (expect-count (css "#box") 0)
    (expect-animating false)
    (expect-law)))

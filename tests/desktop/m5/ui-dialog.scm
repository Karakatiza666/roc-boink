; Converted from tests/desktop/m5/ui-dialog.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop m5/ui-dialog"
  (setup
    (app "examples/widgets/desktop.roc")
    (hosts desktop))
  (steps
    (size 640 720)
    ; Milestone M5, packages/ui: `Ui.dialog`, a modal dialog in the window (examples/widgets):
    ; the opener focuses its first field, Tab and Shift+Tab stay inside (focus guards wrap),
    ; Escape, Cancel, OK and the backdrop close it, and the focus goes back to the opener.
    ; The keys and the focus, not the motion: under reduced motion Ui.css has no transition,
    ; so a closed popup goes at once (the motion: tests/parity/ui, step A10).
    (motion reduce)
    (click (css "#open-dialog"))
    (expect-attr (css "#dlg") "role" "dialog")
    (expect-attr (css "#dlg") "aria-modal" "true")
    (expect-text (css "#dlg-title") "Rename")
    (expect-focused (css "#dlg-name"))
    (only desktop (host type "#dlg-name" "bob"))
    (press "Tab")
    (expect-focused (css "#dlg-cancel"))
    (press "Tab")
    (expect-focused (css "#dlg-ok"))
    (press "Tab")
    (expect-focused (css "#dlg-name"))
    (press "Shift+Tab")
    (expect-focused (css "#dlg-ok"))
    (press "Shift+Tab")
    (expect-focused (css "#dlg-cancel"))
    (press "Escape")
    (expect-count (css "#dlg") 0)
    (expect-focused (css "#open-dialog"))
    ; OK acts, then closes.
    (press "Enter")
    (expect-focused (css "#dlg-name"))
    (expect-value (css "#dlg-name") "bob")
    (click (css "#dlg-ok"))
    (expect-count (css "#dlg") 0)
    (expect-focused (css "#open-dialog"))
    (expect-text (css "#status") "fruit pear; volume 40; color #3366cc; file ; renamed bob")
    ; The backdrop closes it; the page under it gets no click.
    (click (css "#open-dialog"))
    (only desktop (host pointer "#status" "0.5" "0.5"))
    (expect-count (css "#dlg") 0)
    (expect-focused (css "#open-dialog"))
    (click (css "#open-dialog"))
    (click (css "#dlg-cancel"))
    (expect-count (css "#dlg") 0)))

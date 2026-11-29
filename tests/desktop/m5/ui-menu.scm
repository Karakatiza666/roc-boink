; Converted from tests/desktop/m5/ui-menu.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop m5/ui-menu"
  (setup
    (app "examples/widgets/desktop.roc")
    (hosts desktop))
  (steps
    (size 640 720)
    ; Milestone M5, packages/ui: `Ui.menu`, the WAI-ARIA menu button with a dropdown menu
    ; (examples/widgets/desktop.roc). Opening moves the focus to the `role=menu` list; choosing
    ; or Escape gives it back to the button.
    ; The keys and the focus, not the motion: under reduced motion Ui.css has no transition,
    ; so a closed popup goes at once (the motion: tests/parity/ui, step A10).
    (motion reduce)
    (expect-attr (css "#file-button") "aria-haspopup" "menu")
    (click (css "#file-button"))
    (expect-focused (css "#file-list"))
    (expect-attr (css "#file-list") "role" "menu")
    (expect-count (css "#file-list [role=menuitem]") 4)
    (expect-attr (css "#file-list") "aria-activedescendant" "file-item-0")
    (press "ArrowDown")
    (press "Enter")
    (expect-count (css "#file-list") 0)
    (expect-focused (css "#file-button"))
    (expect-text (css "#status") "fruit pear; volume 40; color #3366cc; file ; open")
    ; Down on the button opens on the first item, Up on the last; the arrows wrap.
    (press "ArrowUp")
    (expect-focused (css "#file-list"))
    (expect-attr (css "#file-list") "aria-activedescendant" "file-item-3")
    (press "ArrowDown")
    (expect-attr (css "#file-list") "aria-activedescendant" "file-item-0")
    (press "ArrowUp")
    (press "ArrowUp")
    (expect-attr (css "#file-list") "aria-activedescendant" "file-item-2")
    (press "Escape")
    (expect-count (css "#file-list") 0)
    (expect-focused (css "#file-button"))
    (expect-text (css "#status") "fruit pear; volume 40; color #3366cc; file ; open")
    ; Enter on the button (a click) opens; the pointer chooses.
    (press "Enter")
    (expect-focused (css "#file-list"))
    (pointer-move (css "#file-item-2"))
    (expect-attr (css "#file-list") "aria-activedescendant" "file-item-2")
    (click (css "#file-item-2"))
    (expect-count (css "#file-list") 0)
    (expect-focused (css "#file-button"))
    (expect-text (css "#status") "fruit pear; volume 40; color #3366cc; file ; save")
    ; Save also shows a toast.
    (expect-text (css "#toasts-0") "Saved")
    (click (css "#file-button"))
    (only desktop (host pointer "#status" "0.5" "0.5"))
    (expect-count (css "#file-list") 0)))

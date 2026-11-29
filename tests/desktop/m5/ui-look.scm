; Converted from tests/desktop/m5/ui-look.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop m5/ui-look"
  (setup
    (app "examples/widgets/desktop.roc")
    (hosts desktop))
  (steps
    (size 640 720)
    ; Milestone M5, packages/ui: how the components look (rect and pixel goldens, vello_cpu, the
    ; bundled font): closed, then the select and the menu open, the dialog, the tree expanded,
    ; the table sorted. The popups and the dialog fade in and out (step A10): each picture is
    ; taken after `advance 200`, when the motion ended, so it shows the settled frame.
    (only desktop
      (host expect rects "tests/desktop/m5/goldens/ui-closed.rects")
      (host expect pixels "tests/desktop/m5/goldens/ui-closed.png")
      (screenshot ".tmp/screens/blitz-m5/ui-closed.png"))
    (click (css "#fruit-button"))
    (press "ArrowDown")
    (advance 200)
    (only desktop
      (host expect pixels "tests/desktop/m5/goldens/ui-select.png")
      (screenshot ".tmp/screens/blitz-m5/ui-select.png"))
    (press "Escape")
    (advance 200)
    (click (css "#file-button"))
    (press "ArrowDown")
    (advance 200)
    (only desktop
      (host expect pixels "tests/desktop/m5/goldens/ui-menu.png")
      (screenshot ".tmp/screens/blitz-m5/ui-menu.png"))
    (press "Escape")
    (advance 200)
    (click (css "#files-node-src"))
    (press "ArrowRight")
    (press "ArrowRight")
    (click (css "#people-sort-1"))
    (click (css "#people-sort-1"))
    (only desktop
      (host pointer "#volume" "0.75" "0.5")
      (host expect rects "tests/desktop/m5/goldens/ui-tree-table.rects")
      (host expect pixels "tests/desktop/m5/goldens/ui-tree-table.png")
      (screenshot ".tmp/screens/blitz-m5/ui-tree-table.png"))
    (click (css "#open-dialog"))
    (only desktop (host type "#dlg-name" "Report"))
    (advance 200)
    (only desktop
      (host expect rects "tests/desktop/m5/goldens/ui-dialog.rects")
      (host expect pixels "tests/desktop/m5/goldens/ui-dialog.png")
      (screenshot ".tmp/screens/blitz-m5/ui-dialog.png"))))

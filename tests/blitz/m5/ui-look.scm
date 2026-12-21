; Converted from tests/blitz/m5/ui-look.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Blitz m5/ui-look"
  (setup
    (app "examples/widgets_l3/blitz.roc")
    (hosts blitz))
  (steps
    (size 640 720)
    ; Milestone M5, packages/ui: how the components look (rect and pixel goldens, vello_cpu, the
    ; bundled font): closed, then the select and the menu open, the dialog, the tree expanded,
    ; the table sorted. The popups and the dialog fade in and out (step A10): each picture is
    ; taken after `advance 200`, when the motion ended, so it shows the settled frame.
    (only blitz
      (host expect rects "tests/blitz/m5/goldens/ui-closed.rects")
      (host expect pixels "tests/blitz/m5/goldens/ui-closed.png")
      (screenshot ".tmp/screens/blitz-m5/ui-closed.png"))
    (click (css "#fruit-button"))
    (press "ArrowDown")
    (advance 200)
    (only blitz
      (host expect pixels "tests/blitz/m5/goldens/ui-select.png")
      (screenshot ".tmp/screens/blitz-m5/ui-select.png"))
    (press "Escape")
    (advance 200)
    (click (css "#file-button"))
    (press "ArrowDown")
    (advance 200)
    (only blitz
      (host expect pixels "tests/blitz/m5/goldens/ui-menu.png")
      (screenshot ".tmp/screens/blitz-m5/ui-menu.png"))
    (press "Escape")
    (advance 200)
    (click (css "#files-node-src"))
    (press "ArrowRight")
    (press "ArrowRight")
    (click (css "#people-sort-1"))
    (click (css "#people-sort-1"))
    (only blitz
      (host pointer "#volume" "0.75" "0.5")
      (host expect rects "tests/blitz/m5/goldens/ui-tree-table.rects")
      (host expect pixels "tests/blitz/m5/goldens/ui-tree-table.png")
      (screenshot ".tmp/screens/blitz-m5/ui-tree-table.png"))
    (click (css "#open-dialog"))
    (only blitz (host type "#dlg-name" "Report"))
    (advance 200)
    (only blitz
      (host expect rects "tests/blitz/m5/goldens/ui-dialog.rects")
      (host expect pixels "tests/blitz/m5/goldens/ui-dialog.png")
      (screenshot ".tmp/screens/blitz-m5/ui-dialog.png"))))

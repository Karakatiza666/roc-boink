; Converted from tests/desktop/m5/ui-tree.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop m5/ui-tree"
  (setup
    (app "examples/widgets/desktop.roc")
    (hosts desktop))
  (steps
    (size 640 720)
    ; Milestone M5, packages/ui: `Ui.tree`, the WAI-ARIA tree view (examples/widgets): the
    ; focus stays on the `role=tree`; Up/Down over the shown nodes, Right expands or enters,
    ; Left collapses or goes to the parent, Home/End, Enter selects; the arrow's click expands.
    (expect-attr (css "#files") "role" "tree")
    (only desktop (host expect texts "#files [role=treeitem]" "src" "docs" "LICENSE"))
    (expect-attr (css "#files-node-src") "aria-expanded" "false")
    (expect-attr (css "#files-node-license") "aria-expanded" "")
    (click (css "#files-node-src"))
    (expect-focused (css "#files"))
    (expect-attr (css "#files") "aria-activedescendant" "files-node-src")
    (press "ArrowRight")
    (expect-attr (css "#files-node-src") "aria-expanded" "true")
    (only desktop (host expect texts "#files [role=treeitem]" "src" "main.roc" "lib" "docs" "LICENSE"))
    (expect-attr (css "#files-node-lib") "aria-level" "2")
    (press "ArrowRight")
    (expect-attr (css "#files") "aria-activedescendant" "files-node-main")
    (press "ArrowDown")
    (press "ArrowRight")
    (press "ArrowRight")
    (expect-attr (css "#files") "aria-activedescendant" "files-node-util")
    (expect-attr (css "#files-node-util") "aria-level" "3")
    (press "Enter")
    (expect-attr (css "#files-node-util") "aria-selected" "true")
    (expect-text (css "#status") "fruit pear; volume 40; color #3366cc; file util; ")
    (press "ArrowLeft")
    (expect-attr (css "#files") "aria-activedescendant" "files-node-lib")
    (press "ArrowLeft")
    (expect-count (css "#files-node-util") 0)
    (press "End")
    (expect-attr (css "#files") "aria-activedescendant" "files-node-license")
    (press "Home")
    (press "ArrowLeft")
    (only desktop (host expect texts "#files [role=treeitem]" "src" "docs" "LICENSE"))
    (click (css "#files-node-docs .ui-tree-twisty"))
    (only desktop (host expect texts "#files [role=treeitem]" "src" "docs" "README.md" "LICENSE"))
    (expect-text (css "#status") "fruit pear; volume 40; color #3366cc; file docs; ")))

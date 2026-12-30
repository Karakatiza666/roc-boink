; A context menu on each row of examples/macos/menus: its Delete item removes that row.
(test "Menus: the context menu of a row"
  (setup
    (app "examples/macos/menus/app.roc" macos))
  (steps
    (expect-count (css "row") 2)
    (only macos (context-menu (text "Ideas") "Delete"))
    (expect-count (css "row") 1)
    (expect-visible (text "Groceries"))
    (expect-absent (text "Ideas"))
    (expect-law)))

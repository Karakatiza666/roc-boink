; The menu bar of examples/macos/menus: a choice of a menu item, a check mark, a submenu from
; `{#each}`, an item that is disabled while its `enabled` is false, and a menu button.
(test "Menus: choices, check marks, a submenu, a disabled item and a menu button"
  (setup
    (app "examples/macos/menus/app.roc" macos))
  (steps
    (expect-visible (text "2 notes, by Date"))
    (only macos
      (expect-menu-item unchecked "Note" "Pinned")
      (menu "Note" "Pinned")
      (expect-menu-item checked "Note" "Pinned")
      (expect-menu-item checked "Note" "Sort By" "Date")
      (menu "Note" "Sort By" "Title")
      (expect-menu-item unchecked "Note" "Sort By" "Date")
      (expect-menu-item checked "Note" "Sort By" "Title"))
    (expect-visible (text "2 notes, by Title, pinned"))
    (only macos
      (menu "File" "New Note")
      (expect-menu-item enabled "File" "Delete All")
      (menu "File" "Delete All")
      (expect-menu-item disabled "File" "Delete All")
      (expect-menu-item disabled "Note" "Pinned"))
    (expect-visible (text "0 notes, by Title, pinned"))
    (only macos
      (menu-button (role button :name "Add Layer") "Wave")
      (menu-button (role button :name "Add Layer") "Ring"))
    (expect-visible (text "Layers: Wave, Ring"))
    (expect-law)))

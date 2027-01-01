; An outline (design 0010, mac-controls 3.17, step MC-S21): the folders of Folders.boink. The app
; gives the folders in sight in pre-order with their depth, and keeps the ids of the open
; folders. Right at a selected closed folder and Left at a selected open folder send `toggle`;
; the app opens or closes the folder and gives its children or takes them away. Left at a row
; that is not open selects its parent. A place is a row's place among the rows in sight, so
; `onselectionchange` picks from the folders in sight. The selected row stays selected when
; rows come and go above it.
(test "outline"
  (setup
    (app "examples/macos/table/app.roc" macos))
  (steps
    (expect-visible (text "Folders in sight Documents, Pictures, Music"))
    (expect-visible (role treeitem :name "Music"))
    (expect-absent (role treeitem :name "Letters"))
    (expect-attr (role treeitem :name "Documents") "branch" "true")
    (expect-attr (role treeitem :name "Documents") "open" "false")
    (expect-attr (role treeitem :name "Music") "branch" "false")
    (click (role treeitem :name "Documents"))
    (expect-visible (text "Folders picked Documents"))
    (press "ArrowRight")
    (expect-visible (text "Folders in sight Documents, Letters, Taxes, Pictures, Music"))
    (expect-visible (role treeitem :name "Taxes"))
    (expect-attr (role treeitem :name "Documents") "open" "true")
    (expect-attr (role treeitem :name "Letters") "depth" "1")
    (expect-attr (role treeitem :name "Documents") "selected" "true")
    (click (role treeitem :name "Pictures"))
    (expect-visible (text "Folders picked Pictures"))
    (expect-attr (role treeitem :name "Documents") "selected" "false")
    (press "ArrowRight")
    (expect-visible (text "Folders in sight Documents, Letters, Taxes, Pictures, Holiday, Music"))
    (click (role treeitem :name "Holiday"))
    (expect-visible (text "Folders picked Holiday"))
    (press "ArrowLeft")
    (expect-visible (text "Folders picked Pictures"))
    (expect-attr (role treeitem :name "Pictures") "open" "true")
    (press "ArrowLeft")
    (expect-absent (role treeitem :name "Holiday"))
    (expect-visible (role treeitem :name "Taxes"))
    (click (role treeitem :name "Documents"))
    (press "ArrowLeft")
    (expect-absent (role treeitem :name "Taxes"))
    (expect-visible (text "Folders in sight Documents, Pictures, Music"))
    (expect-attr (role treeitem :name "Documents") "selected" "true")
    (expect-absent (role treeitem :name "Doc 001 38 KB Picture"))))

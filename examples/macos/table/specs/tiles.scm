; Tiles (design 0010, mac-controls 3.18, step MC-S22): the 200 pictures of Pictures.boink in a
; lazy grid (`tiles`, an NSCollectionView). Each tile is a `row`: the spec roles are `list` for
; the tiles and `cell` for a tile. The selection is that of a list: a click selects one tile, a
; Shift click adds the tiles from the last click, a Command click puts one tile in or takes it
; out; `onselectionchange` gives the places, and each tile shows `selected` from the app's ids.
; A double click or Return opens tiles (`onactivate`). Only the tiles in view are mounted: the
; scroll step and `ctx.scroll_to!` mount others, and a place that is not mounted can be selected (`select-rows`).
; Picture i is "Photo 00i" at place i - 1.
(test "tiles"
  (setup
    (app "examples/macos/table/app.roc" macos))
  (steps
    (expect-visible (text "Pictures picked none"))
    (expect-visible (role list :name "Pictures"))
    (expect-visible (role cell :name "Photo 002"))
    (expect-absent (role cell :name "Photo 151"))
    (expect-attr (role cell :name "Photo 002") "selected" "false")
    (click (role cell :name "Photo 002"))
    (expect-visible (text "Pictures picked Photo 002"))
    (expect-attr (role cell :name "Photo 002") "selected" "true")
    (click (role cell :name "Photo 005") :mods "Shift")
    (expect-visible (text "Pictures picked Photo 002, Photo 003, Photo 004, Photo 005"))
    (click (role cell :name "Photo 003") :mods "Primary")
    (expect-visible (text "Pictures picked Photo 002, Photo 004, Photo 005"))
    (expect-attr (role cell :name "Photo 003") "selected" "false")
    (press "Enter")
    (expect-visible (text "Pictures opened Photo 002, Photo 004, Photo 005"))
    (dblclick (role cell :name "Photo 010"))
    (expect-visible (text "Pictures picked Photo 010"))
    (expect-visible (text "Pictures opened Photo 002, Photo 004, Photo 005, Photo 010"))
    (only macos (scroll (css "#pictures") 150 12))
    (expect-visible (role cell :name "Photo 151"))
    (click (role cell :name "Photo 151") :mods "Primary")
    (expect-visible (text "Pictures picked Photo 010, Photo 151"))
    (only macos (host select-rows "#pictures" 0 199))
    (expect-visible (text "Pictures picked Photo 001, Photo 200"))
    (expect-absent (role cell :name "Photo 200"))
    (only macos (scroll (css "#pictures") 190 10))
    (expect-attr (role cell :name "Photo 200") "selected" "true")
    (expect-absent (role cell :name "Photo 151"))
    ; `ctx.scroll_to!` brings a place of the tiles in view.
    (click (role button :name "Go to picture 101"))
    (expect-visible (role cell :name "Photo 101"))
    (expect-absent (role cell :name "Photo 200"))))

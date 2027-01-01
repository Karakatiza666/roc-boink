; The selection model of a list (design 0010, mac-controls 3.15, step MC-S19): the list takes
; several selected rows (`selection={Multiple}`). A click selects one row, a Shift click adds the
; rows from the last click, a Command click puts one row in or takes it out. `onselectionchange`
; gives the places of all selected rows, in order; the app keeps their ids and each row shows
; `selected` from them, so a button that picks rows moves the table's selection too. A double
; click or Return opens the selected rows (`onactivate`). The list is lazy: a place that is not
; mounted can be selected (`host select-rows`, as Command-A does), and the row shows it when it
; is mounted. File i is "Doc 00i" with (37 i mod 997) + 1 KB and the kind Picture, Movie or Text
; by i mod 3, so place 250 is "Doc 251 315 KB Movie".
(test "select"
  (setup
    (app "examples/macos/table/app.roc" macos))
  (steps
    (expect-visible (text "Places none"))
    (expect-attr (role row :name "Doc 002 75 KB Movie") "selected" "false")
    (click (role row :name "Doc 002 75 KB Movie"))
    (expect-visible (text "Places 1"))
    (expect-visible (text "Picked Doc 002"))
    (expect-attr (role row :name "Doc 002 75 KB Movie") "selected" "true")
    (click (role row :name "Doc 005 186 KB Movie") :mods "Shift")
    (expect-visible (text "Places 1, 2, 3, 4"))
    (expect-visible (text "Picked Doc 002, Doc 003, Doc 004, Doc 005"))
    (click (role row :name "Doc 003 112 KB Text") :mods "Primary")
    (expect-visible (text "Places 1, 3, 4"))
    (expect-attr (role row :name "Doc 003 112 KB Text") "selected" "false")
    (only macos (host select-rows "#files" 0 2 250))
    (expect-visible (text "Places 0, 2, 250"))
    (expect-visible (text "Picked Doc 001, Doc 003, Doc 251"))
    (expect-absent (text "Doc 251"))
    (only macos (scroll (css "#files") 245 10))
    (expect-attr (role row :name "Doc 251 315 KB Movie") "selected" "true")
    (only macos (scroll (css "#files") 0 20))
    (press "Enter")
    (expect-visible (text "Opened Doc 001, Doc 003"))
    (dblclick (role row :name "Doc 004 149 KB Picture"))
    (expect-visible (text "Places 3"))
    (expect-visible (text "Opened Doc 001, Doc 003, Doc 004"))
    (click (role button :name "Pick the first three"))
    (expect-attr (role row :name "Doc 001 38 KB Picture") "selected" "true")
    (expect-attr (role row :name "Doc 004 149 KB Picture") "selected" "false")
    (click (role row :name "Doc 006 223 KB Text") :mods "Primary")
    (expect-visible (text "Places 0, 1, 2, 5"))
    (expect-visible (text "Picked Doc 001, Doc 002, Doc 003, Doc 006"))))

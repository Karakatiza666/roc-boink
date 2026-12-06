; AX4: an image, a progress bar, a list, a checkbox, a button and a file button are found by
; their role and `aria-label`, which wins over the symbol, the title and the text. A name from
; a hole that becomes empty is no name: the image is then named by its symbol.
(test "kinds"
  (setup
    (app "examples/macos/names_tpl/app.roc" macos))
  (steps
    (expect-count (role img :name "Favorite") 1)
    (expect-absent (role img :name "star.fill"))
    (expect-count (role img :name "doc") 1)
    (expect-attr (role progressbar :name "Upload") "value" "4")
    (expect-count (role list :name "Tasks") 1)
    (expect-count (label "Tasks") 1)
    (expect-checked (role checkbox :name "Task done") false)
    (expect-absent (role checkbox :name "Done"))
    (expect-absent (label "Done"))
    (check (label "Task done"))
    (expect-checked (role checkbox :name "Task done") true)
    (expect-count (role button :name "Attach files") 1)
    (expect-absent (role button :name "Attach…"))
    (expect-absent (role button :name "★"))
    (click (role button :name "Unstar"))
    (expect-absent (role img :name "Favorite"))
    (expect-count (role img :name "star.fill") 1)
    (expect-law)))

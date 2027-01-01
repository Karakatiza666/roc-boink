; `bind:group`: a radio writes its value (a tag union) to the model, a checkbox adds or drops
; its value from a list.
(test "Controls: radio and checkbox groups"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-checked (role radio :name "Medium") true)
    (expect-checked (role radio :name "Small") false)
    (expect-visible (text "Size is medium"))
    (click (role radio :name "Small"))
    (expect-checked (role radio :name "Small") true)
    (expect-checked (role radio :name "Medium") false)
    (expect-visible (text "Size is small"))
    (check (role radio :name "Large"))
    (expect-checked (role radio :name "Large") true)
    (expect-checked (role radio :name "Small") false)
    (expect-visible (text "Size is large"))
    (expect-count (role group :name "Size") 1)
    (expect-checked (label "Mail") true)
    (check (label "News"))
    ; The list is in the order of the boxes, not of the clicks.
    (expect-visible (text "Topics: news, mail"))
    (uncheck (label "Mail"))
    (expect-visible (text "Topics: news"))
    (expect-law)))

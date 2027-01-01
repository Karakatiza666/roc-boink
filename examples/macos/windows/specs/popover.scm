; A `<popover>` shows while it is mounted. Escape asks it to close (`onclose`), and the app
; unmounts it; a button in it unmounts it too.
(test "Windows: the details popover"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (expect-count (role popover :name "Note details") 0)
    (fill (label "Note") "Milk")
    (click (role button :name "Details"))
    (expect-count (role popover :name "Note details") 1)
    (expect-attr (role popover :name "Note details") "edge" "bottom")
    (expect-count (text "4 bytes of text") 1)
    (press "Escape")
    (expect-count (role popover :name "Note details") 0)
    (click (role button :name "Details"))
    (click (role button :name "Done"))
    (expect-count (role popover :name "Note details") 0)
    (expect-law)))

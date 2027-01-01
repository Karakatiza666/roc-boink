; `<sheet>`: submit, Escape and Mod+Period, and two sheets on one window, which wait in mount
; order.
(test "Sheet: submit, Escape and a queue of two"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (click (role button :name "New contact"))
    (expect-count (role sheet :name "New contact") 1)
    (fill (label "Contact") "Ada")
    (click (role button :name "Add"))
    (expect-absent (role sheet :name "New contact"))
    (expect-visible (text "Answer: added Ada. New notes: 0"))
    (click (role button :name "New contact"))
    (press "Escape")
    (expect-absent (role sheet :name "New contact"))
    (expect-visible (text "Answer: cancelled. New notes: 0"))
    (click (role button :name "Contact and tags"))
    (expect-count (role sheet :name "New contact") 1)
    (expect-absent (role sheet :name "Tags"))
    (expect-absent (role button :name "Done"))
    (press "Escape")
    (expect-absent (role sheet :name "New contact"))
    (expect-count (role sheet :name "Tags") 1)
    ; No Cancel button: the sheet hears `close`.
    (press "Meta+.")
    (expect-absent (role sheet :name "Tags"))
    (expect-law)))

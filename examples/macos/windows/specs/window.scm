; A `<window>` of the app's own: its title follows the name field, the edited dot shows text that
; is not saved, and Save clears it. The main window's title is the window's `title`.
(test "Windows: the title and the edited dot"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (expect-count (role window :name "Untitled") 1)
    (expect-attr (role window :name "Untitled") "size" "480 320")
    (expect-attr (role window :name "Untitled") "edited" "false")
    (expect-document-title "Untitled")
    (fill (label "Name") "Groceries")
    (expect-document-title "Groceries")
    (fill (label "Note") "Milk, eggs")
    (expect-attr (role window :name "Groceries") "edited" "true")
    (expect-attr (role window :name "Groceries") "subtitle" "Not saved")
    (click (role button :name "Save"))
    (expect-attr (role window :name "Groceries") "edited" "false")
    (expect-law)))

; The caret of a text field (MC-S11): `selection` is written after the value, in Unicode
; scalars, and `onselectionchange` hears the user's selection.
(test "Controls: caret"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-attr (role textbox :name "Code") "selection" "0,0")
    (click (role button :name "Select the middle"))
    (expect-attr (role textbox :name "Code") "selection" "1,3")
    (focus (role textbox :name "Code"))
    (only macos (host expect selection "#code" 1 3))
    (only macos (host select "#code" 2 5))
    (expect-visible (text "Selection 2 to 5"))
    (expect-attr (role textbox :name "Code") "selection" "2,5")
    (only macos (host expect selection "#code" 2 5))
    ; The app writes its selection again.
    (click (role button :name "Select the middle"))
    (only macos (host expect selection "#code" 1 3))
    (expect-law)))

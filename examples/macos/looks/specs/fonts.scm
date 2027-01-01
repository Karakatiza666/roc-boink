; `design`, `face` and `tint`: each element gets the word of its value. How they look is for
; macOS CI.
(test "Looks: fonts and tints"
  (setup
    (app "examples/macos/looks/app.roc" macos))
  (steps
    (expect-attr (css "#clock") "design" "rounded")
    (expect-attr (css "#quote") "face" "packaged:NotoSans-Regular")
    (expect-attr (css "#field") "design" "serif")
    (expect-attr (css "#go") "face" "system")
    (expect-attr (css "#go") "design" "monospaced")
    (expect-attr (css "#go") "tint" "green")
    (expect-attr (css "#guide") "tint" "purple")
    (expect-attr (css "#level") "tint" "red")
    (expect-attr (css "#lift") "tint" "teal")
    (check (label "Lift the card"))
    (expect-attr (css "#go") "tint" "orange")
    (expect-law)))

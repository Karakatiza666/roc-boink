; The size and box looks: each `box` gets the word of its look, and `FillAtMost` its length word.
; How they are drawn is for macOS CI.
(test "Looks: size and box looks"
  (setup
    (app "examples/macos/looks/app.roc" macos))
  (steps
    (expect-attr (css "#card") "shadow" "drop:8 0 2 0.15:adaptive:000000:000000")
    (expect-attr (css "#sidebar") "material" "sidebar")
    (expect-attr (css "#sky") "gradient" "linear:90:blue,purple")
    (expect-attr (css "#lines") "border" "sides:1 0 1 0:separator")
    (expect-attr (css "#own") "shadow" "drop:6 0 4 0.5:blue")
    (check (label "Lift the card"))
    (expect-attr (css "#card") "shadow" "drop:16 0 6 0.25:adaptive:000000:000000")
    (expect-law)))

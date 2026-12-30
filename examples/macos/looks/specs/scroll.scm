; The scroll axis: the `axis` of a `scroll` is its word. How it scrolls is for macOS CI.
(test "Looks: scroll axes"
  (setup
    (app "examples/macos/looks/app.roc" macos))
  (steps
    (expect-attr (css "#board") "axis" "both")
    (expect-attr (css "#board") "opening-width" "320")
    (expect-attr (css "#board") "opening-height" "96")
    (check (label "Lift the card"))
    (expect-attr (css "#board") "axis" "both")
    (expect-law)))

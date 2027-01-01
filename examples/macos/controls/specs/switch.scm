; A `switch` with `bind:checked`: the model follows the switch, and a click toggles it.
(test "Controls: switch"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-checked (role switch :name "Wi-Fi") false)
    (expect-visible (text "Wi-Fi is off"))
    (check (label "Wi-Fi"))
    (expect-checked (role switch :name "Wi-Fi") true)
    (expect-visible (text "Wi-Fi is on"))
    (click (role switch :name "Wi-Fi"))
    (expect-checked (role switch :name "Wi-Fi") false)
    (expect-visible (text "Wi-Fi is off"))
    (expect-law)))

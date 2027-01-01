; A `stepper` gives a number to `bind:value`; a slider with a `step` takes only its values.
(test "Controls: stepper and slider step"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-attr (role spinbutton :name "Copies") "step" "1")
    (expect-value (role spinbutton :name "Copies") "1")
    (fill (role spinbutton :name "Copies") "4")
    (expect-value (role spinbutton :name "Copies") "4")
    (expect-visible (text "Copies: 4"))
    (only macos (slide (role slider :name "Level") 13))
    (expect-value (role slider :name "Level") "15")
    (expect-visible (text "Level is 15"))
    (only macos (slide (role slider :name "Level") 12))
    (expect-value (role slider :name "Level") "10")
    ; Past the end of the range the value stops at `max`.
    (only macos (slide (role slider :name "Level") 120))
    (expect-value (role slider :name "Level") "100")
    (expect-law)))

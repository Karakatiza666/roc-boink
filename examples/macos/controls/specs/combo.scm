; A `combo-box` takes typed text and a pick from its choices; `bind:value` follows both.
(test "Controls: combo box"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (fill (role combobox :name "City") "Lis")
    (expect-visible (text "City is Lis"))
    (select-option (role combobox :name "City") "London")
    (expect-value (role combobox :name "City") "London")
    (expect-visible (text "City is London"))
    ; A text that is not a choice stays.
    (fill (role combobox :name "City") "Lima")
    (expect-visible (text "City is Lima"))
    (expect-law)))

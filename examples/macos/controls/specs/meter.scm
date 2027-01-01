; A `<meter>` shows the model's level; an editable rating sends `change`; a spinner is a
; progress bar.
(test "Controls: meter"
  (setup
    (app "examples/macos/controls/app.roc" macos))
  (steps
    (expect-attr (role meter :name "Disk") "value" "40")
    (click (role button :name "Fill the disk"))
    (expect-attr (role meter :name "Disk") "value" "70")
    (expect-attr (role meter :name "Disk") "optimum" "10")
    (select-option (role meter :name "Stars") "5")
    (expect-visible (text "Stars: 5"))
    (expect-attr (role meter :name "Stars") "value" "5")
    (expect-attr (role progressbar :name "Loading") "spinner" "")
    (expect-law)))
